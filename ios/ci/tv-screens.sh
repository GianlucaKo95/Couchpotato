#!/bin/bash
# Apple TV screenshots: builds the debug app for the tvOS simulator, starts it with sample data
# (-cpScreen …) and takes one picture per page. Pictures land in ios/screens/ (published on "tvos-screens").
cd "$(dirname "$0")/.."
REPORT=report.txt
: > "$REPORT"
log() { echo "$@" | tee -a "$REPORT"; }
XCODE=$(ls -d /Applications/Xcode_2[7-9]* 2>/dev/null | grep -viE "beta|candidate|_RC" | sort -V | tail -1)
[ -n "$XCODE" ] && sudo xcode-select -s "$XCODE"
xcodebuild -version | tee -a "$REPORT"
brew list xcodegen >/dev/null 2>&1 || brew install xcodegen >/dev/null 2>&1
xcodegen generate >/dev/null

RUNTIME=$(xcrun simctl list runtimes -j | python3 -c "
import json,sys
r=[x for x in json.load(sys.stdin)['runtimes'] if x['platform']=='tvOS' and x['isAvailable']]
print(sorted(r,key=lambda x:x['version'])[-1]['identifier'] if r else '')")
if [ -z "$RUNTIME" ]; then
  log "Kein tvOS-Simulator installiert – lade ihn (einmalig) …"
  xcodebuild -downloadPlatform tvOS 2>&1 | tail -3 | tee -a "$REPORT"
  RUNTIME=$(xcrun simctl list runtimes -j | python3 -c "
import json,sys
r=[x for x in json.load(sys.stdin)['runtimes'] if x['platform']=='tvOS' and x['isAvailable']]
print(sorted(r,key=lambda x:x['version'])[-1]['identifier'] if r else '')")
fi
[ -n "$RUNTIME" ] || { log "!! kein tvOS-Simulator verfügbar"; exit 20; }
DEVTYPE=$(xcrun simctl list devicetypes -j | python3 -c "
import json,sys
d=[x for x in json.load(sys.stdin)['devicetypes'] if 'Apple TV 4K' in x['name']]
print(d[-1]['identifier'] if d else '')")
log "Runtime: $RUNTIME · Gerät: $DEVTYPE"
UDID=$(xcrun simctl create "CP Apple TV" "$DEVTYPE" "$RUNTIME")
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1

xcodebuild build -project Couchpotato.xcodeproj -scheme CouchpotatoTV -configuration Debug \
  -destination "id=$UDID" -derivedDataPath build/dd-tvsim CODE_SIGNING_ALLOWED=NO > build-tvsim.log 2>&1 \
  || { grep -E "error:" build-tvsim.log | head -30 | tee -a "$REPORT"; tail -20 build-tvsim.log | tee -a "$REPORT"; exit 21; }
APP=$(ls -d build/dd-tvsim/Build/Products/Debug-appletvsimulator/*.app | head -1)
xcrun simctl install "$UDID" "$APP"
BID=de.koeven.couchpotato

mkdir -p screens
for s in home live guide movies series detail settings profiles; do
  xcrun simctl terminate "$UDID" "$BID" >/dev/null 2>&1
  xcrun simctl launch "$UDID" "$BID" -cpScreen "$s" >/dev/null
  sleep 14          # loads pictures from the web
  xcrun simctl io "$UDID" screenshot "screens/$s.png" >/dev/null 2>&1 && log "Bild: $s" || log "!! kein Bild: $s"
done
xcrun simctl shutdown "$UDID"; xcrun simctl delete "$UDID"
