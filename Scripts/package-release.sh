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

# dmgbuild needs Python 3.11 or later.
python3 -m venv --clear build/dmgbuild
build/dmgbuild/bin/pip install --quiet --require-hashes --requirement Scripts/dmg/requirements.txt
build/dmgbuild/bin/dmgbuild --settings Scripts/dmg/settings.py -D app="$app" Pashari "$out/Pashari-$version.dmg"

echo "Packed $out/Pashari-$version.dmg and $out/Pashari-$version.zip"
