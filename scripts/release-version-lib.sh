# BALFOUR-BLOCK-HEIGHT-VERSION-2026-12-09 (healer:ece0de1e, Kyle 2026-10-05 decision: every native app versions by Bitcoin block height; copied
# from boldthings-door-native/scripts/release-version-lib.sh, healer:54e579d5, and villiers-native, healer:02a741a1).
# Sourced by every release leg (Android + iOS). The version of a release is the Bitcoin block height, read ONCE per commit by the pinned kit's
# scripts/release-version.sh (canonical localhost:9899/blockheight only, aborts rather than ship 0, never suffixed: a height already
# released takes the next number). Every leg of the same commit shares it through build/release-version.txt ("<height> <sha>").
# Android versionCode = 1_000_000_000 + height*10 (same as Sessions/Studio/Villiers/Door; far above the old yyDDDHHMM codes, so updates install over them).
# iOS: MARKETING_VERSION = CFBundleVersion = the height (a released short version takes no new build, so each release is a new version).
#   balfour_release_version [extra release-version.sh args, e.g. --feed <url>]   prints the height for HEAD
balfour_release_version() {
  local root sha f kit v
  root="$(git rev-parse --show-toplevel)"; sha="$(git -C "$root" rev-parse HEAD)"; f="$root/build/release-version.txt"
  if [ -s "$f" ] && [ "$(awk '{print $2}' "$f")" = "$sha" ]; then awk '{print $1}' "$f"; return 0; fi
  kit="${SEQ1_KIT_DIR:-$HOME/seq1-native-kit}"
  [ -f "$kit/scripts/release-version.sh" ] || { echo "release-version-lib: $kit/scripts/release-version.sh missing" >&2; return 1; }
  v="$(bash "$kit/scripts/release-version.sh" --repo "$root" "$@")" || { echo "no block-height version: not releasing" >&2; return 1; }
  mkdir -p "$root/build"; echo "$v $sha" > "$f"; echo "$v"
}
balfour_version_code() { echo $((1000000000 + $1 * 10)); }
