#!/usr/bin/env bash
set -euo pipefail

ENGINE="${1:-./build/android-arm64/zoomies-android-arm64-neon}"
if [[ ! -x "$ENGINE" ]]; then
    echo "Usage: $0 /path/to/zoomies-android-arm64-neon" >&2
    exit 2
fi

run_engine() {
    local input_script="$1"
    local seconds="$2"
    local output
    output="$( { printf '%s\n' "$input_script"; sleep "$seconds"; printf 'quit\n'; } | timeout 20 "$ENGINE" 2>&1 )"
    printf '%s\n' "$output"
}

# A depth-limited search must publish a real PV and a legal bestmove.
SEARCH_OUTPUT="$(run_engine $'uci\nisready\nposition startpos\ngo depth 5' 5)"
printf '%s\n' "$SEARCH_OUTPUT" | grep -q '^uciok$'
printf '%s\n' "$SEARCH_OUTPUT" | grep -q '^readyok$'
printf '%s\n' "$SEARCH_OUTPUT" | grep -q 'option name UCI_WhitePerspective type check'
printf '%s\n' "$SEARCH_OUTPUT" | grep -Eq '^info depth [0-9]+ .* pv [a-h][1-8][a-h][1-8]'
printf '%s\n' "$SEARCH_OUTPUT" | grep -Eq '^bestmove [a-h][1-8][a-h][1-8][qrbn]?$'

# The static eval diagnostic must report a matching full rebuild and queen counts.
EVAL_OUTPUT="$(run_engine $'uci\nposition fen rnb1kbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1\ngo depth 3\neval' 5)"
printf '%s\n' "$EVAL_OUTPUT" | grep -Eq '^bestmove [a-h][1-8][a-h][1-8][qrbn]?$'
printf '%s\n' "$EVAL_OUTPUT" | grep -Eq 'info string eval .*delta_cp 0 .*white_queens 1 black_queens 0'

# stop must synchronously finish the worker and emit bestmove.
STOP_OUTPUT="$( { printf 'uci\nposition startpos\ngo infinite\n'; sleep 0.25; printf 'stop\n'; sleep 0.25; printf 'quit\n'; } | timeout 20 "$ENGINE" 2>&1 )"
printf '%s\n' "$STOP_OUTPUT" | grep -Eq '^bestmove [a-h][1-8][a-h][1-8][qrbn]?$'

printf '\nZoomies UCI smoke tests: PASS\n'
