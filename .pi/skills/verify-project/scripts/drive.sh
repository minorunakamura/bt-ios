#!/bin/sh
# Operates BT, already running on a booted simulator, as a user would.
#   drive.sh <simulator udid> <build directory> <step>...
# Steps, in order:
#   translate            tap the translate button
#   state                print the translate button's value and whether it is enabled
#   wait <value> <s>     wait until the button's value is this (オフ, 翻訳中, 見えている所だけ, 停止中, 完了); fails after <s> seconds
#   open <text>          type into the address field and press return
#   address              print what the address field shows
#   scroll               swipe up once in the web view
#   tap <label>          tap a button of the page
#   press <label>        tap the first button of the app's own screen whose label starts with <label>, scrolling to it if needed
#   home                 go to the home screen; prints the time
#   return               bring the app back to the front; prints the time
#   quit                 end the app in the app switcher, as a user does; no step for the app can follow
#   sleep <s>
#   page <file>          write the web view's texts and links as VoiceOver sees them, one per line
#   view <file>          the same, only for what is on the screen; prints the time
#   screen <file>        write the app's own screen, without the page, as VoiceOver sees it, one per line: "text <label>",
#                        "link <label>", "progress <label> <value>", "button <label> [selected] enabled|disabled"
#   top <text>           print how far below the top of the screen the web view's first text starting with <text> is
#   screenshot <file>    save the screen as PNG
set -eu
udid=$1 build=$2
shift 2
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$build"
if ! ls "$build"/dd/Build/Products/*.xctestrun >/dev/null 2>&1; then
    cp "$here"/drive/* "$build"
    xcodegen generate --quiet --spec "$build/project.yml"
    xcodebuild build-for-testing -quiet -project "$build/Drive.xcodeproj" -scheme Drive \
        -destination "id=$udid" -derivedDataPath "$build/dd"
fi
steps=$(printf '%s\n' "$@")
status=0
TEST_RUNNER_DRIVE_STEPS="$steps" xcodebuild test-without-building -project "$build/Drive.xcodeproj" -scheme Drive \
    -destination "id=$udid" -derivedDataPath "$build/dd" >"$build/last.log" 2>&1 || status=$?
grep -E '^DRIVE|error:' "$build/last.log" || true
exit "$status"
