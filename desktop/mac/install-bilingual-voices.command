#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
dir="$HOME/Library/Application Support/Opportunity Desk/Voices"
cache="${1:-$dir}"
umask 077
mkdir -p "$dir"
python3 -m venv "$dir/env"
"$dir/env/bin/python" -m pip install --disable-pip-version-check 'kokoro-onnx==0.6.1'
fetch() {
    target="$dir/$2"
    if [ -f "$cache/$1" ]; then
        cp "$cache/$1" "$target.part"
    else
        curl -fsSL --retry 3 "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/$1" -o "$target.part"
    fi
    printf '%s  %s\n' "$3" "$target.part" | shasum -a 256 -c -
    mv "$target.part" "$target"
}
fetch kokoro-v1.0.int8.onnx model.onnx 6e742170d309016e5891a994e1ce1559c702a2ccd0075e67ef7157974f6406cb
fetch voices-v1.0.bin voices.bin bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d
cp "$here/../../app/src/main/assets/hinglish.tsv" "$dir/"
cp "$here/speak.py" "$dir/"
printf 'Hmm?' | "$dir/env/bin/python" -I "$dir/speak.py" > "$dir/wake.part"
mv "$dir/wake.part" "$dir/wake.wav"
