#!/usr/bin/env bash
set -euo pipefail

# Trains the bundled Steve wake-word model with hard negatives and writes a
# holdout-voice evaluation report. Requires macOS with the `say` command.
#
# Usage:
#   scripts/wake-word/train_wake_word.sh
#   scripts/wake-word/train_wake_word.sh --keep-workdir
#   scripts/wake-word/train_wake_word.sh --evaluate-only <model.mlmodel>

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if ! command -v xcrun >/dev/null 2>&1; then
    echo "xcrun not found. Run this script on macOS with Xcode installed." >&2
    exit 1
fi
if ! command -v say >/dev/null 2>&1; then
    echo "say not found. Run this script on macOS." >&2
    exit 1
fi

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/steve-wake-word-build.XXXXXX")"
cleanup() {
    rm -rf "$BUILD_DIR"
}
trap cleanup EXIT

xcrun swiftc -O -parse-as-library \
    -framework CreateML \
    -framework CoreML \
    scripts/wake-word/train_wake_word.swift \
    -o "$BUILD_DIR/train_wake_word"

"$BUILD_DIR/train_wake_word" \
    --model "$ROOT/Packages/SteveVoice/Sources/SteveVoice/Resources/SteveWakeWord.mlmodel" \
    --report "$ROOT/App/Resources/MLModels/WAKE_WORD_EVALUATION.md" \
    "$@"
