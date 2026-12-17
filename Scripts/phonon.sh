# Phonon 40M Multilingual and the default voice are CC BY-NC 4.0.
ptts=https://github.com/gradium-ai/xn-ptts/releases/download/v0.9.0
revision=6cd789ef4d045ecaaf164e8c49483f90f7346c48
fetch ptts-0.9.0.tar.gz 18acf6351ddee4c8aa91459a2844319276b2c619c1cd35cbd647920f0d34b01a \
    "$ptts/ptts-0.9.0-aarch64-apple-darwin.tar.gz"
echo "Phonon 40M and its voice are for noncommercial use under CC BY-NC 4.0."
files=(config.json default-voice.safetensors model.q8.gguf tokenizer.json)
for file in "${files[@]}"; do
    if [[ ! -s "Phonon/$file" ]]; then
        if ! command -v hf >/dev/null; then
            echo "Install the Hugging Face CLI, accept the model terms and run 'hf auth login'. See README.md." >&2
            exit 1
        fi
        hf download gradium/phonon-40m-multilingual "${files[@]}" --revision "$revision" --local-dir Phonon
        break
    fi
done
shasum -a 256 -c - <<'CHECKSUMS'
e312ab694d5ec1f79ccea520a2eeec989969ce07e9b4189ae7e9ad8e035ef82e  Phonon/config.json
dc537478eaadc1a5257fcda2e3501ab81e14c111a5d95a5838f350db2afd0f1a  Phonon/default-voice.safetensors
96fa067813244e0c6c5997b98ec2596b65ec8574b14916b48e97db056ff97e27  Phonon/model.q8.gguf
a5e8c6060bf927ed367314f21355148fdf4acff6fadb94e49c86bc7182449433  Phonon/tokenizer.json
CHECKSUMS
