# Called inside the cache directory by build.sh and Tests/run.sh.
fetch() {
    local path=$1 hash=$2 url=$3
    if [[ ! -f "$path" ]]; then
        local part="$scratch/$(basename "$path").part"
        echo "Downloading $path"
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$url" -o "$part"
        echo "$hash  $part" | shasum -a 256 -c -s -
        mv "$part" "$path"
    fi
    if ! echo "$hash  $path" | shasum -a 256 -c -; then
        echo "Checksum mismatch. Remove $PWD/$path and try again." >&2
        exit 1
    fi
}
