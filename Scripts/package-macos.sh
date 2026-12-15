#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/Artifacts/Delivery"
rm -rf "$output"
mkdir -p "$output"
xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -configuration Release \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  -derivedDataPath "$output/DerivedData" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > "$output/build.log" 2>&1
app="$output/DerivedData/Build/Products/Release/EchoRead.app"
test -d "$app"
lipo -info "$app/Contents/MacOS/EchoRead" | grep -q "arm64"
lipo -info "$app/Contents/MacOS/EchoRead" | grep -q "x86_64"
codesign --verify --deep --strict "$app"

staging="$output/dmg-root"
rm -rf "$staging"
mkdir -p "$staging"
ditto "$app" "$staging/EchoRead.app"
ln -s /Applications "$staging/Applications"

dmg="$output/EchoRead-Mac-Universal.dmg"
rm -f "$dmg"
hdiutil create -volname "阅声" -srcfolder "$staging" -ov -format UDZO "$dmg"
(cd "$output" && shasum -a 256 EchoRead-Mac-Universal.dmg > SHA256SUMS.txt)
echo "Packaged $dmg"
