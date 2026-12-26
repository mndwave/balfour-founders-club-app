#!/bin/bash
# Build the signed Balfour Android release ONCE and ship the SAME build to both places:
#   - Google Play (AAB)                          : play-release.mjs
#   - media.seq1.net/apps/balfour-founders-club/ : APK, for Obtainium (Kyle's test channel)
# versionName = the Bitcoin block height, versionCode = 1_000_000_000 + height*10 (scripts/release-version-lib.sh), passed to gradle, so the
# APK on media and the AAB on Play can never carry different versions.
#
#   scripts/release-android.sh                      build + verify only
#   scripts/release-android.sh --media-only         build, publish the APK to media (catch-up: AAB already on Play)
#   scripts/release-android.sh --publish [track]    build, upload AAB to Play (default internal, draft), publish APK to media
#   scripts/release-android.sh --verify             compare media vs Play (exit 1 on drift), no build
#
# Passwords come from global.conf into this process's environment only; nothing secret is echoed
# (global-conf transcript-leak mandate).
set -euo pipefail
cd "$(dirname "$0")/.."
CONF="$HOME/seq1-healer/global.conf"
PKG="gs.boldthin.balfour.foundersclub"
PREFIX="apps/balfour-founders-club"
# ANDROID-SDK-PATH-2026-12-27 (healer:5066bf3d): gradle needs the SDK path; a session shell does not carry it, so the first block-height build stopped here.
export ANDROID_HOME="${ANDROID_HOME:-$HOME/android-sdk}"
BT="$HOME/android-sdk/build-tools/$(ls "$HOME/android-sdk/build-tools" | sort -V | tail -1)"
MODE="${1:-build}"; TRACK="${2:-internal}"

# BALFOUR-BLOCK-HEIGHT-VERSION-2026-12-09 (healer:ece0de1e, Kyle 2026-10-05): versionName = the Bitcoin block height at release, versionCode = 1_000_000_000 + height*10
# (scripts/release-version-lib.sh; as Sessions/Studio/Villiers/Door). The old yyDDDHHMM codes (262750958) stay far below, so installs update over them.
if [ "$MODE" = "--bump" ]; then
  echo "--bump is retired: the version is the block height, read at release time (scripts/release-version-lib.sh)"; exit 0
fi

conf_key() { awk -v k="$1" -F'"' '$0 ~ "^ *" k " *=" { print $2; exit }' "$CONF"; }
r2_env() {
  AWS_ACCESS_KEY_ID="$(conf_key R2_ACCESS_KEY_ID)"; export AWS_ACCESS_KEY_ID
  AWS_SECRET_ACCESS_KEY="$(conf_key R2_SECRET_ACCESS_KEY)"; export AWS_SECRET_ACCESS_KEY
  export AWS_DEFAULT_REGION=auto
  R2="--endpoint-url https://$(conf_key R2_ACCOUNT_ID).r2.cloudflarestorage.com"
}

# Highest versionCode Play knows on ANY track (internal, closed, production).
play_max_code() {
  local edit; edit=$(node ~/.local/bin/play-api.mjs POST "/applications/$PKG/edits" | sed "1s/^[0-9]* //" | node -e 'process.stdin.on("data",d=>console.log(JSON.parse(d).id))')
  node ~/.local/bin/play-api.mjs GET "/applications/$PKG/edits/$edit/tracks" \
    | sed '1s/^[0-9]* //' | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const c=(JSON.parse(s).tracks||[]).flatMap(t=>(t.releases||[]).flatMap(r=>(r.versionCodes||[]).map(Number)));console.log(c.length?Math.max(...c):0)})'
  node ~/.local/bin/play-api.mjs DELETE "/applications/$PKG/edits/$edit" >/dev/null 2>&1 || true
}
media_code() { curl -fsS "https://media.seq1.net/$PREFIX/index.html" | sed -n 's/.*code \([0-9]*\)).*/\1/p' | head -1; }

if [ "$MODE" = "--verify" ]; then
  P="$(play_max_code)"; M="$(media_code || true)"
  echo "Play highest versionCode: $P · media.seq1.net: ${M:-none}"
  [ "$P" = "${M:-none}" ] && { echo "ALIGNED"; exit 0; }
  echo "DRIFT: media APK is not the build on Play. Run scripts/release-android.sh --media-only (or --publish)."; exit 1
fi

# Ship only what is committed: a publish refuses a dirty tracked tree.
if [ "$MODE" != "build" ] && ! { git diff --quiet HEAD -- && git diff --cached --quiet; }; then
  echo "uncommitted changes to tracked files: not publishing"; git status --short -uno | head -10; exit 1
fi

