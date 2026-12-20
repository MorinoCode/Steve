#!/usr/bin/env bash
set -euo pipefail

# Runs Steve's local CI checks:
#   1. All Swift package tests (SteveCore, SteveAI, SteveTools, SteveVoice, SteveAvatar3D)
#   2. macOS build-for-testing and UI tests (SteveMacUITests)
#   3. iOS Simulator build-for-testing and UI tests (SteveUITests)
#
# The live Speech Recognition integration test is opt-in. By default it is
# skipped without opening a permission prompt. Pass --live-speech (or set
# STEVE_RUN_LIVE_SPEECH=1) only on a machine where Speech is already authorized
# for the test runner.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PROJECT="$ROOT/Steve.xcodeproj"
DERIVED_DATA="${STEVE_DERIVED_DATA:-$ROOT/build/DerivedData}"
LIVE_SPEECH="${STEVE_RUN_LIVE_SPEECH:-0}"

usage() {
    cat <<'EOF'
Usage: scripts/ci.sh [--live-speech]

Runs all package tests (SteveCore, SteveAI, SteveTools, SteveVoice, SteveAvatar3D),
macOS build + UI tests, and iOS Simulator build + UI tests. CI builds the macOS
app without code signing so no Apple Developer profile is needed locally. The
live Speech Recognition integration test is skipped by default so it never
opens a system permission prompt.

Options:
  --live-speech              Enable the opt-in live Speech test (requires Speech
                             to be pre-authorized for the test runner).
  -h, --help                 Show this help.

Environment:
  STEVE_RUN_LIVE_SPEECH=1    Same as --live-speech.
  STEVE_IOS_SIMULATOR_UDID   Use a specific iOS Simulator UDID.
  STEVE_IOS_SIMULATOR_NAME   Use the first available simulator with this name.
  STEVE_DERIVED_DATA         Override the DerivedData directory.

Examples:
  scripts/ci.sh
  STEVE_RUN_LIVE_SPEECH=1 scripts/ci.sh
EOF
}

for arg in "$@"; do
    case "$arg" in
        --live-speech)
            LIVE_SPEECH=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            usage >&2
            exit 2
            ;;
    esac
done

step() {
    printf '\n==> %s\n' "$1"
}

for tool in swift xcodebuild xcrun; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Required tool not found: $tool" >&2
        exit 1
    fi
done

SIMULATOR_UDID="${STEVE_IOS_SIMULATOR_UDID:-}"
if [[ -z "$SIMULATOR_UDID" ]]; then
    DEVICES="$(xcrun simctl list devices available)"
    SIMULATOR_LINE=""
    if [[ -n "${STEVE_IOS_SIMULATOR_NAME:-}" ]]; then
        SIMULATOR_LINE="$(printf '%s\n' "$DEVICES" | grep -F "$STEVE_IOS_SIMULATOR_NAME (" | head -n 1 || true)"
    else
        SIMULATOR_LINE="$(printf '%s\n' "$DEVICES" | grep -E '^[[:space:]]+iPhone' | grep -E '\(Booted\)' | head -n 1 || true)"
        if [[ -z "$SIMULATOR_LINE" ]]; then
            SIMULATOR_LINE="$(printf '%s\n' "$DEVICES" | grep -E '^[[:space:]]+iPhone' | head -n 1 || true)"
        fi
    fi
    if [[ -z "$SIMULATOR_LINE" ]]; then
        echo "No available iPhone Simulator found. Set STEVE_IOS_SIMULATOR_UDID or STEVE_IOS_SIMULATOR_NAME." >&2
        exit 1
    fi
    SIMULATOR_UDID="$(printf '%s\n' "$SIMULATOR_LINE" | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/')"
    if [[ -z "$SIMULATOR_UDID" ]]; then
        echo "Could not read a simulator UDID from: $SIMULATOR_LINE" >&2
        exit 1
    fi
fi

SIMULATOR_WAS_RUNNING=0
if xcrun simctl list devices | grep -F "$SIMULATOR_UDID" | grep -q '(Booted)'; then
    SIMULATOR_WAS_RUNNING=1
fi
cleanup() {
    if [[ "$SIMULATOR_WAS_RUNNING" == "0" ]]; then
        xcrun simctl shutdown "$SIMULATOR_UDID" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

IOS_DESTINATION="platform=iOS Simulator,id=$SIMULATOR_UDID"
SIMULATOR_LABEL="$(xcrun simctl list devices | grep -F "$SIMULATOR_UDID" | head -n 1 | sed -E 's/^[[:space:]]+//; s/ \([0-9A-Fa-f-]{36}\).*$//')"

for package in SteveCore SteveAI SteveTools SteveVoice SteveAvatar3D; do
    step "$package tests"
    (cd "$ROOT/Packages/$package" && swift test)
done

step "macOS build-for-testing"
xcodebuild build-for-testing \
    -project "$PROJECT" \
    -scheme SteveMac \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO

step "macOS UI tests (SteveMacUITests)"
MAC_TEST_ARGS=(
    test-without-building
    -project "$PROJECT"
    -scheme SteveMac
    -destination 'platform=macOS'
    -derivedDataPath "$DERIVED_DATA"
    -only-testing:SteveMacUITests
    CODE_SIGNING_ALLOWED=NO
)
if [[ "$LIVE_SPEECH" == "1" ]]; then
    echo "Live Speech test is enabled (opt-in). It still skips unless Speech is pre-authorized."
    TEST_RUNNER_STEVE_RUN_LIVE_SPEECH=1 xcodebuild "${MAC_TEST_ARGS[@]}"
else
    echo "Live Speech test is skipped by default (use --live-speech or STEVE_RUN_LIVE_SPEECH=1 to enable)."
    xcodebuild "${MAC_TEST_ARGS[@]}"
fi

# Boot the simulator and wait until it is ready so the UI test runner does not
# fail preflight checks while SpringBoard is still starting up.
if [[ "$SIMULATOR_WAS_RUNNING" == "0" ]]; then
    step "Boot iOS Simulator ($SIMULATOR_LABEL)"
    xcrun simctl boot "$SIMULATOR_UDID"
    xcrun simctl bootstatus "$SIMULATOR_UDID" -b
fi

step "iOS Simulator build-for-testing ($SIMULATOR_LABEL)"
xcodebuild build-for-testing \
    -project "$PROJECT" \
    -scheme Steve \
    -destination "$IOS_DESTINATION" \
    -derivedDataPath "$DERIVED_DATA"

step "iOS Simulator UI tests ($SIMULATOR_LABEL)"
xcodebuild test-without-building \
    -project "$PROJECT" \
    -scheme Steve \
    -destination "$IOS_DESTINATION" \
    -derivedDataPath "$DERIVED_DATA" \
    -only-testing:SteveUITests

printf '\nAll CI checks passed.\n'
