#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
helper="${1:-$(command -v ffmpeg || true)}"
if [ -z "$helper" ] || [ ! -x "$helper" ]; then
  echo "Usage: bash build.sh /absolute/path/to/ffmpeg" >&2
  exit 1
fi
if ! "$helper" -hide_banner -filters 2>/dev/null | grep 'minterpolate' >/dev/null; then
  echo "FFmpeg must include minterpolate." >&2
  exit 1
fi
if ! "$helper" -hide_banner -encoders 2>/dev/null | grep 'libx264' >/dev/null; then
  echo "FFmpeg must include libx264." >&2
  exit 1
fi
app="dist/Flow60.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources" .build
cp Info.plist "$app/Contents/Info.plist"
cp Flow60.icns "$app/Contents/Resources/Flow60.icns"
cp "$helper" "$app/Contents/Helpers/ffmpeg"
swiftc -swift-version 5 -module-cache-path .build -target "$(uname -m)-apple-macos13.0" -O Engine.swift Motion.swift main.swift -o "$app/Contents/MacOS/Flow60"
codesign --force --sign - "$app/Contents/Helpers/ffmpeg"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"
