#!/bin/bash
# Runs on the Mac (in ios/ of MatPaperMobile): generates the Xcode project and builds, tests or starts MatPaper in the simulator.
# MATKIT_LOCAL=1 builds with the checkout ../../MatKit (the folder beside this repository) instead of MatKit's tag (project.yml).
#   scripts/build.sh build         builds the app for the simulator
#   scripts/build.sh test          unit tests of the app in the simulator
#   scripts/build.sh run           builds, installs and starts the app in the simulator (the window of Simulator.app opens)
#   scripts/build.sh screenshots   the UI tests walking through every screen; PNGs in build/screenshots
#                                  (MatPhoto: MATPHOTO_SERVER + MATPHOTO_TOKEN for the walk through a real MatPhoto; MatDo: MATDO_DEMO=1, MATDO_SERVER, MATDO_TOKEN;
#                                  SCREENSHOT_ONLY=<test> runs one test of ScreenshotTests, SCREENSHOT_CLASS=<class> another class of the UI tests)
#   scripts/build.sh archive       the app as it ships: an unsigned Release archive and a look at it (scripts/testflight.sh)
#   scripts/build.sh testflight    the same signed and uploaded to TestFlight (docs/RELEASE.md)
# SIM_UDID picks a simulator; else build and run take the newest iPhone Pro (the one a person tries the app on), test and
# screenshots the newest iPhone Pro Max – and shut it down again when they booted it (SIM_KEEP=1 keeps it running).
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

app=MatPaper
bundle=info.schmoldt.matpaper
prefix=MATPAPER_
icon_source="MatPaper's mark wwwroot/icons/maskable.svg drawn at 1024 px without alpha"

command -v xcodegen >/dev/null || { echo "xcodegen is missing: brew install xcodegen (or its release in ~/bin)" >&2; exit 1; }

[ -f "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" ] || { echo "the icon of $app is missing: $icon_source" >&2; exit 1; }

# XcodeGen reads MATKIT_LOCAL (include matkit-local.yml): empty is off
export MATKIT_LOCAL=${MATKIT_LOCAL:-false}
if [ "$MATKIT_LOCAL" != false ]; then
  [ -f ../../MatKit/Package.swift ] || { echo "MATKIT_LOCAL: no MatKit in ../../MatKit" >&2; exit 1; }
  MATKIT_LOCAL=true
fi
xcodegen generate --quiet

# simulator <kind>: "Pro" or "Pro Max"
simulator() {
  if [ -n "${SIM_UDID:-}" ]; then echo "$SIM_UDID"; return; fi
  # the newest runtime lists last – twice under one name when two builds of it are installed (the first "iOS 27.2" had only
  # the iPhone Duo), so every section of that name counts; its first iPhone <n> <kind>, else its first iPhone
  local kind="$1" list runtime devices line
  list=$(xcrun simctl list devices available)
  runtime=$(echo "$list" | grep -E '^-- iOS [0-9.]+ --$' | tail -1)
  devices=$(echo "$list" | awk -v rt="$runtime" '/^-- /{on=($0==rt); next} on && /^ +iPhone/')
  line=$(echo "$devices" | grep -E "iPhone [0-9]+ $kind \\(" | head -1)
  [ -n "$line" ] || line=$(echo "$devices" | head -1)
  echo "$line" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'
}

# a simulator booted for a test run is shut down at the end, also when the run fails; one that already ran stays
shut_down_after() {
  if [ -z "${SIM_KEEP:-}" ] && ! xcrun simctl list devices | grep -qF "($1) (Booted)"; then
    trap "xcrun simctl shutdown $1 2>/dev/null || true" EXIT
  fi
}

pretty() {
  if command -v xcbeautify >/dev/null; then xcbeautify --quiet; else grep -E 'error:|warning: .*\.swift|\*\* .* \*\*|Test Case .* (passed|failed)|Executed [0-9]+ test' || true; fi
}

xcode() {
  set -o pipefail
  xcodebuild -project $app.xcodeproj -derivedDataPath build/dd "$@" 2>&1 | tee build/xcodebuild.log | pretty
}

