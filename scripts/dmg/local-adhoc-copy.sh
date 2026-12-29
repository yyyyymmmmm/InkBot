#!/bin/bash
# Make a NEW local-only copy of an already signed ad-hoc InkBot bundle.
# Developer ID builds must instead sign WebRTC and the host with the same team.
set -euo pipefail
[[ $# == 2 ]] || { echo 'Usage: local-adhoc-copy.sh SOURCE.app NEW.app' >&2; exit 2; }
src=$1
dst=$2
rtc=Contents/Frameworks/WebRTC.framework
[[ $dst == *.app && ! -e $dst && ! -L $dst ]]
codesign --verify --deep --strict "$src"
for bundle in "$src" "$src/$rtc"; do
    codesign -dv "$bundle" 2>&1 | grep -x 'Signature=adhoc' >/dev/null
done
ent=$(mktemp)
trap 'rm -f "$ent"' EXIT
codesign -d --entitlements - --xml "$src" > "$ent"
[[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$ent") == true ]]
# Ad-hoc signatures have no team for dyld to match. Keep Hardened Runtime
# and the sandbox, with a library validation exception on the host only.
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.cs.disable-library-validation bool true' "$ent"
mkdir "$dst"
ditto "$src" "$dst"
codesign --force --sign - --options runtime --timestamp=none --entitlements "$ent" "$dst"
codesign --verify --deep --strict "$dst"
