#!/bin/sh
set -eu
source_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
destination=${1:-"$source_dir/build"}
app="$destination/Orion.app"
build_tmp=$(mktemp -d)
trap 'rm -rf "$build_tmp"' EXIT
sdk=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$source_dir/Info.plist" "$app/Contents/Info.plist"
cp "$source_dir/face_embedding.py" "$source_dir/speaker_embedding.py" "$source_dir/account_sync.py" "$app/Contents/Resources/"
cp "$source_dir/Freefall-LICENSE" "$app/Contents/Resources/"
for architecture in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -target "$architecture-apple-macosx13.0" -sdk "$sdk" \
        -module-cache-path "$build_tmp/modules" "$source_dir/Commands.swift" "$source_dir/VoiceIntent.swift" "$source_dir/DeskPlan.swift" \
        "$source_dir/FaceSample.swift" "$source_dir/OwnerVoice.swift" "$source_dir/WakeListener.swift" "$source_dir/AppUpdate.swift" "$source_dir/ImageScan.swift" \
        "$source_dir/VoiceNotes.swift" "$source_dir/desktop-control/app/Sources/FreefallClient/BilingualVoice.swift" "$source_dir/AssistantOrb.swift" "$source_dir/ScreenPlan.swift" "$source_dir/DeskAssistant.swift" \
        -o "$build_tmp/DeskAssistant-$architecture"
done
xcrun lipo -create "$build_tmp/DeskAssistant-arm64" "$build_tmp/DeskAssistant-x86_64" -output "$app/Contents/MacOS/DeskAssistant"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/DeskAssistant" --self-test
printf 'Built %s\n' "$app"
