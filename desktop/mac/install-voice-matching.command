#!/bin/sh
set -eu
umask 077
root="$HOME/Library/Application Support/Opportunity Desk/Voice"
model_url="https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx"
model_hash="53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b"
python3 -c 'import sys; assert (3, 9) <= sys.version_info[:2] <= (3, 14), "Use Python 3.9–3.14."'
mkdir -p "$root"
chmod 700 "$root"
model_tmp=$(mktemp "$root/model.XXXXXX")
trap 'rm -f "$model_tmp"' EXIT
curl -fLSs --retry 2 --max-time 180 "$model_url" -o "$model_tmp"
printf '%s  %s\n' "$model_hash" "$model_tmp" | shasum -a 256 -c -
python3 -m venv "$root/runtime"
"$root/runtime/bin/python" -m pip install --disable-pip-version-check --only-binary=:all: sherpa-onnx==1.13.8 'numpy>=1.26,<3'
"$root/runtime/bin/python" -c 'import numpy, sherpa_onnx'
mv -f "$model_tmp" "$root/model.onnx"
printf '%s\n' 'Voice matching is ready. Open Orion → Voice setup → Owner voice.'

# Optional local people recognition with OpenCV Zoo YuNet and SFace.
"$root/runtime/bin/python" -m pip install --disable-pip-version-check --only-binary=:all: opencv-python-headless==4.13.0.92
install_face_model() {
    curl -fLSs --retry 2 --max-time 180 "https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/$1/$2" -o "$model_tmp"
    printf '%s  %s\n' "$3" "$model_tmp" | shasum -a 256 -c -
    mv -f "$model_tmp" "$root/$2"
}
install_face_model face_detection_yunet face_detection_yunet_2023mar.onnx 8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4
install_face_model face_recognition_sface face_recognition_sface_2021dec.onnx 0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79
printf '%s\n' 'Local people recognition is ready.'
