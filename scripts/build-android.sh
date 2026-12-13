#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

ANDROID_API="${ANDROID_API:-24}"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
SNAILC="${SNAILC:-}"
# Pin the known Zoomies v6.0 network by default. Set NETWORK_SHA256 only
# when intentionally building with a different compatible network.
EXPECTED_NETWORK_SHA256="b0a1dcb620c711783d2bc2181459249b96db49e99fe5bb41a44ae1e7779bca1f"
NETWORK_SHA256="${NETWORK_SHA256:-$EXPECTED_NETWORK_SHA256}"

if [[ -z "$ANDROID_NDK_HOME" || ! -d "$ANDROID_NDK_HOME" ]]; then
    echo "ERROR: Set ANDROID_NDK_HOME to the installed Android NDK directory." >&2
    exit 1
fi
if [[ -z "$SNAILC" || ! -x "$SNAILC" ]]; then
    echo "ERROR: Set SNAILC to the executable Snail compiler (snailc)." >&2
    exit 1
fi
if [[ ! "$ANDROID_API" =~ ^[0-9]+$ ]]; then
    echo "ERROR: ANDROID_API must be a numeric Android API level." >&2
    exit 1
fi

HOST_TAG="linux-x86_64"
TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG"
CLANG="$TOOLCHAIN/bin/clang"
READELF="$TOOLCHAIN/bin/llvm-readelf"
OBJDUMP="$TOOLCHAIN/bin/llvm-objdump"

for tool in "$CLANG" "$READELF" "$OBJDUMP"; do
    if [[ ! -x "$tool" ]]; then
        echo "ERROR: Required NDK tool not found or not executable: $tool" >&2
        exit 1
    fi
done

TARGET="aarch64-linux-android${ANDROID_API}"
SYSROOT="$TOOLCHAIN/sysroot"
export PATH="$TOOLCHAIN/bin:$PATH"
NETWORK="$ROOT/src/best.nnue"
GENERATED_C="$ROOT/.zoomies-android-generated.c"
OUT_DIR="$ROOT/build/android-arm64"
OUTPUT="$OUT_DIR/zoomies-android-arm64-neon"

if [[ ! -s "$NETWORK" ]]; then
    cat >&2 <<'MSG'
ERROR: Zoomies' NNUE file is missing.
Place the official network beside nnue.snail as:
  src/best.nnue
Or start the GitHub Actions workflow with the optional network_url input.
The expected file is 12,617,812 bytes and begins with the ZOO768P1 marker.
MSG
    exit 1
fi

python3 - "$NETWORK" "$NETWORK_SHA256" <<'PY'
import hashlib
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
expected_sha = sys.argv[2].strip().lower()
expected_size = 12_617_812
expected_magic = b"ZOO768P1"
size = path.stat().st_size
if size != expected_size:
    raise SystemExit(f"ERROR: {path.name} is {size} bytes; expected {expected_size}.")
with path.open("rb") as stream:
    magic = stream.read(8)
if magic != expected_magic:
    raise SystemExit(
        f"ERROR: {path.name} marker is {magic!r}; expected {expected_magic!r}."
    )
digest = hashlib.sha256(path.read_bytes()).hexdigest()
if expected_sha:
    if len(expected_sha) != 64 or any(c not in "0123456789abcdef" for c in expected_sha):
        raise SystemExit("ERROR: NETWORK_SHA256 must contain exactly 64 hexadecimal characters.")
    if digest != expected_sha:
        raise SystemExit(f"ERROR: NNUE SHA-256 mismatch: got {digest}.")
    print(f"Validated NNUE: {size} bytes, marker ZOO768P1, SHA-256 verified.")
else:
    print(f"Validated NNUE: {size} bytes, marker ZOO768P1, SHA-256 {digest}.")
    print("::notice::Network structure is valid; no expected SHA-256 was supplied.")
PY

# Snail 0.1.15's generated C uses C23 #embed and modern Clang builtins.
# NDK r30 is the current LTS and supplies a Clang newer than the required 19.
CLANG_VERSION="$($CLANG --version | head -n 1)"
CLANG_MAJOR="$(printf '%s\n' "$CLANG_VERSION" | sed -nE 's/.*clang version ([0-9]+).*/\1/p')"
if [[ -z "$CLANG_MAJOR" || "$CLANG_MAJOR" -lt 19 ]]; then
    echo "ERROR: Snail 0.1.15 generated C requires Clang 19 or later; found: $CLANG_VERSION" >&2
    exit 1
fi

mkdir -p "$OUT_DIR"
rm -f "$GENERATED_C"
cleanup() { rm -f "$GENERATED_C"; }
trap cleanup EXIT

printf '==> Snail compiler: '
"$SNAILC" version
printf '==> Android compiler: %s\n' "$CLANG_VERSION"
printf '==> Emitting C from the original Zoomies Snail project\n'
"$SNAILC" emit . -o "$GENERATED_C"
if [[ ! -s "$GENERATED_C" ]]; then
    echo "ERROR: snailc emit did not produce generated C." >&2
    exit 1
