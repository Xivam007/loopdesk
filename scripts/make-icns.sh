#!/bin/sh
# Rebuilds the app icon from the logo.
#   Resources/Logo.png  (square logo on a plain light background, any size ≥ 1024)
#   → Resources/AppIcon.png  (1024×1024 on Apple's icon grid, transparent corners)
#   → Resources/AppIcon.icns (16…1024 px, @1x and @2x)
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
swift scripts/make-icon-from-image.swift Resources/Logo.png Resources/AppIcon.png
mkdir -p "$TMP/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon.png --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d Resources/AppIcon.png --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o Resources/AppIcon.icns
rm -rf "$TMP"
echo "Wrote Resources/AppIcon.png and Resources/AppIcon.icns"
