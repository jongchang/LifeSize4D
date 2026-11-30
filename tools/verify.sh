#!/bin/bash
# Runs the checks a PR must pass before review.
# Usage (Mac terminal, any folder inside the repo or worktree):
#   tools/verify.sh          # swift test for Renderer, Packages/ScenePath and Packages/SpaceModel
#   tools/verify.sh --sim    # the above, plus a visionOS Simulator build of the app (no code signing)
# Exits non-zero if any step fails. The --sim build log is written to build/verify-sim.log.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)

RUN_SIM_BUILD=0
for arg in "$@"; do
    case "$arg" in
        --sim) RUN_SIM_BUILD=1 ;;
        -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
        *) echo "verify: unknown argument: $arg" >&2; exit 2 ;;
    esac
done

step() { printf '\n==> %s\n' "$1"; }

step "Renderer: swift test"
(cd "$ROOT/Renderer" && swift test)

step "Packages/ScenePath: swift test"
(cd "$ROOT/Packages/ScenePath" && swift test)

step "Packages/SpaceModel: swift test"
(cd "$ROOT/Packages/SpaceModel" && swift test)

if [[ $RUN_SIM_BUILD -eq 1 ]]; then
    step "App: visionOS Simulator build (CODE_SIGNING_ALLOWED=NO)"
    mkdir -p "$ROOT/build"
    LOG="$ROOT/build/verify-sim.log"
    if xcodebuild -project "$ROOT/App/LifeSize4D.xcodeproj" -scheme LifeSize4D -configuration Debug \
        -destination 'generic/platform=visionOS Simulator' \
        -derivedDataPath "$ROOT/build/DerivedData" \
        CODE_SIGNING_ALLOWED=NO build > "$LOG" 2>&1; then
        grep -E ' warning: ' "$LOG" | sort -u | head -20 || true
        echo "BUILD SUCCEEDED (log: build/verify-sim.log)"
    else
        grep -E ' error: ' "$LOG" | sort -u | head -40 || true
        tail -5 "$LOG"
        echo "BUILD FAILED (log: build/verify-sim.log)" >&2
        exit 1
    fi
fi

step "verify: all passed"