fi

printf '==> Building Zoomies for %s (ARMv8-A NEON baseline)\n' "$TARGET"
"$CLANG" \
    --target="$TARGET" \
    --sysroot="$SYSROOT" \
    --embed-dir="$ROOT/src" \
    -std=gnu23 \
    -D_GNU_SOURCE=1 \
    -O3 \
    -DNDEBUG \
    -fwrapv \
    -march=armv8-a+simd \
    -fPIE \
    -fvisibility=hidden \
    -ffunction-sections \
    -fdata-sections \
    -pthread \
    -include "$ROOT/scripts/android-compat.h" \
    "$GENERATED_C" \
    -fuse-ld=lld \
    -pie \
    -Wl,-z,relro,-z,now \
    -Wl,-z,max-page-size=16384 \
    -Wl,-z,common-page-size=16384 \
    -Wl,--gc-sections \
    -Wl,--build-id=sha1 \
    -lm \
    -o "$OUTPUT"

if [[ ! -s "$OUTPUT" ]]; then
    echo "ERROR: Clang did not produce the Android executable." >&2
    exit 1
fi

HEADER="$OUT_DIR/elf-header.txt"
PROGRAM_HEADERS="$OUT_DIR/program-headers.txt"
DYNAMIC="$OUT_DIR/dynamic-section.txt"
DISASM="$OUT_DIR/disassembly.txt"
"$READELF" -hW "$OUTPUT" > "$HEADER"
"$READELF" -lW "$OUTPUT" > "$PROGRAM_HEADERS"
"$READELF" -dW "$OUTPUT" > "$DYNAMIC"
"$OBJDUMP" -d "$OUTPUT" > "$DISASM"

grep -Eq 'Machine:[[:space:]]+AArch64' "$HEADER" || {
    echo "ERROR: Output is not an AArch64 ELF." >&2; exit 1;
}
grep -Eq 'Type:[[:space:]]+DYN' "$HEADER" || {
    echo "ERROR: Output is not a position-independent ELF executable." >&2; exit 1;
}
grep -Fq '/system/bin/linker64' "$PROGRAM_HEADERS" || {
    echo "ERROR: Android Bionic interpreter /system/bin/linker64 is missing." >&2; exit 1;
}

python3 - "$PROGRAM_HEADERS" <<'PY'
import pathlib
import sys

text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
loads = []
for line in text.splitlines():
    fields = line.split()
    if fields and fields[0] == "LOAD":
        try:
            loads.append(int(fields[-1], 0))
        except ValueError:
            raise SystemExit(f"ERROR: Could not parse LOAD alignment: {line}")
if not loads:
    raise SystemExit("ERROR: No ELF LOAD segments found.")
small = [value for value in loads if value < 16384]
if small:
    raise SystemExit(f"ERROR: ELF LOAD alignment below 16 KiB: {small}")
print(f"Verified ELF LOAD alignment: {', '.join(hex(v) for v in loads)}")
PY

if grep -Eqi 'libc\.so\.6|ld-linux|GLIBC_' "$DYNAMIC"; then
    echo "ERROR: glibc dependency found in Android executable." >&2
    exit 1
fi
if grep -Eqi 'libc\+\+_shared|libstdc\+\+' "$DYNAMIC"; then
    echo "ERROR: Unexpected C++ runtime dependency in C output." >&2
    exit 1
fi

# The source's i16x16/u16x16/i32x16 operations must lower to AArch64 SIMD.
if ! grep -Eq 'v[0-9]+\.[0-9]+[bhsd]' "$DISASM"; then
    echo "ERROR: No AArch64 SIMD vector-register instructions found." >&2
    exit 1
fi

{
    echo "Zoomies Android ARM64 NEON build"
    echo "Target: $TARGET"
    echo "Baseline: ARMv8-A + Advanced SIMD (NEON)"
    echo "Optional DotProd: not required or forced"
    echo "Android NDK: $ANDROID_NDK_HOME"
    echo "Clang: $CLANG_VERSION"
    echo "Snail compiler: $($SNAILC version | tr '\n' ' ')"
    echo "NNUE: src/best.nnue"
    echo "NNUE SHA-256: $(sha256sum "$NETWORK" | awk '{print $1}')"
    echo "Executable SHA-256: $(sha256sum "$OUTPUT" | awk '{print $1}')"
    echo "ELF interpreter: /system/bin/linker64"
    echo "ELF page alignment: at least 16 KiB"
    echo "PGO: disabled; snailc emit is used to cross-compile generated C"
} > "$OUT_DIR/BUILD-INFO.txt"

printf '\nSUCCESS: %s\n' "$OUTPUT"
file "$OUTPUT"
