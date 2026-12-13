# Zoomies — Android ARM64 NEON build

This adds an Android build without modifying the original `.snail` engine source
or `snail.toml`.

## Build method

The Snail compiler runs on the x86-64 Ubuntu build host and emits C:

```sh
snailc emit . -o .zoomies-android-generated.c
```

The Android NDK Clang then compiles that generated C for `aarch64-linux-android24`.
The phone runs a normal native AArch64 executable; it does not need Snail, Lua,
a VM, or a C runtime bundled beside the engine.

Snail 0.1.15 is pinned by the workflow. It needs Clang 19 or later for its
current generated-C features. Android NDK r30 (`30.0.16248370`) is the current LTS and supplies a Clang newer
than Snail 0.1.15's stated Clang 19 minimum. It also supports 16 KiB-compatible
ELF load segments by default. NDK r27c is deliberately not used because its
Clang 18 toolchain is below the compiler's stated requirement.

## ARM64 code generation

The executable uses an ARMv8-A NEON baseline:

```text
-march=armv8-a+simd
```

Zoomies' `i16x16`, `u16x16`, and `i32x16` vector operations are left unchanged;
Clang lowers the generated vector C to AArch64 SIMD instructions. Optional
DotProd is not forced, so the binary remains compatible with ARM64 devices that
lack that extension. No separate DotProd artifact is produced.

## Android API 24 allocator compatibility

Snail's POSIX runtime uses `aligned_alloc`. Bionic exposes `aligned_alloc`
starting at API 28, so `scripts/android-compat.h` maps that call to
`posix_memalign`, which is available at API 24. The compatibility header also
provides the Linux UAPI `MADV_HUGEPAGE` value if an older NDK header omits it.

## NNUE requirement

The project source embeds `best.nnue` from the `src/` directory at compile time. Put the exact network at
the inside `src/`, beside `nnue.snail`:

```text
src/best.nnue
```

The source validates the `ZOO768P1` marker and this build validates the file's
expected size of **12,617,812 bytes**. The workflow can alternatively download
the file when its `network_url` input is provided. Supplying `network_sha256`
is recommended for downloaded networks; the build verifies it when supplied.
No substitute network is generated or bundled in this modified-files package.

## PGO

The original `snail.toml` sets `pgo = "bench 13"`. This Android workflow uses
`snailc emit` to obtain portable C, then cross-compiles it with the Android NDK.
That emission step does not train or apply the original Snail PGO profile, so
this Android artifact is an `-O3` build without PGO. `snail.toml` is left
unchanged.

## Build locally

Install Snail 0.1.15 on an x86-64 Linux host, Clang 19 or later, Python 3, and
Android NDK r30. Then run:

```sh
export SNAILC=/path/to/snailc/bin/snailc
export ANDROID_NDK_HOME=/path/to/android-ndk-r30
export ANDROID_API=24
bash scripts/build-android.sh
```

The output is:

```text
build/android-arm64/zoomies-android-arm64-neon
build/android-arm64/BUILD-INFO.txt
```

The script checks the AArch64 ELF type, Android linker, Bionic dependencies,
16 KiB segment alignment, and presence of vector-register instructions in the
final disassembly. GitHub Actions additionally uploads the executable as an
artifact.


### NNUE identity check

The build pins the known Zoomies v6.0 `src/best.nnue` file by default:

`b0a1dcb620c711783d2bc2181459249b96db49e99fe5bb41a44ae1e7779bca1f`

The size and `ZOO768P1` marker are still checked. To intentionally use a different compatible network, set the workflow's `network_sha256` input to that file's SHA-256. Leaving the input blank enforces the pinned hash.
