#!/bin/sh
set -eu
cd "$(dirname "$0")"
APP="${1:-$PWD/build/Pippin.app}"
mkdir -p "$APP/Contents/MacOS" "$PWD/build/module-cache"
swiftc -parse-as-library -module-cache-path "$PWD/build/module-cache" -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" Sources/main.swift -o "$APP/Contents/MacOS/Pippin" -framework AppKit -framework AVFoundation -framework ScreenCaptureKit
ICONSET="$PWD/build/AppIcon.iconset"
mkdir -p "$ICONSET" "$APP/Contents/Resources"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
if ! iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
    # iconutil can be unavailable in restricted build environments; ICNS accepts PNG chunks.
    python3 - "$ICONSET" "$APP/Contents/Resources/AppIcon.icns" <<'PYICON'
import pathlib, struct, sys
icons = pathlib.Path(sys.argv[1])
types = {"icp4": "icon_16x16.png", "icp5": "icon_32x32.png", "icp6": "icon_32x32@2x.png", "ic07": "icon_128x128.png", "ic08": "icon_256x256.png", "ic09": "icon_512x512.png", "ic10": "icon_512x512@2x.png"}
chunks = []
for kind, name in types.items():
    data = (icons / name).read_bytes()
    chunks.append(kind.encode() + struct.pack(">I", len(data) + 8) + data)
data = b"".join(chunks)
pathlib.Path(sys.argv[2]).write_bytes(b"icns" + struct.pack(">I", len(data) + 8) + data)
PYICON
fi
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
