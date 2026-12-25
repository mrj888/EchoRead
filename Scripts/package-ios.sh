#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/Artifacts/Delivery-iOS"
rm -rf "$output"
mkdir -p "$output/Payload"
if ! xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$output/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  build > "$output/build.log" 2>&1; then
  tail -n 80 "$output/build.log" >&2
  exit 1
fi
app="$output/DerivedData/Build/Products/Release-iphoneos/EchoRead.app"
test -d "$app"
ditto "$app" "$output/Payload/EchoRead.app"
(cd "$output" && zip -qry EchoRead-iOS-arm64.ipa Payload)
(cd "$output" && shasum -a 256 EchoRead-iOS-arm64.ipa > SHA256SUMS-iOS.txt)
git rev-parse HEAD > "$output/COMMIT-iOS.txt"
echo "Packaged $output/EchoRead-iOS-arm64.ipa"
