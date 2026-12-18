#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$PWD"
BUILD="$ROOT/build"
APP="$BUILD/Galley.app"
SAVER="$BUILD/Galley.saver"

echo "→ swift build"
swift build -c release

rm -rf "$APP" "$SAVER"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mkdir -p "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources"

cp "$ROOT/.build/release/Galley" "$APP/Contents/MacOS/Galley"
cp "$ROOT/.build/release/GalleyAgent" "$APP/Contents/MacOS/GalleyAgent"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>Galley</string>
    <key>CFBundleIdentifier</key><string>com.purab.galley</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Galley</string>
    <key>CFBundleDisplayName</key><string>Galley</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

echo "→ screen saver bundle"
find "$ROOT/Sources/AsciiCore" -name '*.swift' -print0 | xargs -0 xcrun swiftc -O -swift-version 5 \
    -emit-library -Xlinker -bundle \
    -target arm64-apple-macos13.0 \
    -module-name GalleySaver \
    -o "$SAVER/Contents/MacOS/GalleySaver" \
    "$ROOT/Sources/GalleySaver/SaverView.swift"

cat > "$SAVER/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>Galley</string>
    <key>CFBundleExecutable</key><string>GalleySaver</string>
    <key>CFBundleIdentifier</key><string>com.purab.galley.saver</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Galley</string>
    <key>CFBundlePackageType</key><string>BNDL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSPrincipalClass</key><string>GalleySaverView</string>
</dict>
</plist>
PLIST

echo "→ bundle assets"
# The engine looks for assets/export/{animals,places}/<key>.glb (and <key>_mask.png) under each bundle's
# Contents/Resources first, so an installed copy never needs the repository (see Sources/AsciiCore/Wild/Import/AssetPaths.swift).
EXPORT="$ROOT/assets/export"
if [[ -z "$(find "$EXPORT/animals" -maxdepth 1 -name '*.glb' 2>/dev/null)" ||
      -z "$(find "$EXPORT/places" -maxdepth 1 -name '*.glb' 2>/dev/null)" ]]; then
    echo "error: no GLBs under $EXPORT/animals and $EXPORT/places" >&2
    exit 1
fi
for B in "$APP" "$SAVER"; do
    for SUB in animals places; do
        DEST="$B/Contents/Resources/assets/export/$SUB"
        mkdir -p "$DEST"
        find "$EXPORT/$SUB" -maxdepth 1 -type f \( -name '*.glb' -o -name '*_mask.png' \) -exec cp {} "$DEST/" \;
    done
done

echo "→ sign"
# Sign the saver before embedding it. The copy under Resources is also
# installed on its own by the app and must have its own resource seal.
codesign --force --sign - "$SAVER"
codesign --force --sign - "$APP/Contents/MacOS/GalleyAgent"
cp -R "$SAVER" "$APP/Contents/Resources/Galley.saver"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP/Contents/Resources/Galley.saver"
codesign --verify --strict --deep "$APP"

echo "→ built"
echo "   $APP"
echo "   $SAVER"
