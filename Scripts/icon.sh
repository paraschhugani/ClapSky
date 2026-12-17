#!/bin/bash
# Optional, only needed after editing Assets/ClapSky.svg. Requires librsvg.
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d "${TMPDIR:-/tmp}/clapsky-icon.XXXXXX")
trap 'rm -rf -- "$temp"' EXIT
folder="$temp/ClapSky.iconset"
mkdir "$folder"
for n in 16 32 128 256 512; do
    rsvg-convert -w "$n" Assets/ClapSky.svg -o "$folder/icon_${n}x${n}.png"
    rsvg-convert -w "$((2*n))" Assets/ClapSky.svg -o "$folder/icon_${n}x${n}@2x.png"
done
iconutil -c icns "$folder" -o Assets/ClapSky.icns
