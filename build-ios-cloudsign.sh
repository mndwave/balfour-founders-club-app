#!/bin/zsh
# Balfour Founders Club iOS build, Apple CLOUD-SIGNED (healer:442b9908, 2026-10-01).
# BUILD ONLY: archives, signs via App Store Connect API key, exports an IPA and verifies the signed
# entitlements. It never uploads or submits anything. Run on the Mac build host.
#
# Why this exists: Balfour's Apple Distribution key used to live in an agent-created CI keychain that
# locked on every sleep/reboot (errSecInternalComponent over SSH, password nobody held). Apple's
# cloud-managed signing needs NO local private key, so no keychain is touched at all. It only works
# while no local "Apple Distribution: Balfour Winery LLP" identity is visible (that is why the old
# ci-build keychain reference was removed 2026-10-01). Do not re-add one.
#
# How: (1) archive UNSIGNED, (2) ad-hoc sign the archive with the app's REAL entitlements so they
# survive (an unsigned archive exports with NO push/Wallet/universal links, which is exactly how the
# first submission shipped), (3) export with automatic signing + API key, Apple signs in the cloud.
set -e
source ~/.zshrc 2>/dev/null || true
source ~/.appstoreconnect/balfour.env
KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
TEAM_ID=2GRD8DS9U5
PASS_TYPE="${TEAM_ID}.pass.gs.balfour.loyalty"
DOMAINS=(founders.balfourwinery.com balfour.boldthin.gs)
APP_URL=https://founders.balfourwinery.com

cd ~/balfour-founders-club-app
# BALFOUR-BLOCK-HEIGHT-VERSION-2026-12-09 (healer:ece0de1e, Kyle 2026-10-05): MARKETING_VERSION and CURRENT_PROJECT_VERSION are the Bitcoin block height
# (same height as the Android leg of this commit; scripts/release-version-lib.sh). IOS_BUILD_NUMBER overrides (the Mac cannot reach the box blockheight endpoint).
. ~/balfour-founders-club-app/scripts/release-version-lib.sh
BF_VERSION="${IOS_BUILD_NUMBER:-$(balfour_release_version)}" || { echo "❌ BLOCK-HEIGHT VERSION: no height, not building (set IOS_BUILD_NUMBER from the box)"; exit 1; }
echo "iOS version = block height $BF_VERSION"
# RENDER-GATE-2026-10-23 (healer:4b3d7c53): the native card must match its React reference pixel for pixel. The gate
# renders on the box (scripts/render-gate/render-gate.sh ios) and stamps the commit here on a pass; refuse a commit
# without a stamp from the last 24 h (the reference is the live site, so an old pass can be out of date).
RG_SHA=$(git -C ~/balfour-founders-club-app rev-parse HEAD)
RG_STAMP=~/.render-gate/balfour-founders-club-app-$RG_SHA-ios.pass
if [ ! -f "$RG_STAMP" ] || [ -n "$(find "$RG_STAMP" -mmin +1440)" ]; then
  echo "❌ RENDER-GATE: no iOS render-gate pass for $RG_SHA in the last 24 h. On the box: ~/balfour-founders-club-app/scripts/render-gate/render-gate.sh ios"
  exit 1
fi
echo "✅ RENDER-GATE: iOS render gate passed for $RG_SHA ($(cat "$RG_STAMP"))"
npx cap sync ios
grep -q "\"url\": \"$APP_URL\"" ios/App/App/capacitor.config.json || { echo "❌ CONFIG-GUARD: server.url is not $APP_URL"; exit 1; }

cd ios/App
# IOS-ROOT-VC-GUARD-2026-10-20 (healer:596fd32f): under the UIScene life cycle SceneDelegate builds the window and
# Main.storyboard is never loaded, so a bare CAPBridgeViewController silently skips MainViewController (the 6 s
# weak-signal fallback and the native member card). Refuse to archive unless SceneDelegate builds MainViewController.
if ! grep -q "rootViewController = MainViewController()" App/SceneDelegate.swift; then
  echo "❌ IOS-ROOT-VC-GUARD: App/SceneDelegate.swift does not build MainViewController - the native card and offline fallback would never run. Do NOT archive."
  exit 1
fi
# MAC-LOAD-GUARD (healer:68e48395, as Randalls): admission cap on xcodebuild (exit 75 = Mac too loaded, retry later).
[ ! -x "$HOME/bin/mac-load-guard" ] || "$HOME/bin/mac-load-guard" admit build || exit $?
rm -rf build
echo "=== ARCHIVE (unsigned) START $(date) ==="
xcodebuild -project App.xcodeproj -scheme App -configuration Release -destination "generic/platform=iOS" \
  -archivePath build/App.xcarchive clean archive CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO MARKETING_VERSION=$BF_VERSION CURRENT_PROJECT_VERSION=$BF_VERSION \
  DEVELOPMENT_TEAM=$TEAM_ID > build-archive-cloud.log 2>&1 || { tail -30 build-archive-cloud.log; exit 1; }
