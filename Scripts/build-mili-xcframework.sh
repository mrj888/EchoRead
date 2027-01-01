#!/bin/bash
set -euo pipefail

# Build Rust echo_mili_tts static library and package as Frameworks/EchoMiliTTS.xcframework.
# Usage:
#   Scripts/build-mili-xcframework.sh macos         # Universal macOS (arm64 + x86_64)
#   Scripts/build-mili-xcframework.sh macos-native  # Host macOS arch only (fast local dev)
#   Scripts/build-mili-xcframework.sh ios           # iOS arm64 (device)
#   Scripts/build-mili-xcframework.sh all           # Universal macOS + iOS arm64

MODE="${1:-macos}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CRATE_DIR="$ROOT_DIR/Rust/echo_mili_tts"
OUT_DIR="$ROOT_DIR/Frameworks"
XCFRAMEWORK="$OUT_DIR/EchoMiliTTS.xcframework"
HEADERS_DIR="$CRATE_DIR/include"
STAGE_DIR="$CRATE_DIR/target/xcframework-stage"

export PATH="$HOME/.cargo/bin:$PATH"

if ! command -v cargo >/dev/null 2>&1; then
  echo "error: cargo not found in PATH ($PATH)" >&2
  exit 1
fi

ensure_target() {
  local target="$1"
  if ! rustup target list --installed | grep -qx "$target"; then
    echo "Installing rustup target: $target"
    rustup target add "$target"
  fi
}

mkdir -p "$OUT_DIR" "$STAGE_DIR"
rm -rf "$XCFRAMEWORK" "$STAGE_DIR"/*

XC_ARGS=()

build_macos_universal() {
  ensure_target aarch64-apple-darwin
  ensure_target x86_64-apple-darwin
  echo "Building echo_mili_tts for macOS (arm64 + x86_64)..."
  (
    cd "$CRATE_DIR"
    MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --lib --target aarch64-apple-darwin
    MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --lib --target x86_64-apple-darwin
  )
  mkdir -p "$STAGE_DIR/macos"
  lipo -create \
    "$CRATE_DIR/target/aarch64-apple-darwin/release/libecho_mili_tts.a" \
    "$CRATE_DIR/target/x86_64-apple-darwin/release/libecho_mili_tts.a" \
    -output "$STAGE_DIR/macos/libecho_mili_tts.a"
  XC_ARGS+=(-library "$STAGE_DIR/macos/libecho_mili_tts.a" -headers "$HEADERS_DIR")
}

build_macos_native() {
  local arch
  arch="$(uname -m)"
  local target
  if [ "$arch" = "arm64" ]; then
    target="aarch64-apple-darwin"
  else
    target="x86_64-apple-darwin"
  fi
  ensure_target "$target"
  echo "Building echo_mili_tts for macOS ($target)..."
  (
    cd "$CRATE_DIR"
    MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --lib --target "$target"
  )
  mkdir -p "$STAGE_DIR/macos"
  cp "$CRATE_DIR/target/$target/release/libecho_mili_tts.a" "$STAGE_DIR/macos/libecho_mili_tts.a"
  XC_ARGS+=(-library "$STAGE_DIR/macos/libecho_mili_tts.a" -headers "$HEADERS_DIR")
}

build_ios() {
  ensure_target aarch64-apple-ios
  echo "Building echo_mili_tts for iOS (aarch64-apple-ios)..."
  (
    cd "$CRATE_DIR"
    IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --lib --target aarch64-apple-ios
  )
  mkdir -p "$STAGE_DIR/ios"
  cp "$CRATE_DIR/target/aarch64-apple-ios/release/libecho_mili_tts.a" "$STAGE_DIR/ios/libecho_mili_tts.a"
  XC_ARGS+=(-library "$STAGE_DIR/ios/libecho_mili_tts.a" -headers "$HEADERS_DIR")
}

case "$MODE" in
  macos)
    build_macos_universal
    ;;
  macos-native)
    build_macos_native
    ;;
  ios)
    build_ios
    ;;
  all)
    build_macos_universal
    build_ios
    ;;
  *)
    echo "Usage: $0 [macos|macos-native|ios|all]" >&2
    exit 2
    ;;
esac

if xcodebuild -version >/dev/null 2>&1; then
  xcodebuild -create-xcframework "${XC_ARGS[@]}" -output "$XCFRAMEWORK"
else
  echo "xcodebuild not available; assembling XCFramework layout directly for SwiftPM..."
  mkdir -p "$XCFRAMEWORK"
  SLICES_XML=""
  if [ -f "$STAGE_DIR/macos/libecho_mili_tts.a" ]; then
    ARCHS_LIST="$(lipo -archs "$STAGE_DIR/macos/libecho_mili_tts.a")"
    SLICE_ID="macos-$(echo "$ARCHS_LIST" | tr ' ' '_')"
    mkdir -p "$XCFRAMEWORK/$SLICE_ID/Headers"
    cp "$STAGE_DIR/macos/libecho_mili_tts.a" "$XCFRAMEWORK/$SLICE_ID/"
    cp -R "$HEADERS_DIR/"* "$XCFRAMEWORK/$SLICE_ID/Headers/"
    ARCH_XML=""
    for a in $ARCHS_LIST; do
      ARCH_XML="${ARCH_XML}        <string>${a}</string>
"
    done
    SLICES_XML="${SLICES_XML}    <dict>
      <key>BinaryPath</key>
      <string>libecho_mili_tts.a</string>
      <key>HeadersPath</key>
      <string>Headers</string>
      <key>LibraryIdentifier</key>
      <string>${SLICE_ID}</string>
      <key>LibraryPath</key>
      <string>libecho_mili_tts.a</string>
      <key>SupportedArchitectures</key>
      <array>
${ARCH_XML}      </array>
      <key>SupportedPlatform</key>
      <string>macos</string>
    </dict>
"
  fi
  if [ -f "$STAGE_DIR/ios/libecho_mili_tts.a" ]; then
    SLICE_ID="ios-arm64"
    mkdir -p "$XCFRAMEWORK/$SLICE_ID/Headers"
    cp "$STAGE_DIR/ios/libecho_mili_tts.a" "$XCFRAMEWORK/$SLICE_ID/"
    cp -R "$HEADERS_DIR/"* "$XCFRAMEWORK/$SLICE_ID/Headers/"
    SLICES_XML="${SLICES_XML}    <dict>
      <key>BinaryPath</key>
      <string>libecho_mili_tts.a</string>
      <key>HeadersPath</key>
      <string>Headers</string>
      <key>LibraryIdentifier</key>
      <string>${SLICE_ID}</string>
      <key>LibraryPath</key>
      <string>libecho_mili_tts.a</string>
      <key>SupportedArchitectures</key>
      <array>
        <string>arm64</string>
      </array>
      <key>SupportedPlatform</key>
      <string>ios</string>
    </dict>
"
  fi
  cat > "$XCFRAMEWORK/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>AvailableLibraries</key>
  <array>
${SLICES_XML}  </array>
  <key>CFBundlePackageType</key>
  <string>XFWK</string>
  <key>XCFrameworkFormatVersion</key>
  <string>1.0</string>
</dict>
</plist>
EOF
fi
echo "Created $XCFRAMEWORK"
du -sh "$XCFRAMEWORK"
