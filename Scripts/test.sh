#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
work=$(mktemp -d "${TMPDIR:-/tmp}/pico-smartype-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT

function run_check() {
    local test_name="$1"
    shift
    swiftc -parse-as-library "$@" "$root/Tests/$test_name.swift" -o "$work/$test_name"
    "$work/$test_name"
}

run_check GestureChecks "$root/Sources/GestureCore.swift"
run_check TrackpadChecks "$root/Sources/GestureCore.swift" "$root/Sources/TrackpadEngine.swift"
run_check OutputChecks "$root/Sources/GestureCore.swift" "$root/Sources/TrackpadEngine.swift" "$root/Sources/TrackpadOutput.swift"
run_check ShortcutChecks "$root/Sources/GestureCore.swift" "$root/Sources/Shortcuts.swift"
run_check PinchChecks "$root/Sources/GestureCore.swift"
run_check PinchNavigationChecks "$root/Sources/GestureCore.swift" "$root/Sources/PinchNavigation.swift"
run_check HandbackChecks "$root/Sources/PrecisionMode.swift"
run_check PrecisionStartupChecks "$root/Sources/PrecisionMode.swift"
run_check PrecisionModeTransitionChecks "$root/Sources/PrecisionMode.swift"
run_check UpdateCheckTests "$root/Sources/UpdateCheck.swift"

swiftc -parse-as-library "$root/Tests/PrecisionModeCheck.swift" -o "$work/native"
"$work/native" --self-test

fixture="$work/Restart Fixture.app"
mkdir -p "$fixture/Contents/MacOS"
cp "$root/Resources/Info.plist" "$fixture/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable RestartFixture' "$fixture/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier org.xr-vibe-lab.pico-smartype-plus.restart-fixture' "$fixture/Contents/Info.plist"
swiftc "$root/Tests/RestartFixture.swift" -o "$fixture/Contents/MacOS/RestartFixture"
codesign --force --sign - "$fixture"
swiftc "$root/Sources/AppRelaunch.swift" "$root/Tests/AppRelaunchCheck.swift" -o "$work/restart"
"$work/restart" "$fixture"

print 'PASS: all deterministic checks completed'