echo "=== ARCHIVE DONE $(date) ==="

# Entitlements come from THIS project's App.entitlements only. (Never "newest App.app.xcent in
# DerivedData": every Capacitor project here is named "App", and that once picked up Randalls' pass type.)
XC=$(mktemp /tmp/balfour.XXXXXX.entitlements)
sed "s/\$(TeamIdentifierPrefix)/${TEAM_ID}./" App/App.entitlements > "$XC"
plutil -lint "$XC" >/dev/null
grep -q "<string>${PASS_TYPE}</string>" "$XC" || { echo "❌ entitlements do not carry ${PASS_TYPE}"; exit 1; }
grep -qi randalls "$XC" && { echo "❌ entitlements mention randalls"; exit 1; }
APP=build/App.xcarchive/Products/Applications/App.app
for f in $APP/Frameworks/*.framework(N); do codesign --force --sign - "$f"; done
codesign --force --sign - --entitlements "$XC" --generate-entitlement-der "$APP"
rm -f "$XC"

echo "=== EXPORT (cloud-signed) START $(date) ==="
xcodebuild -exportArchive -archivePath build/App.xcarchive -exportOptionsPlist exportOptions-cloud.plist \
  -exportPath build/export -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
echo "=== EXPORT DONE $(date) ==="
ls -la build/export
# IOS-SYMBOLS-NOT-IN-IPA-2026-12-27 (healer:5066bf3d): exportOptions uploadSymbols is false, because the Symbols folder it adds to the IPA
# names this Mac's build paths and the store hardening gate refuses it. The dSYMs stay private here, to read a crash report with.
DSYMS="$HOME/app-mappings/balfour/ios/$BF_VERSION"
mkdir -p "$DSYMS" && cp -R build/App.xcarchive/dSYMs/ "$DSYMS/"

# ENTITLEMENT-GUARD on the exported IPA (same contract as build-ios.sh).
CHECK_DIR=$(mktemp -d)
unzip -q build/export/App.ipa -d "$CHECK_DIR"
ents=$(codesign -d --entitlements - --xml "$CHECK_DIR/Payload/App.app" 2>/dev/null | plutil -convert xml1 -o - - 2>/dev/null)
signer=$(codesign -dvv "$CHECK_DIR/Payload/App.app" 2>&1 | grep "Authority=Apple Distribution" || true)
fail=0
print -r -- "$ents" | grep -A1 '<key>aps-environment</key>' | grep -q '<string>production</string>' || { echo "❌ aps-environment is not production"; fail=1; }
print -r -- "$ents" | grep -q "<string>${PASS_TYPE}</string>" || { echo "❌ pass type ${PASS_TYPE} missing"; fail=1; }
for d in $DOMAINS; do print -r -- "$ents" | grep -q "<string>applinks:${d}</string>" || { echo "❌ applinks:${d} missing"; fail=1; }; done
[ -n "$signer" ] || { echo "❌ IPA is not signed by an Apple Distribution identity"; fail=1; }
[ ! -d "$CHECK_DIR/Symbols" ] || { echo "❌ the IPA carries a Symbols folder (build paths): set uploadSymbols to false in the export options"; fail=1; }
if LC_ALL=C grep -rlaE "/Users/[a-z]+/|/home/[a-z]+/" "$CHECK_DIR"; then echo "❌ the files above carry build-machine paths; the store hardening gate would refuse them"; fail=1; fi
# IOS-ICON-BUNDLE-GATE-2026-11-23 (healer:fe4a8dec, after healer:8937cd41): the kit's icon-bundle check on the exported bundle (ITMS-90022/90023).
# The mini's ~/seq1-native-kit is not a git clone, so the gate reads ~/seq1-native-kit-gate there (as Randalls, healer:a05126a4).
[ -n "${SEQ1_KIT:-}" ] || [ -d "$HOME/seq1-native-kit/.git" ] || { [ -d "$HOME/seq1-native-kit-gate/.git" ] && export SEQ1_KIT="$HOME/seq1-native-kit-gate"; }
bash ~/balfour-founders-club-app/scripts/ios-icon-gate.sh "$CHECK_DIR/Payload/App.app" || fail=1
rm -rf "$CHECK_DIR"
[ $fail -eq 0 ] || { echo "Do NOT upload this build."; exit 1; }
echo "✅ ENTITLEMENT-GUARD: production push, ${PASS_TYPE}, applinks ${DOMAINS[*]}, ${signer}"
echo "BUILD_SCRIPT_COMPLETE_OK"
