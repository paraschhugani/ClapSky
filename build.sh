#!/bin/bash
set -euo pipefail

speech=false
if [[ $# -eq 1 && $1 == --with-phonon ]]; then
    speech=true
elif [[ $# -ne 0 ]]; then
    echo "Usage: ./build.sh [--with-phonon]" >&2
    exit 2
fi

cd -- "$(dirname -- "$0")"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/clapsky-build.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
app="$scratch/ClapSky.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp Assets/ClapSky.icns "$app/Contents/Resources/"

# A fresh build downloads the runtime and models. Reuse only verified files.
cache="${CLAPSKY_WAKE_CACHE:-$HOME/Library/Caches/ClapSky-build}"
mkdir -p "$cache" "$scratch/lib" "$scratch/model" "$scratch/ptts"
sourceRoot="$PWD"
(
    cd "$cache"
    source "$sourceRoot/Scripts/fetch.sh"
    source "$sourceRoot/Sources/Wake/dependencies.sh"
    if $speech; then source "$sourceRoot/Scripts/phonon.sh"; fi
)

res="$app/Contents/Resources"
mkdir -p "$res/Licenses" "$res/Wake"
if $speech; then
    mkdir -p "$res/Phonon"
    tar -xzf "$cache/ptts-0.9.0.tar.gz" -C "$scratch/ptts" --strip-components 1
    cp "$scratch/ptts/ptts" "$app/Contents/MacOS/"
    codesign --force --sign - "$app/Contents/MacOS/ptts"
    cp "$scratch/ptts/"LICENSE-{APACHE,MIT} "$res/Licenses/"
    cp "$cache/Phonon/"{config.json,default-voice.safetensors,model.q8.gguf,tokenizer.json} "$res/Phonon/"
fi
cp LICENSE THIRD_PARTY.md "$res/Licenses/"

tar -xjf "$cache/lib.tar.bz2" -C "$scratch/lib" --strip-components 1
tar -xjf "$cache/model.tar.bz2" -C "$scratch/model" --strip-components 1
for part in encoder decoder joiner; do
    cp "$scratch/model/$part"-*-64.int8.onnx "$res/Wake/$part.onnx"
done
cp "$scratch/model/"{tokens.txt,README.md} "$res/Wake/"
cp "$cache/"{k2-fsa.license,microsoft.license,ThirdPartyNotices.txt} "$res/Licenses/"
cp Sources/Wake/Skywake-* "$res/Licenses/"
xcrun clang++ -std=c++17 -Os -mmacosx-version-min=15.0 -I"$cache" \
    -c Sources/Wake/Wake.cpp -o "$scratch/Wake.o"
xcrun swiftc -swift-version 5 -Osize -target arm64-apple-macosx15.0 \
    -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" -warnings-as-errors \
    -import-objc-header Sources/Wake/Wake.h Sources/*.swift "$scratch/Wake.o" \
    "$scratch"/lib/lib/*.a -lc++ -framework Accelerate -framework CoreML -Xlinker -dead_strip \
    -o "$app/Contents/MacOS/ClapSky"
strip -x "$app/Contents/MacOS/ClapSky"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

mkdir -p build
if [[ -d build/ClapSky.app ]]; then
    mv build/ClapSky.app "$scratch/previous.app"
fi
if ! mv "$app" build/ClapSky.app; then
    if [[ -d "$scratch/previous.app" ]]; then mv "$scratch/previous.app" build/ClapSky.app; fi
    exit 1
fi
echo "Built $PWD/build/ClapSky.app"