# Version of this commit: the block height (shared with the iOS leg through build/release-version.txt); the media index is the feed of heights already released.
. scripts/release-version-lib.sh
VERSION_NAME="$(balfour_release_version --feed "https://media.seq1.net/$PREFIX/index-v2.json")" || { echo "no block-height version: not releasing"; exit 18; }
VERSION_CODE="$(balfour_version_code "$VERSION_NAME")"
# Monotonic: Play and Android refuse a lower code; never ship one that is not above everything Play knows.
if [ "$MODE" = "--publish" ]; then PMAX="$(play_max_code)"; [ "$VERSION_CODE" -gt "${PMAX:-0}" ] || { echo "versionCode $VERSION_CODE is not above Play highest $PMAX: not publishing"; exit 10; }; fi
# MEDIA-CATCHUP-SAME-VERSION-2026-12-09 (healer:6abc8de1): --media-only is a catch-up for an AAB already on Play. The version is per
# commit, so from any other commit it would publish a build Play does not have: refuse before the build.
if [ "$MODE" = "--media-only" ]; then PMAX="$(play_max_code)"; [ "$VERSION_CODE" = "$PMAX" ] || { echo "REFUSED: this commit builds code $VERSION_CODE but Play highest is $PMAX. A media-only build cannot match Play; ship with --publish."; exit 10; }; fi

