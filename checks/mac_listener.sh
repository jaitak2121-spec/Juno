#!/bin/sh
# Validate the built login item without starting it, recording or changing login settings.
set -eu
app=${1:-desktop/mac/build/Juno.app}
helper="$app/Contents/Library/LoginItems/Juno Listener.app"
codesign --verify --deep --strict "$app"
codesign --verify --strict "$helper"
plist="$helper/Contents/Info.plist"
plutil -lint "$plist"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = app.opportunitydesk.voice.wake
test "$(plutil -extract LSUIElement raw "$plist")" = true
test -n "$(plutil -extract NSMicrophoneUsageDescription raw "$plist")"
test -n "$(plutil -extract NSSpeechRecognitionUsageDescription raw "$plist")"
bin="$helper/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
test -x "$bin"
for arch in $(lipo -archs "$app/Contents/MacOS/DeskAssistant"); do
    lipo -verify_arch "$arch" "$bin"
done
"$app/Contents/MacOS/DeskAssistant" --self-test
printf 'Juno Listener packaging and wake checks passed.\n'
