#!/bin/bash
# Run from any directory. DEVELOPER_DIR may select Xcode without changing system settings.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---full}"
case "$mode" in --full|--core-only) ;; *) echo 'Usage: verify-m0.sh [--full|--core-only]' >&2; exit 64 ;; esac
output="$PWD/Artifacts/Verification/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$output"
run() {
    local name="$1"; shift
    "$@" 2>&1 | tee "$output/$name.log"
}
run core swift run --package-path Verification Verify "$PWD/Tests/Fixtures"
if [ "$mode" = '--core-only' ]; then
    echo "Core checks passed. Full M0 acceptance is still required. Logs: $output"
    exit 0
fi
if ! xcodebuild -version > "$output/environment.log" 2>&1; then
    cat "$output/environment.log"
    echo 'BLOCKED: install and initialize full Xcode, then rerun. M0 is not accepted.' >&2
    exit 2
fi
run unit-tests swift test
run macos-build xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'platform=macOS' -derivedDataPath "$output/DerivedData" CODE_SIGNING_ALLOWED=NO build
run ios-build xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'generic/platform=iOS Simulator' -derivedDataPath "$output/DerivedData" CODE_SIGNING_ALLOWED=NO build
# Ad-hoc signing supports local macOS/simulator test runners without a development team.
# This is not a distribution signature. Choose an installed simulator dynamically.
run macos-ui xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination 'platform=macOS' -derivedDataPath "$output/DerivedData" -resultBundlePath "$output/macOS-UI.xcresult" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
xcrun simctl list devices available --json > "$output/simulators.json"
simulator_id="${ECHOREAD_SIMULATOR_ID:-$(python3 - "$output/simulators.json" <<'PY'
import json,sys
for runtime,devices in json.load(open(sys.argv[1]))['devices'].items():
    if 'iOS' in runtime:
        for device in devices:
            if device.get('isAvailable') and device['name'].startswith('iPhone'):
                print(device['udid']);sys.exit(0)
sys.exit('No available iPhone simulator. Install an iOS runtime in Xcode.')
PY
)}"
# arch=arm64 avoids the arm64/x86_64 duplicate-destination warning on Apple Silicon runners.
# UI tests use the XCTRunner, so the test bundle must not set TEST_HOST.
# The package executable is named EchoReadApp so it cannot shadow EchoRead.app.
xcrun simctl boot "$simulator_id" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$simulator_id" -b >/dev/null 2>&1 || true
run ios-ui xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination "platform=iOS Simulator,id=$simulator_id,arch=arm64" -derivedDataPath "$output/DerivedData" -resultBundlePath "$output/iOS-UI.xcresult" -retry-tests-on-failure -test-iterations 2 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
ipad_id="$(python3 - "$output/simulators.json" <<'PYTHON'
import json, sys
for runtime, devices in json.load(open(sys.argv[1]))['devices'].items():
    if 'iOS' in runtime:
        for device in devices:
            if device.get('isAvailable') and device['name'].startswith('iPad'):
                print(device['udid']); sys.exit(0)
sys.exit('No available iPad simulator.')
PYTHON
)"
xcrun simctl boot "$ipad_id" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$ipad_id" -b >/dev/null 2>&1 || true
run ipad-ui xcodebuild -project EchoRead.xcodeproj -scheme EchoRead -destination "platform=iOS Simulator,id=$ipad_id,arch=arm64" -derivedDataPath "$output/DerivedData" -resultBundlePath "$output/iPad-UI.xcresult" -retry-tests-on-failure -test-iterations 2 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
echo "Automated checks passed. Complete Docs/M0-MANUAL-CHECKLIST.md before accepting M0. Logs: $output"
