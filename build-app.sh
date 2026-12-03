#!/bin/sh
# Builds Loopdesk.app (with the Loopdesk.saver screen saver inside) into ./build.
#   --install  also copies the app to ~/Applications and the saver to ~/Library/Screen Savers
#   --release  also makes build/Loopdesk-<version>.zip and .dmg (+ .sha256) for a GitHub release
set -e
cd "$(dirname "$0")"

VERSION="0.10.2"
APP="build/Loopdesk.app"
SAVER="build/Loopdesk.saver"

# 1. App: universal (Apple Silicon + Intel)
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Loopdesk"

# 2. Screen saver (a loadable bundle; arm64 + x86_64 so either screen-saver host can load it)
rm -rf "$SAVER" build/saver-obj
mkdir -p "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources" build/saver-obj
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -module-name LoopdeskSaver -target "$arch-apple-macos14" \
    -emit-executable -Xlinker -bundle -framework ScreenSaver -framework AVFoundation \
    Saver/LoopdeskSaverView.swift -o "build/saver-obj/LoopdeskSaver-$arch"
done
lipo -create build/saver-obj/LoopdeskSaver-arm64 build/saver-obj/LoopdeskSaver-x86_64 \
  -output "$SAVER/Contents/MacOS/LoopdeskSaver"
# Thumbnails for the screen saver list (icon centred on black, 16:10 like Apple's).
sips -s format png -z 116 116 Resources/AppIcon.icns --out build/saver-obj/t1.png >/dev/null
sips -p 116 180 --padColor 000000 build/saver-obj/t1.png --out "$SAVER/Contents/Resources/thumbnail.png" >/dev/null
sips -s format png -z 232 232 Resources/AppIcon.icns --out build/saver-obj/t2.png >/dev/null
sips -p 232 360 --padColor 000000 build/saver-obj/t2.png --out "$SAVER/Contents/Resources/thumbnail@2x.png" >/dev/null
cat > "$SAVER/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Loopdesk</string>
  <key>CFBundleDisplayName</key><string>Loopdesk</string>
  <key>CFBundleIdentifier</key><string>local.loopdesk.saver</string>
  <key>CFBundleExecutable</key><string>LoopdeskSaver</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>NSPrincipalClass</key><string>LoopdeskSaverView</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict>
</plist>
EOF
codesign --force --sign - "$SAVER"

# 3. App bundle
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Loopdesk"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R "$SAVER" "$APP/Contents/Resources/Loopdesk.saver"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Loopdesk</string>
  <key>CFBundleDisplayName</key><string>Loopdesk</string>
  <key>CFBundleIdentifier</key><string>local.loopdesk</string>
  <key>CFBundleExecutable</key><string>Loopdesk</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>Loopdesk, made in-house</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# Ad-hoc signatures so macOS will run them locally (not for distribution).
codesign --force --sign - "$APP"
echo "Built $APP (with Loopdesk.saver $VERSION)"

if [ "$1" = "--install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Loopdesk.app"
  cp -R "$APP" "$HOME/Applications/Loopdesk.app"
  mkdir -p "$HOME/Library/Screen Savers"
  rm -rf "$HOME/Library/Screen Savers/Loopdesk.saver"
  cp -R "$SAVER" "$HOME/Library/Screen Savers/Loopdesk.saver"
  echo "Installed to $HOME/Applications/Loopdesk.app and $HOME/Library/Screen Savers/Loopdesk.saver"
fi

if [ "$1" = "--release" ]; then
  # Zip for a GitHub release (ditto keeps the bundle's signature and metadata intact).
  ZIP="build/Loopdesk-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
  echo "Release archive: $ZIP"

  # Disk image with only Loopdesk.app in it (compressed, read-only).
  DMG="build/Loopdesk-$VERSION.dmg"
  STAGE="build/dmg-stage"
  rm -rf "$STAGE" "$DMG"
  mkdir -p "$STAGE"
  ditto "$APP" "$STAGE/Loopdesk.app"
  hdiutil create -volname "Loopdesk" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
  rm -rf "$STAGE"
  shasum -a 256 "$DMG" | tee "$DMG.sha256"
  echo "Release disk image: $DMG"
fi
