#!/bin/zsh
# Build (and optionally test) for the simulator. Usage: scripts/build.sh [test] [SIM_UDID]
# Uses ./build/dd as derived data, so separate worktrees never share build products.
set -e
cd "$(dirname "$0")/.."
# Prefer Xcode 27.2 when installed unless the caller sets DEVELOPER_DIR.
[[ -z $DEVELOPER_DIR && -d /Applications/Xcode-27.2.app ]] && export DEVELOPER_DIR=/Applications/Xcode-27.2.app/Contents/Developer
ACTION=${1:-build}; SIM=${2:-${HQ_SIM:-}}
if [[ -z $SIM ]]; then
  SIM=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
phones = [device for runtime in sorted(devices, reverse=True) if ".iOS-" in runtime
          for device in devices[runtime] if ".iPhone-" in device.get("deviceTypeIdentifier", "")]
if not phones:
    sys.exit("No available iPhone simulator. Pass a simulator UDID or set HQ_SIM.")
print(phones[0]["udid"])')
fi
# HQ_IDENTITY=original builds the legacy distribution identity (project-original.yml); default: native.
[[ ${HQ_IDENTITY:-native} == original ]] && export HQ_ORIGINAL=YES || unset HQ_ORIGINAL
xcodegen generate -q
mkdir -p HermesHQNative.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved HermesHQNative.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
mkdir -p build
# HQ_NICE=0 runs at full priority.
NICE=(nice -n ${HQ_NICE:-10}); [[ ${HQ_NICE:-10} == 0 ]] && NICE=()
$NICE xcodebuild -project HermesHQNative.xcodeproj -scheme HermesHQNative -destination "platform=iOS Simulator,id=$SIM" \
  -derivedDataPath build/dd $ACTION -quiet > build/last-$ACTION.log 2>&1 && STATUS=0 || STATUS=$?
grep -v -E '^(note:|\s*$)|appintentsmetadataprocessor' build/last-$ACTION.log | tail -80
echo "xcodebuild $ACTION exit $STATUS"; exit $STATUS