# Signing values come from the compartment store (seq1-compartment get), falling back to the [balfour-founders-club] block of global.conf (3 lines either side of its key_alias) until the strip.
near_alias() { awk -v want="$1" '
  /key_alias *= *"balfour-founders-club"/ { hit = NR } { lines[NR] = $0 }
  END { for (i = hit - 3; i <= hit + 3; i++) if (i > 0 && lines[i] ~ "^ *" want " *=") { v = lines[i]; sub(/^[^=]*= *"/, "", v); sub(/".*$/, "", v); print v; exit } }' "$CONF"; }
KEYSTORE_PASSWORD="$(seq1-compartment get balfour_founders_club_app keystore_password 2>/dev/null || near_alias keystore_password)"; export KEYSTORE_PASSWORD
KEY_PASSWORD="$(seq1-compartment get balfour_founders_club_app key_password 2>/dev/null || near_alias key_password)"; export KEY_PASSWORD
export KEY_ALIAS="balfour-founders-club"
[ -n "$KEYSTORE_PASSWORD" ] && [ -n "$KEY_PASSWORD" ] || { echo "keystore credentials not found in global.conf"; exit 1; }

npx cap sync android >/dev/null
# CARD-PAGE-WEBVIEW-2026-10-24 (healer:4b3d7c53): the member card ships as the bundled offline copy of the live page, rebuilt
# here from the deployed site so every release carries the current card (refuses if the copy cannot be proven equal).
node scripts/card-page/build-card-page.mjs || { echo "BUILD REFUSED: the card page copy could not be built"; exit 1; }
# RENDER-GATE-2026-10-23 (healer:4b3d7c53): every native element must match its React reference pixel for pixel
# (AGENTS.md). Refuse the build on any divergence; the fix is the native element, never a looser gate.
env -u KEYSTORE_PASSWORD -u KEY_PASSWORD scripts/render-gate/render-gate.sh android || { echo "BUILD REFUSED: render gate failed (native element differs from the React reference)"; exit 1; }
( cd android && ./gradlew -q :app:bundleRelease -PversionCode="$VERSION_CODE" -PversionName="$VERSION_NAME" && ./gradlew -q :app:assembleRelease -PapkAbi=arm64-v8a -PversionCode="$VERSION_CODE" -PversionName="$VERSION_NAME" )
unset KEYSTORE_PASSWORD KEY_PASSWORD

APK=android/app/build/outputs/apk/release/app-release.apk
AAB=android/app/build/outputs/bundle/release/app-release.aab
# R8-BALFOUR-2026-11-12 (healer:8ab059db): R8 renames the release classes. Play reads the mapping inside the AAB; keep a private
# copy (never published) where terminal-api r8_retrace looks: ~/app-mappings/balfour/android/<versionName>/<versionCode>.txt.
MAP=android/app/build/outputs/mapping/release/mapping.txt
[ -s "$MAP" ] || { echo "BUILD REFUSED: R8 mapping.txt not produced (minifyEnabled off?)"; exit 1; }
# R8-CAPACITOR-ANNOTATIONS-2026-12-27 (healer:5066bf3d): see android/app/proguard-rules.pro.
grep -q "^com.getcapacitor.annotation.CapacitorPlugin -> com.getcapacitor.annotation.CapacitorPlugin:" "$MAP" || { echo "BUILD REFUSED: R8 did not keep the Capacitor plugin annotations; push and every other permission check would fail quietly"; exit 1; }
mkdir -p "$HOME/app-mappings/balfour/android/$VERSION_NAME" && cp "$MAP" "$HOME/app-mappings/balfour/android/$VERSION_NAME/$VERSION_CODE.txt"
"$BT/apksigner" verify --print-certs "$APK" | grep -E 'Signer.*certificate (DN|SHA-256)'
"$BT/aapt2" dump badging "$APK" | sed -n 1p
# LOYALTY-NATIVE-SHELL-2026-10-20 (healer:6d37d06c): the build manifest of the native screens, as the device reads it. Without the
# card in it the screen gate would send it to the hosted page. History is the live page since fd53ed8 (healer:4b3d7c53), so it is not
# in the manifest and is no longer asked for (healer:5066bf3d).
mkdir -p build
unzip -p "$APK" assets/screens.json > build/screens.json 2>/dev/null || true
grep -q '"card"' build/screens.json || { echo "BUILD REFUSED: assets/screens.json missing or without the card (emitScreensJson)"; exit 1; }
echo "screens.json: $(cat build/screens.json)"
echo "built version $VERSION_NAME (code $VERSION_CODE): APK + AAB from one gradle run, commit $(git rev-parse --short HEAD)"
[ "$MODE" = "build" ] && exit 0

if [ "$MODE" = "--publish" ]; then
  node ~/.local/bin/play-release.mjs "$PKG" "$AAB" "$TRACK" draft "$VERSION_NAME" "${RELEASE_NOTES:-}" \
    || { echo "Play upload FAILED: not publishing the APK to media (they must stay aligned)"; exit 1; }
fi

# ---- media.seq1.net: public versioned APK + index page (Obtainium source = HTML, newest *.apk link) ----
r2_env
VERSIONED="balfour-founders-club-$VERSION_NAME-$VERSION_CODE.apk"
TYPE="application/vnd.android.package-archive"
mkdir -p build
aws $R2 s3 cp "$APK" "s3://media/$PREFIX/$VERSIONED" --content-type "$TYPE" --only-show-errors
aws $R2 s3 cp "$APK" "s3://media/$PREFIX/balfour-founders-club-latest.apk" --content-type "$TYPE" --cache-control no-cache --only-show-errors
# F-Droid-style index: Obtainium's repo source reads real versionName/versionCode from it (no link guessing).
node "$(dirname "$0")/obtainium-repo-index.mjs" build/index-v2.json "$PKG" "Balfour Founders Club" "$VERSION_NAME" "$VERSION_CODE" "$APK" "$VERSIONED" "https://media.seq1.net/$PREFIX" \
  && aws $R2 s3 cp build/index-v2.json "s3://media/$PREFIX/index-v2.json" --content-type application/json --cache-control no-cache --only-show-errors
# The same screens.json the APK embeds, at parity.toml manifest_url, for seq1-healer's loyalty_native_parity watchdog.
aws $R2 s3 cp build/screens.json "s3://media/$PREFIX/screens.json" --content-type application/json --cache-control no-cache --only-show-errors
# Obtainium compares versionCode (the number in the filename), so refreshes stop flagging phantom updates.
OBT_LINK="$(node "$(dirname "$0")/obtainium-link.mjs" "$PKG" "Balfour Founders Club" "https://media.seq1.net/$PREFIX/index.html")"
cat > build/index.html <<HTML
<!doctype html><meta charset="utf-8"><title>Balfour Founders Club (Android)</title>
<p>Latest: <a href="$VERSIONED">$VERSIONED</a> (version $VERSION_NAME, code $VERSION_CODE)</p>
<p><a href="$OBT_LINK">Add to Obtainium with the correct update settings</a> (tap once on the phone; replaces any existing entry for this app)</p>
HTML
aws $R2 s3 cp build/index.html "s3://media/$PREFIX/index.html" --content-type "text/html; charset=utf-8" --cache-control no-cache --only-show-errors
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
code=$(curl -s -o /dev/null -w '%{http_code}' "https://media.seq1.net/$PREFIX/$VERSIONED")
echo "media.seq1.net: $VERSIONED -> HTTP $code · index https://media.seq1.net/$PREFIX/index.html (Obtainium needs the explicit index.html; the bare folder 404s)"
[ "$code" = "200" ] || { echo "public APK not reachable"; exit 1; }
# ANDROID-APPS-IN-SESSIONS-2026-11-13 (seq1-healer healer:10c89f09): the one release note with Install in Sessions, replaced in place per
# app; also the release guard (APK, SHA-256, size, Obtainium page + link, BOLDTHINGS developer).
android-release-note balfour-founders-club || { echo "android-release-note refused: the release is not complete"; exit 1; }
# BALFOUR-BLOCK-HEIGHT-VERSION-2026-12-09 (healer:ece0de1e): tag the released height (release-version.sh reads v<height> tags so a height is never reused).
{ git tag -f "v$VERSION_NAME" HEAD && git push -q origin "refs/tags/v$VERSION_NAME"; } >/dev/null 2>&1 || echo "tag v$VERSION_NAME not pushed (the media index still records the height)"
