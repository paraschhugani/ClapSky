#!/bin/bash
# Offline tests using local synthetic audio, without accessing the microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
cache="${CLAPSKY_WAKE_CACHE:-$HOME/Library/Caches/ClapSky-build}"
contents="$root/build/ClapSky.app/Contents"
model="$contents/Resources/Wake"
test -s "$model/encoder.onnx" || { echo 'Build ClapSky first.'; exit 1; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/clapsky-check.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$cache" "$tmp/lib"
(cd "$cache" && scratch="$tmp" && source "$root/Scripts/fetch.sh" && source "$root/Sources/Wake/dependencies.sh")
tar -xjf "$cache/lib.tar.bz2" -C "$tmp/lib" --strip-components 1
swift=(-swift-version 5 -O -target arm64-apple-macosx15.0 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$tmp/modules}")
for suite in Detector Variants; do
    xcrun swiftc "${swift[@]}" Sources/ClapDetector.swift "Tests/$suite/main.swift" -o "$tmp/$suite"
    "$tmp/$suite"
done
xcrun swiftc "${swift[@]}" Sources/{ReplyReader,ReplyText,Skydive}.swift Tests/Reader/main.swift -o "$tmp/reader"
"$tmp/reader"
if [[ -x "$contents/MacOS/ptts" ]]; then
    env -i HF_HUB_OFFLINE=1 "$contents/MacOS/ptts" --model "$contents/Resources/Phonon" \
        --lang en --quant q8 --device cpu --threads 2 -o "$tmp/test.wav" -- "Hello from ClapSky."
    test -s "$tmp/test.wav"
    afinfo "$tmp/test.wav" | grep 'estimated duration'
fi
bash Tests/samples.sh "$tmp/voices"
xcrun clang++ -std=c++17 -Os -mmacosx-version-min=15 -I"$cache" -c Sources/Wake/Wake.cpp -o "$tmp/Wake.o"
libs=("$tmp/Wake.o" "$tmp"/lib/lib/*.a -lc++ -framework Accelerate -framework CoreML -Xlinker -dead_strip)
for suite in Tests Tests/Stream; do
    xcrun swiftc "${swift[@]}" -import-objc-header Sources/Wake/Wake.h Sources/{WakePhrase,ClapDetector}.swift \
        "$suite/main.swift" "${libs[@]}" -o "$tmp/test"
    if [[ $suite = Tests ]]; then
        for rate in 16000 44100 48000; do "$tmp/test" "$model" "$rate" "$tmp"/voices/*.wav; done
    else
        "$tmp/test" "$model" "$tmp/voices/Rishi-Hey Skydive.wav" "$tmp/voices/Daniel-Hey Skype.wav" \
            "$tmp/voices/Samantha-Hey Skydive.wav"
    fi
done
