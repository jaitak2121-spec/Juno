#!/bin/sh
set -eu

destination=$1
mkdir -p "$destination/assets"
tmp=$(mktemp -d "$destination/voice.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
repo=https://github.com/k2-fsa/sherpa-onnx/releases/download

fetch() {
    curl -fLsS --retry 2 --max-time 180 "$repo/$1" -o "$tmp/$2"
    printf '%s  %s\n' "$3" "$tmp/$2" | shasum -a 256 -c -
}

fetch v1.13.8/sherpa-onnx-1.13.8.aar sherpa.aar 633c24321e06b1fe79feafa03ea16cbc0f8a286641e2da3559bac91bdb13bd96
fetch speaker-recongition-models/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx speaker.onnx \
    53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b
fetch asr-models/sherpa-onnx-moonshine-tiny-en-quantized-2026-02-27.tar.bz2 moonshine.tar.bz2 \
    9ec31b342d8fa3240c3b81b8f82e1cf7e3ac467c93ca5a999b741d5887164f8d
tar -xjf "$tmp/moonshine.tar.bz2" -C "$tmp"
mkdir -p "$destination/assets/moonshine"
for file in encoder_model.ort decoder_model_merged.ort tokens.txt LICENSE; do
    mv "$tmp/sherpa-onnx-moonshine-tiny-en-quantized-2026-02-27/$file" "$destination/assets/moonshine/$file"
done
mv "$tmp/speaker.onnx" "$destination/assets/speaker.onnx"
mv "$tmp/sherpa.aar" "$destination/sherpa.aar"

fetch tts-models/kokoro-int8-multi-lang-v1_0.tar.bz2 kokoro.tar.bz2 \
    72c347230107ef8a31098ec4d468a605244beef5f1ed00db97efa13518800653
tar -xjf "$tmp/kokoro.tar.bz2" -C "$tmp"
mkdir -p "$destination/assets/kokoro"
for file in model.int8.onnx tokens.txt voices.bin LICENSE espeak-ng-data; do
    cp -R "$tmp/kokoro-int8-multi-lang-v1_0/$file" "$destination/assets/kokoro/"
done
