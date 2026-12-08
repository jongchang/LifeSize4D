#!/bin/bash
# Runs the checks a PR must pass before review.
# Usage (Mac terminal, any folder inside the repo or worktree):
#   tools/verify.sh          # swift test for Renderer, Packages/ScenePath and Packages/SpaceModel
#   tools/verify.sh --sim    # the above, plus a visionOS Simulator build of the app (no code signing)
#   tools/verify.sh --ios    # plus a device build of the iPhone app in AppiOS (no code signing); can be added to --sim
# Exits non-zero if any step fails. Build logs: build/verify-sim.log, build/verify-ios.log.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)

RUN_SIM_BUILD=0
RUN_IOS_BUILD=0
for arg in "$@"; do
    case "$arg" in
        --sim) RUN_SIM_BUILD=1 ;;
        --ios) RUN_IOS_BUILD=1 ;;
        -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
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

# Usage: build_app <project> <scheme> <destination> <derived data folder> <log name>
build_app() {
    mkdir -p "$ROOT/build"
    local log="$ROOT/build/$5"
    if xcodebuild -project "$ROOT/$1" -scheme "$2" -configuration Debug -destination "$3" \
        -derivedDataPath "$ROOT/build/$4" CODE_SIGNING_ALLOWED=NO build > "$log" 2>&1; then
        grep -E ' warning: ' "$log" | sort -u | head -20 || true
        echo "BUILD SUCCEEDED (log: build/$5)"
    else
        grep -E ' error: ' "$log" | sort -u | head -40 || true
        tail -5 "$log"
        echo "BUILD FAILED (log: build/$5)" >&2
        exit 1
    fi
}

if [[ $RUN_SIM_BUILD -eq 1 ]]; then
    step "App: visionOS Simulator build (CODE_SIGNING_ALLOWED=NO)"
    build_app App/LifeSize4D.xcodeproj LifeSize4D 'generic/platform=visionOS Simulator' DerivedData verify-sim.log
fi

# RealityKit does not draw splats in the iOS simulator, so this builds for a device. It does not need an iPhone.
if [[ $RUN_IOS_BUILD -eq 1 ]]; then
    step "AppiOS: iOS device build (CODE_SIGNING_ALLOWED=NO)"
    build_app AppiOS/LifeSize4DAR.xcodeproj LifeSize4DAR 'generic/platform=iOS' DerivedData-ios verify-ios.log
fi

step "verify: all passed"
