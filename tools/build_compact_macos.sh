#!/bin/sh
# Build a standalone CLI with the same commands and bundled resources.
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
    echo "Requires the macOS toolchain" >&2
    exit 1
fi
dest=out/compact
mkdir -p "$dest"
set -- -c release --scratch-path .build/compact -Xswiftc -Osize -Xcc -Oz -Xcxx -Oz \
    -Xlinker -dead_strip -Xswiftc -Xfrontend -Xswiftc -disable-reflection-metadata \
    -Xlinker -no_function_starts
swift build "$@"
cp "$(swift build "$@" --show-bin-path)/solv3d" "$dest/solv3d"
strip -u -r "$dest/solv3d"
codesign -f -s - "$dest/solv3d"
codesign --verify "$dest/solv3d"
"$dest/solv3d" spec >/dev/null
wc -c "$dest/solv3d"
