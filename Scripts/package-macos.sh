#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/Artifacts/Delivery"
rm -rf "$output"
mkdir -p "$output"
if ! xcodebuild -project EchoRead.xcodeproj -scheme EchoReadMac -configuration Release \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  -derivedDataPath "$output/DerivedData" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > "$output/build.log" 2>&1; then
  tail -n 80 "$output/build.log" >&2
  exit 1
fi
app="$output/DerivedData/Build/Products/Release/EchoRead.app"
test -d "$app"
lipo -info "$app/Contents/MacOS/EchoRead" | grep -q "arm64"
lipo -info "$app/Contents/MacOS/EchoRead" | grep -q "x86_64"
codesign --verify --strict "$app" || {
  codesign --force --sign - "$app"
  codesign --verify --strict "$app"
}

staging="$output/dmg-root"
rm -rf "$staging"
mkdir -p "$staging"
ditto "$app" "$staging/EchoRead.app"
ln -s /Applications "$staging/Applications"

dmg="$output/EchoRead-Mac-Universal.dmg"
rw_dmg="$output/EchoRead-Mac-Universal-rw.dmg"
rm -f "$dmg" "$rw_dmg"

if [ -f "$app/Contents/Resources/AppIcon.icns" ]; then
  cp "$app/Contents/Resources/AppIcon.icns" "$staging/.VolumeIcon.icns"
  hdiutil create -volname "阅声" -srcfolder "$staging" -ov -format UDRW "$rw_dmg"
  mnt="$output/dmg-mnt"
  mkdir -p "$mnt"
  hdiutil attach -readwrite -noverify -noautoopen -mountpoint "$mnt" "$rw_dmg"
  SetFile -c icnC "$mnt/.VolumeIcon.icns" 2>/dev/null || true
  SetFile -a C "$mnt" 2>/dev/null || true
  sync
  hdiutil detach "$mnt" -quiet || hdiutil detach "$mnt" -force -quiet
  rmdir "$mnt" 2>/dev/null || true
  hdiutil convert "$rw_dmg" -format UDZO -o "$dmg"
  rm -f "$rw_dmg"
else
  hdiutil create -volname "阅声" -srcfolder "$staging" -ov -format UDZO "$dmg"
fi
(cd "$output" && shasum -a 256 EchoRead-Mac-Universal.dmg > SHA256SUMS.txt)

# --- Sparkle appcast: in-app auto-update feed (signed enclosure) ---
# SPARKLE_BIN 指向含 generate_appcast / sign_update 的目录；
# SPARKLE_PRIVATE_ED_KEY 为 EdDSA 私钥（base64），由 CI Secret 注入。
sparkle_bin="${SPARKLE_BIN:-}"
if [ -z "$sparkle_bin" ]; then
  gc_path="$(command -v generate_appcast || true)"
  [ -n "$gc_path" ] && sparkle_bin="$(dirname "$gc_path")"
fi
gc="$sparkle_bin/generate_appcast"
su="$sparkle_bin/sign_update"

if [ -n "${SPARKLE_PRIVATE_ED_KEY:-}" ] && [ -x "$gc" ] && [ -x "$su" ]; then
  keyfile="$output/.sparkle-ed-key"
  printf '%s' "$SPARKLE_PRIVATE_ED_KEY" > "$keyfile"

  "$gc" \
    --ed-key-file "$keyfile" \
    --maximum-deltas 0 \
    --download-url-prefix "https://github.com/mrj888/EchoRead/releases/latest/download/" \
    "$output"

  sig_line="$("$su" --ed-key-file "$keyfile" "$dmg" | head -1)"
  ed_sig="$(printf '%s' "$sig_line" | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')"
  rm -f "$keyfile"

  if [ -n "$ed_sig" ]; then
    python3 - "$output/appcast.xml" "$ed_sig" <<'PY'
import sys
import xml.etree.ElementTree as ET

path, ed_sig = sys.argv[1], sys.argv[2]
ns = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", ns)
tree = ET.parse(path)
for enc in tree.getroot().iter("enclosure"):
    enc.set("{%s}edSignature" % ns, ed_sig)
tree.write(path, encoding="UTF-8", xml_declaration=True)
PY
    echo "Signed appcast written to $output/appcast.xml"
  else
    echo "Warning: could not derive EdDSA signature for enclosure" >&2
  fi
else
  echo "Warning: Sparkle tools or private key missing; appcast.xml not generated." >&2
fi

echo "Packaged $dmg"
