#!/bin/zsh
set -eu
cd "${0:A:h}"
target=${1:?Pass an absolute destination ending in .app}
contents="$target/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp Info.plist "$contents/"
cp Resources/FluentEmoji-LICENSE.txt "$contents/Resources/"
tempdir=$(mktemp -d)
trap 'rm -rf "$tempdir"' EXIT
icons="$tempdir/StudyTimer.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -s format png -z "$size" "$size" Resources/timer_clock.svg --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -s format png -z "$double" "$double" Resources/timer_clock.svg --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$contents/Resources/StudyTimer.icns"
python3 - "$contents/Resources/StudyTimer.icns" <<'PY'
import struct
import sys
from pathlib import Path

def clean_png(data):
    result = bytearray(data[:8])
    pos = 8
    while pos < len(data):
        length, kind = struct.unpack_from(">I4s", data, pos)
        end = pos + length + 12
        if kind not in (b"eXIf", b"tEXt", b"iTXt", b"zTXt", b"tIME"):
            result += data[pos:end]
        pos = end
    return result

path = Path(sys.argv[1])
data = path.read_bytes()
chunks = bytearray()
offset = 8
while offset < len(data):
    kind, length = struct.unpack_from(">4sI", data, offset)
    payload = data[offset + 8:offset + length]
    offset += length
    if kind == b"TOC ":  # Optional table of the old chunk sizes.
        continue
    if payload.startswith(b"\x89PNG\r\n\x1a\n"):
        payload = clean_png(payload)
    chunks += struct.pack(">4sI", kind, len(payload) + 8) + payload
path.write_bytes(struct.pack(">4sI", b"icns", len(chunks) + 8) + chunks)
PY
architectures=("$(uname -m)")
if [[ ${2-} == --universal ]]; then architectures=(arm64 x86_64); fi
slices=()
for architecture in "${architectures[@]}"; do
    slice="$tempdir/StudyTimer-$architecture"
    xcrun swiftc -swift-version 6 -O -whole-module-optimization -module-name StudyTimer \
        -file-prefix-map "$PWD=." -file-compilation-dir . \
        -target "$architecture-apple-macosx26.0" Sources/*.swift -o "$slice"
    xcrun strip -S -x "$slice"
    slices+=("$slice")
done
xcrun lipo -create "${slices[@]}" -output "$contents/MacOS/StudyTimer"
codesign --force --options runtime --sign - "$target"
