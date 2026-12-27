#!/bin/bash
# Builds Couchpotato as Release, signs it with the App Store Connect API key and uploads it to TestFlight.
# Secrets: APPLE_TEAM_ID, ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (content of the .p8 file),
#          SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY (same as for the TV app). Adapted from Meeterz.
cd "$(dirname "$0")/.."
REPORT="${REPORT:-report.txt}"
: > "$REPORT"
log() { echo "$@" | tee -a "$REPORT"; }

for v in APPLE_TEAM_ID ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8; do
  [ -n "${!v}" ] || { log "!! Secret $v fehlt"; exit 20; }
done
[ -n "$SUPABASE_URL" ] && [ -n "$SUPABASE_PUBLISHABLE_KEY" ] || log "!! Supabase-Secrets fehlen – der Haushalts-Abgleich ist in diesem Build aus"

# Apple refuses builds made with a beta Xcode: those have a lower-case letter at the end of the build number
XCODE=""
for dir in $(ls -d /Applications/Xcode_2[7-9]* 2>/dev/null | grep -viE "beta|candidate|_RC" | sort -Vr); do
  build=$(DEVELOPER_DIR="$dir" xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')
  if [ -n "$build" ] && ! echo "$build" | grep -q '[a-z]$'; then XCODE="$dir"; break; fi
done
[ -n "$XCODE" ] || { log "!! Keine Release-Xcode gefunden"; exit 10; }
sudo xcode-select -s "$XCODE"
xcodebuild -version 2>&1 | tee -a "$REPORT"
brew list xcodegen >/dev/null 2>&1 || brew install xcodegen 2>&1 | tail -2 | tee -a "$REPORT"

# build number = running number of the workflow (TestFlight wants a new one for every upload)
sed -i '' "s#CURRENT_PROJECT_VERSION: \"1\"#CURRENT_PROJECT_VERSION: \"${GITHUB_RUN_NUMBER:-1}\"#" project.yml

KEYDIR="$HOME/.appstoreconnect/private_keys"
mkdir -p "$KEYDIR"
printf "%s\n" "$ASC_KEY_P8" > "$KEYDIR/AuthKey_${ASC_KEY_ID}.p8"
export ASC_KEY_PATH="$KEYDIR/AuthKey_${ASC_KEY_ID}.p8"

mkdir -p build
WORK="$PWD/build/signing"
PROFILE_NAME="Couchpotato CI ${GITHUB_RUN_NUMBER:-0}-$(date +%s)"
KC="$PWD/build/ci.keychain-db"
UPLOADED=0
# a run that fails before the upload gives its certificate back at once – the team has only room for two
on_exit() {
  security delete-keychain "$KC" >/dev/null 2>&1
  if [ "$UPLOADED" != 1 ] && [ -f "$WORK/ids.json" ]; then
    log "== Zertifikat dieses Laufs wieder freigeben =="
    python3 ci/asc.py cleanup "$WORK" 2>&1 | tee -a "$REPORT"
  fi
}
trap on_exit EXIT

log "== Zertifikat und Profil =="
python3 ci/asc.py purge 2>&1 | tee -a "$REPORT"
python3 ci/asc.py create "$WORK" de.koeven.couchpotato "$PROFILE_NAME" 2>&1 | tee -a "$REPORT"
if [ ! -f "$WORK/ids.json" ]; then
  log "!! Zertifikat/Profil konnten nicht erzeugt werden (App-ID de.koeven.couchpotato angelegt?)"
  log "== Vorhandene Distributionszertifikate =="
  python3 ci/asc.py certs 2>&1 | tee -a "$REPORT"
  exit 33
fi
PROFILE_UUID=$(python3 -c "import json;print(json.load(open('$WORK/ids.json'))['uuid'])")
# AP-4.7 – profile for the widget extension (same certificate; creates the bundle id the first time)
WIDGET_ID=de.koeven.couchpotato.widgets
WIDGET_PROFILE="$PROFILE_NAME Widgets"
python3 ci/asc.py extra "$WORK" "$WIDGET_ID" "$WIDGET_PROFILE" "Couchpotato Widgets" 2>&1 | tee -a "$REPORT"
[ -f "$WORK/$WIDGET_ID.json" ] || { log "!! Profil für die Widgets konnte nicht erzeugt werden"; exit 34; }
WIDGET_UUID=$(python3 -c "import json;print(json.load(open('$WORK/$WIDGET_ID.json'))['uuid'])")
# Apple TV – same bundle id (one app in the store), its own tvOS profile with the same certificate
TV_PROFILE="$PROFILE_NAME TV"
python3 ci/asc.py extra "$WORK" de.koeven.couchpotato "$TV_PROFILE" "Couchpotato" TVOS_APP_STORE tv 2>&1 | tee -a "$REPORT"
[ -f "$WORK/tv.json" ] || { log "!! Profil für Apple TV konnte nicht erzeugt werden"; exit 36; }
TV_UUID=$(python3 -c "import json;print(json.load(open('$WORK/tv.json'))['uuid'])")

openssl x509 -inform DER -in "$WORK/cert.der" -out "$WORK/cert.pem"
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/sign.p12" -passout pass:ci -legacy >/dev/null 2>&1 \
  || openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/sign.p12" -passout pass:ci
security create-keychain -p ci "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p ci "$KC"
for url in https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer https://www.apple.com/certificateauthority/AppleWWDRCAG6.cer; do
  curl -sfL "$url" -o "$WORK/ca.cer" && security import "$WORK/ca.cer" -k "$KC" -T /usr/bin/codesign >/dev/null 2>&1
done
security import "$WORK/sign.p12" -k "$KC" -P ci -T /usr/bin/codesign -T /usr/bin/security 2>&1 | tee -a "$REPORT"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k ci "$KC" >/dev/null 2>&1
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
for d in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
  mkdir -p "$d" && cp "$WORK/profile.mobileprovision" "$d/$PROFILE_UUID.mobileprovision"
  cp "$WORK/$WIDGET_ID.mobileprovision" "$d/$WIDGET_UUID.mobileprovision"
  cp "$WORK/tv.mobileprovision" "$d/$TV_UUID.mobileprovision"
done

python3 - "$PROFILE_NAME" "$WIDGET_PROFILE" "$TV_PROFILE" <<'PY'
import sys
s = open("project.yml").read()
# first target = the app, second = the widget extension, third = the Apple TV app
for name in sys.argv[1:4]:
    s = s.replace("CODE_SIGN_STYLE: Automatic",
                  f'CODE_SIGN_STYLE: Manual\n        CODE_SIGN_IDENTITY: "Apple Distribution"\n        PROVISIONING_PROFILE_SPECIFIER: "{name}"', 1)
open("project.yml", "w").write(s)
PY
xcodegen generate 2>&1 | tee -a "$REPORT"

log "== Archivieren =="
xcodebuild archive \
  -project Couchpotato.xcodeproj -scheme Couchpotato -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/Couchpotato.xcarchive \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  CP_SUPABASE_URL="${SUPABASE_URL}" CP_SUPABASE_KEY="${SUPABASE_PUBLISHABLE_KEY}" > archive.log 2>&1
RES=$?
grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" archive.log | sort -u | head -30 | tee -a "$REPORT"
[ $RES -eq 0 ] || { tail -40 archive.log | tee -a "$REPORT"; log "!! Archivieren fehlgeschlagen ($RES)"; exit 30; }

cat > ExportOptions.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>${APPLE_TEAM_ID}</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict><key>de.koeven.couchpotato</key><string>${PROFILE_NAME}</string><key>${WIDGET_ID}</key><string>${WIDGET_PROFILE}</string></dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PL

log "== Exportieren =="
xcodebuild -exportArchive -archivePath build/Couchpotato.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath build/export > export.log 2>&1
RES=$?
grep -iE "error|EXPORT" export.log | sort -u | head -20 | tee -a "$REPORT"
[ $RES -eq 0 ] || { log "!! Export fehlgeschlagen ($RES)"; exit 31; }
IPA=$(ls build/export/*.ipa | head -1)

log "== Hochladen zu TestFlight =="
xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" > upload.log 2>&1
RES=$?
tail -20 upload.log | tee -a "$REPORT"
[ $RES -eq 0 ] || { log "!! Upload fehlgeschlagen ($RES)"; exit 32; }
UPLOADED=1
# for the follow-up job that releases the certificate once Apple has processed the build (ids only, no secrets)
if [ -n "$GITHUB_OUTPUT" ]; then
  echo "ids=$(python3 -c "import json;print(json.dumps(json.load(open('$WORK/ids.json')),separators=(',',':')))")" >> "$GITHUB_OUTPUT"
  echo "build=${GITHUB_RUN_NUMBER:-1}" >> "$GITHUB_OUTPUT"
fi
log "Hochgeladen: Version $(grep MARKETING_VERSION project.yml | head -1 | sed 's/.*: *//; s/\"//g') Build ${GITHUB_RUN_NUMBER:-1}"

# ---------- Apple TV ----------
log ""
log "== Apple TV =="
python3 ci/asc.py tvplatform de.koeven.couchpotato "$(grep MARKETING_VERSION project.yml | head -1 | sed 's/.*: *//; s/\"//g')" 2>&1 | tee -a "$REPORT"
xcodebuild archive \
  -project Couchpotato.xcodeproj -scheme CouchpotatoTV -configuration Release \
  -destination 'generic/platform=tvOS' -archivePath build/CouchpotatoTV.xcarchive \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  CP_SUPABASE_URL="${SUPABASE_URL}" CP_SUPABASE_KEY="${SUPABASE_PUBLISHABLE_KEY}" > archive-tv.log 2>&1
RES=$?
grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" archive-tv.log | sort -u | head -30 | tee -a "$REPORT"
[ $RES -eq 0 ] || { tail -40 archive-tv.log | tee -a "$REPORT"; log "!! Apple TV: Archivieren fehlgeschlagen ($RES)"; exit 37; }
sed -e "s#<key>${WIDGET_ID}</key><string>${WIDGET_PROFILE}</string>##" -e "s#<string>${PROFILE_NAME}</string></dict>#<string>${TV_PROFILE}</string></dict>#" ExportOptions.plist > ExportOptionsTV.plist
xcodebuild -exportArchive -archivePath build/CouchpotatoTV.xcarchive -exportOptionsPlist ExportOptionsTV.plist -exportPath build/export-tv > export-tv.log 2>&1
RES=$?
grep -iE "error|EXPORT" export-tv.log | sort -u | head -20 | tee -a "$REPORT"
[ $RES -eq 0 ] || { log "!! Apple TV: Export fehlgeschlagen ($RES)"; exit 38; }
TVIPA=$(ls build/export-tv/*.ipa | head -1)
xcrun altool --upload-app -f "$TVIPA" -t appletvos --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" > upload-tv.log 2>&1
RES=$?
tail -20 upload-tv.log | tee -a "$REPORT"
[ $RES -eq 0 ] || { log "!! Apple TV: Upload fehlgeschlagen ($RES)"; exit 39; }
log "Apple TV hochgeladen: Build ${GITHUB_RUN_NUMBER:-1}"
[ -n "$GITHUB_OUTPUT" ] && echo "count=2" >> "$GITHUB_OUTPUT"