mkdir -p build
case "${1:-test}" in
  build)
    udid=$(simulator Pro)
    # without a simulator (none installed yet) it still compiles for the platform
    if [ -n "$udid" ]; then dest="id=$udid"; else dest="generic/platform=iOS Simulator"; fi
    xcode -scheme "$app" -destination "$dest" build
    ;;
  test)
    udid=$(simulator "Pro Max")
    shut_down_after "$udid"
    # the test servers of the app go to its unit tests too (MatDo: LiveMatDoTests)
    for name in $(compgen -v | grep -E "^$prefix"); do
      export "TEST_RUNNER_$name=${!name}"
    done
    xcode -scheme "$app" -destination "id=$udid" ${TEST_ONLY:+-only-testing:${app}Tests/$TEST_ONLY} test
    ;;
  run)
    udid=$(simulator Pro)
    xcode -scheme "$app" -destination "id=$udid" build
    xcrun simctl boot "$udid" 2>/dev/null || true
    # Xcode 27 has no Simulator.app any more: DeviceHub (Xcode.app/Contents/Applications) shows devices and simulators
    sim_app="$(xcode-select -p)/Applications/Simulator.app"
    [ -d "$sim_app" ] || sim_app="$(xcode-select -p)/../Applications/DeviceHub.app"
    open "$sim_app" --args -CurrentDeviceUDID "$udid" \
      || echo "Simulator.app did not open (is someone signed in on the Mac?); the app runs in the simulator all the same" >&2
    xcrun simctl install "$udid" "build/dd/Build/Products/Debug-iphonesimulator/$app.app"
    # every MATPAPER_* goes to the app (SIMCTL_CHILD_), kept there (<prefix>KEEP=1): it stays connected when started from the home screen
    for name in $(compgen -v | grep -E "^$prefix"); do
      export "SIMCTL_CHILD_$name=${!name}"
    done
    export "SIMCTL_CHILD_${prefix}KEEP=1"
    # LAUNCH_ARGS: e.g. "-SimulateBackground refresh" (a background task right after the start)
    # shellcheck disable=SC2086
    xcrun simctl launch --terminate-running-process "$udid" "$bundle" ${LAUNCH_ARGS:-}
    echo "running on $udid"
    ;;
  screenshots)
    udid=$(simulator "Pro Max")
    shut_down_after "$udid"
    rm -rf build/screenshots build/screenshots.xcresult
    mkdir -p build/screenshots
    xcrun simctl boot "$udid" 2>/dev/null || true
    # every MATPAPER_* goes to the tests (TEST_RUNNER_), which hand it to the app; every SCREENSHOT_* too
    for name in $(compgen -v | grep -E "^($prefix|SCREENSHOT_)"); do
      export "TEST_RUNNER_$name=${!name}"
    done
    # SCREENSHOT_CLASS: another class of the UI tests (MatDo: ParityScreenshotTests), alone or with SCREENSHOT_ONLY
    only=""
    if [ -n "${SCREENSHOT_ONLY:-}" ]; then
      only="-only-testing:${app}UITests/${SCREENSHOT_CLASS:-ScreenshotTests}/$SCREENSHOT_ONLY"
    elif [ -n "${SCREENSHOT_CLASS:-}" ]; then
      only="-only-testing:${app}UITests/$SCREENSHOT_CLASS"
    fi
    TEST_RUNNER_SCREENSHOT_DIR="$PWD/build/screenshots" \
    TEST_RUNNER_SCREENSHOT_LANGUAGE="${SCREENSHOT_LANGUAGE:-de}" TEST_RUNNER_SCREENSHOT_LOCALE="${SCREENSHOT_LOCALE:-de_DE}" \
      xcode -scheme "${app}Screenshots" -destination "id=$udid" -resultBundlePath build/screenshots.xcresult \
        $only test
    ls build/screenshots
    ;;
  archive|testflight)
    bash scripts/testflight.sh "$1"
    ;;
  *)
    echo "unknown: $1" >&2
    exit 2
    ;;
esac
