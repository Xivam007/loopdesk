#!/bin/sh
# Makes the short clips the self-test needs (3 videos + 1 non-video file). Requires ffmpeg.
#   scripts/make-test-clips.sh [folder]   (default: ./test-media/selftest)
set -e
OUT="${1:-$(dirname "$0")/../test-media/selftest}"
mkdir -p "$OUT"
ffmpeg -v error -y -f lavfi -i "testsrc2=size=1280x720:rate=30" -t 2 -c:v libx264 -pix_fmt yuv420p "$OUT/a-bars.mp4"
ffmpeg -v error -y -f lavfi -i "mandelbrot=size=1280x720:rate=30" -t 2 -c:v libx264 -pix_fmt yuv420p "$OUT/b-fractal.mov"
ffmpeg -v error -y -f lavfi -i "life=size=1280x720:rate=30:mold=10" -t 2 -c:v libx264 -pix_fmt yuv420p "$OUT/c-life.m4v"
echo "not a video" > "$OUT/notes.txt"
echo "Test clips in $OUT"
echo "Run: build/Loopdesk.app/Contents/MacOS/Loopdesk --selftest \"$OUT\""
