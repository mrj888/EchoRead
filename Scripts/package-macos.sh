#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/Artifacts/Delivery"
mkdir -p "$output"
xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$output/DerivedData" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > "$output/build.log" 2>&1
app="$output/DerivedData/Build/Products/Release/EchoRead.app"
test -d "$app"
codesign --verify --deep --strict "$app"
staging="$output/EchoRead-M0-Mac"
mkdir -p "$staging/Samples"
ditto "$app" "$staging/EchoRead.app"
cp Tests/Fixtures/sample.epub Tests/Fixtures/sample.pdf "$staging/Samples/"
cp Docs/MAC-PREVIEW.md "$staging/使用说明.md"
git rev-parse HEAD > "$staging/COMMIT.txt"
ditto -c -k --sequesterRsrc --keepParent "$staging" "$output/EchoRead-M0-Mac-arm64.zip"
(cd "$output" && shasum -a 256 EchoRead-M0-Mac-arm64.zip > SHA256SUMS.txt)
echo "Packaged $output/EchoRead-M0-Mac-arm64.zip"
