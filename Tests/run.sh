#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/Flow60.app/Contents"
exe="$app/MacOS/Flow60"
ff="$app/Helpers/ffmpeg"
tmp="$(mktemp -d "$PWD/.build/test.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
"$ff" -loglevel error -f lavfi -i "color=black:s=160x96:r=24:d=2" \
    -f lavfi -i "anullsrc=r=48000:cl=stereo:d=2" \
    -vf "drawbox=x=40:y=20:w=30:h=30:t=fill:c=white:enable='between(n,16,22)'" \
    -c:v libx264 -c:a aac "$tmp/hand test.mp4"
swiftc -swift-version 5 -suppress-warnings -module-cache-path .build Engine.swift Motion.swift Tests/main.swift -o "$tmp/unit"
"$tmp/unit" "$tmp/hand test.mp4"
"$exe" --convert "$tmp/hand test.mp4" --adaptive > "$tmp/log"
grep -E 'Adaptive · [1-9][0-9]? of 120 frames protected' "$tmp/log" | head -1
grep -Eq 'Adaptive · [1-9][0-9]? of 120 frames protected' "$tmp/log"
out="$tmp/hand test-60fps.mp4"
"$exe" --convert "$out" | grep 'Already 60 fps'
"$exe" --convert "$tmp/hand test.mp4" --standard > "$tmp/standard"
test -f "$tmp/hand test-60fps-2.mp4"
if grep -q 'Adaptive' "$tmp/standard"; then exit 1; fi
"$ff" -loglevel error -f lavfi -i "color=gray:s=96x160:r=30:d=1" -c:v libx264 "$tmp/still.mp4"
"$exe" --convert "$tmp/still.mp4" --adaptive > "$tmp/still"
grep -q 'Adaptive · 0 of 60 frames protected' "$tmp/still"
for f in "$out" "$tmp/still-60fps.mp4"; do
    "$ff" -v error -i "$f" -map 0:v:0 -f framemd5 - > "$tmp/sums"
    grep -q '^#tb 0: 1/60' "$tmp/sums"
    count=60
    if [[ "$f" == "$out" ]]; then count=120; fi
    test "$(grep -c '^0,' "$tmp/sums")" -eq "$count"
done
for f in "$tmp/hand test.mp4" "$out"; do
    "$ff" -v error -i "$f" -map 0:a:0 -c:a copy -f hash - >> "$tmp/audio"
done
test "$(sort -u "$tmp/audio" | wc -l)" -eq 1
"$ff" -v error -f lavfi -i "color=black:s=320x180:r=24:d=1" -f lavfi -i "testsrc2=s=64x64:r=24:d=1" -filter_complex "[0:v][1:v]overlay=x=16+8*n:y=60" -c:v libx264 -crf 10 "$tmp/slide.mp4"
"$exe" --convert "$tmp/slide.mp4" > "$tmp/smooth"
# A continuously moving patch must advance through the middle of the shot.
# Ignore end padding. Count low-change steps after lossy encoding.
"$ff" -v error -i "$tmp/slide-60fps.mp4" \
    -vf 'crop=320:80:0:52,tblend=all_mode=difference,signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-' \
    -f null - | awk -F= '/YAVG/{n++; if(n>4 && n<55 && $2<0.5) pauses++}
      END {print "Smooth motion test:", pauses+0, "near-still steps"; if(n!=59 || pauses>1)exit 1}'
echo "CLI tests passed"
