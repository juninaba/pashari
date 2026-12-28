#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

out=build/release
rm -rf "$out"
mkdir -p "$out"

xcodegen generate

xcodebuild archive \
    -scheme Pashari \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath build/DerivedData-release \
    -archivePath "$out/Pashari.xcarchive" \
    CODE_SIGN_IDENTITY=- \
    DEVELOPMENT_TEAM=

app="$out/Pashari.xcarchive/Products/Applications/Pashari.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")

# --norsrc prevents ._ files from breaking the app's signature after extraction.
ditto -c -k --norsrc --keepParent "$app" "$out/Pashari-$version.zip"

dmg_root="$out/dmg"
mkdir "$dmg_root"
ditto --norsrc "$app" "$dmg_root/Pashari.app"
ln -s /Applications "$dmg_root/Applications"
hdiutil create -volname Pashari -srcfolder "$dmg_root" -format UDZO "$out/Pashari-$version.dmg"
rm -rf "$dmg_root"

echo "Packed $out/Pashari-$version.dmg and $out/Pashari-$version.zip"
