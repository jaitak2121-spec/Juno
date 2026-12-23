#!/bin/sh
set -eu
source_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
destination=${1:-"$source_dir/build"}
app="$destination/Juno.app"
build_tmp=$(mktemp -d)
trap 'rm -rf "$build_tmp"' EXIT
sdk=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$source_dir/Info.plist" "$app/Contents/Info.plist"
cp "$source_dir/face_embedding.py" "$source_dir/speaker_embedding.py" "$source_dir/account_sync.py" "$app/Contents/Resources/"
cp "$source_dir/Freefall-LICENSE" "$app/Contents/Resources/"
helper="$app/Contents/Library/LoginItems/Juno Listener.app"
mkdir -p "$helper/Contents/MacOS"
cp "$source_dir/WakeHelper.plist" "$helper/Contents/Info.plist"
for architecture in arm64 x86_64; do
    xcrun clang -fobjc-arc -fblocks -target "$architecture-apple-macosx13.0" -isysroot "$sdk" -c "$source_dir/Microphone.m" -o "$build_tmp/tap.o"
    xcrun swiftc -import-objc-header "$source_dir/Microphone.h" "$build_tmp/tap.o" -swift-version 5 -O -target "$architecture-apple-macosx13.0" -sdk "$sdk" \
        -module-cache-path "$build_tmp/modules" "$source_dir/WakeListener.swift" "$source_dir/WakeHelper.swift" \
        -o "$build_tmp/JunoListener-$architecture"
    xcrun swiftc -import-objc-header "$source_dir/Microphone.h" "$build_tmp/tap.o" -swift-version 5 -O -target "$architecture-apple-macosx13.0" -sdk "$sdk" \
        -module-cache-path "$build_tmp/modules" "$source_dir/Commands.swift" "$source_dir/VoiceIntent.swift" "$source_dir/DeskPlan.swift" \
        "$source_dir/FaceSample.swift" "$source_dir/OwnerVoice.swift" "$source_dir/WakeListener.swift" "$source_dir/AppUpdate.swift" "$source_dir/ImageScan.swift" \
        "$source_dir/VoiceNotes.swift" "$source_dir/desktop-control/app/Sources/FreefallClient/BilingualVoice.swift" "$source_dir/AssistantOrb.swift" "$source_dir/ScreenPlan.swift" "$source_dir/DeskAssistant.swift" \
        -o "$build_tmp/DeskAssistant-$architecture"
done
xcrun lipo -create "$build_tmp/DeskAssistant-arm64" "$build_tmp/DeskAssistant-x86_64" -output "$app/Contents/MacOS/DeskAssistant"
xcrun lipo -create "$build_tmp/JunoListener-arm64" "$build_tmp/JunoListener-x86_64" -output "$helper/Contents/MacOS/JunoListener"
codesign --force --sign - "$helper"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/DeskAssistant" --self-test
printf 'Built %s\n' "$app"
