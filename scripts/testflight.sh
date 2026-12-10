#!/usr/bin/env bash
# Archives the app (Release) as "Atelier Dev" and uploads it to App Store Connect; it shows in TestFlight once Apple
# has processed it (usually 5–30 minutes). docs/releasing.md "TestFlight". With --store, the App Store app "Atelier"
# instead (the Store configuration: bundle id dev.useatelier.app, App Group group.dev.useatelier.app, the plain icon);
# its first upload's -allowProvisioningUpdates registers its extensions' App IDs and its App Group, as the first device
# build did for Atelier Dev's.
#
# Needs, once (docs/releasing.md "TestFlight"): the paid membership for the team in Config/Local.xcconfig
# (DEVELOPMENT_TEAM, as try-local.sh reads it) with your Apple ID in Xcode › Settings › Accounts; the App Store
# Connect app "Atelier Dev" with the bundle id dev.useatelier.ios; the App IDs and the App Group
# group.dev.useatelier.ios (try-local.sh --device registered them), and the widget extension's App ID
# dev.useatelier.ios.widgets with the same App Group (the first
# try-local.sh --device build after the widgets landed registers it). The upload's -allowProvisioningUpdates lets Xcode
# make what distribution needs on that account: the App Store profiles of the app and its two extensions (notifications,
# widgets), and a cloud-managed distribution certificate.
#
# Usage:
#   scripts/testflight.sh                  archive, check the archive, upload
#   scripts/testflight.sh --archive-only   archive and check, nothing else: it asks the Apple account for nothing (no
#                                          -allowProvisioningUpdates), so it signs with the development certificate
#                                          and profiles already on this Mac, and stops if they're missing
#   scripts/testflight.sh --check <archive.xcarchive>
#                                          only the checks, on an archive made earlier
#   --store                                any of the above for the App Store app "Atelier" (App Store Connect's
#                                          "Atelier IDE", not "Atelier Dev"), from the same commit and build number
# Branches (docs/releasing.md "Branches"): main is where work lands; origin/dev is what Atelier Dev has, origin/prod
# what the App Store app has. A full run moves dev (prod with --store) to the uploaded commit, fast-forward only, and --store uploads
# only a commit Atelier Dev already had (ATELIER_STORE_FROM_ANY_COMMIT=1 lifts that, for the owner's exceptions).
#   ATELIER_BUILD_NUMBER   default: the commit count of HEAD (each upload needs a new, higher one)
#   ATELIER_ALLOW_DIRTY=1  build with uncommitted changes (refused otherwise: a build must match a commit)
#   ASC_KEY_ID, ASC_ISSUER_ID  the team's App Store Connect API key (Admin), read from ~/.appstoreconnect/api-key.env
#                          unless set; the key itself is ~/.appstoreconnect/private_keys/AuthKey_<key id>.p8. The full
#                          run signs in with it instead of Xcode's Apple Account session, which expires.
# The release notes are only the app's own "What's new" (CHANGELOG.md): TestFlight's "What to Test" is left empty.
# The archive and its logs stay in build/TestFlight/<build number>-<commit>/ (git-ignored).
set -euo pipefail

cd "$(dirname "$0")/.."

# The build's configuration and what its archive must be (Config/Base.xcconfig, Config/Store.xcconfig, project.yml).
dev_or_store() {
  if [[ $1 == store ]]; then
    CONFIGURATION=Store
    BUNDLE_ID="dev.useatelier.app"
    APP_GROUP="group.dev.useatelier.app"
    DISPLAY_NAME="Atelier"
    ICON_SET="AppIcon"
  else
    CONFIGURATION=Release
    BUNDLE_ID="dev.useatelier.ios"
    APP_GROUP="group.dev.useatelier.ios"
    DISPLAY_NAME="Atelier Dev"
    ICON_SET="AppIconDev"
  fi
  EXTENSION_ID="$BUNDLE_ID.notifications"
  WIDGETS_ID="$BUNDLE_ID.widgets"
}

say() { printf '\033[1;35m▸\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m✗\033[0m %s\n' "$*" >&2; exit 1; }

mode=upload
variant=dev
checked_archive=""
while (( $# )); do
  case "$1" in
    --archive-only) mode=archive ;;
    --store) variant=store ;;
    --check)
      [[ $# -ge 2 && -d "$2" ]] || fail "--check needs an archive (.xcarchive) made earlier."
      mode=check
      checked_archive="$2"
      shift
      ;;
    *) fail "Unknown option $1 (--archive-only, --check <archive.xcarchive>, --store)." ;;
  esac
  shift
done
dev_or_store "$variant"

# What goes up, checked in the archive itself: the identity of "Atelier Dev" (or "Atelier"), the build number, its
# icons, its privacy manifests, its signature, and none of the Debug build's extras. Every problem is listed before stopping.
check_archive() {
  local archive="$1" build="$2" team="$3"
  local app="$archive/Products/Applications/Atelier.app"
  local appex="$app/PlugIns/AtelierNotifications.appex"
  local widgets="$app/PlugIns/AtelierWidgets.appex"
  local core="$app/Frameworks/AtelierCore.framework"
  local problems=() value version count entitlements signed_team extension
  [[ -d "$app" ]] || fail "No Atelier.app in $archive."
  plist() { plutil -extract "$2" raw -o - "$1/Info.plist" 2>/dev/null || true; }

  value=$(plist "$app" CFBundleIdentifier)
  [[ "$value" == "$BUNDLE_ID" ]] || problems+=("bundle id is \"$value\", not $BUNDLE_ID")
  value=$(plist "$appex" CFBundleIdentifier)
  [[ "$value" == "$EXTENSION_ID" ]] || problems+=("the notification extension's bundle id is \"$value\", not $EXTENSION_ID")
  value=$(plist "$widgets" CFBundleIdentifier)
  [[ "$value" == "$WIDGETS_ID" ]] || problems+=("the widget extension's bundle id is \"$value\", not $WIDGETS_ID")
  # Each extension embedded once: a second copy (or a stray one) would be rejected by App Store Connect.
  for value in "$EXTENSION_ID" "$WIDGETS_ID"; do
    count=$(for extension in "$app"/PlugIns/*.appex; do plist "$extension" CFBundleIdentifier; done | grep -cx "$value" || true)
    [[ "$count" == 1 ]] || problems+=("$value is embedded $count times in PlugIns, not once")
  done
  value=$(plist "$app" CFBundleDisplayName)
  [[ "$value" == "$DISPLAY_NAME" ]] || problems+=("Home Screen name is \"$value\", not \"$DISPLAY_NAME\"")

  # The build number, the same in every extension (App Store Connect refuses an upload where they differ).
  version=$(plist "$app" CFBundleShortVersionString)
  value=$(plist "$app" CFBundleVersion)
  [[ -z "$build" || "$value" == "$build" ]] || problems+=("build number is \"$value\", not $build")
  for extension in "$app"/PlugIns/*.appex; do
    [[ "$(plist "$extension" CFBundleVersion)" == "$value" && "$(plist "$extension" CFBundleShortVersionString)" == "$version" ]] \
      || problems+=("$(basename "$extension")'s version isn't the app's ($version, $value)")
  done
  # "What's new" shows this build's own notes: CHANGELOG.md's newest section is "## <this build>". The build is the
  # commit count, so a section written for it is made in the commit that brings HEAD to that count.
  local notes
  notes=$(grep -m1 -E '^## [0-9]+[[:space:]]*$' "$app/CHANGELOG.md" 2>/dev/null | tr -dc '0-9' || true)
  [[ "$notes" == "$value" ]] \
    || problems+=("CHANGELOG.md's newest section is \"## ${notes:-none}\", not \"## $value\": write this build's notes (in a commit of their own, as ## $((value + 1)) on top of HEAD)")

  # The build's icons (DEV, or the plain ones for the App Store): Aurora's as the primary icon, every other theme's as
  # an alternate (scripts/theme_icons.py), named by the Info.plist and alone in the compiled asset catalog: no other
  # build's icon goes up.
  local alternates
  alternates=$(python3 -I -c 'import sys; sys.path.insert(0, "scripts"); import theme_icons
print(" ".join(sorted(f"{sys.argv[1]}-{t}" for t, _, _ in theme_icons.THEMES if t != "aurora")))' "$ICON_SET")
  value=$(plist "$app" CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName)
  [[ "$value" == "$ICON_SET" ]] || problems+=("icon set is \"$value\", not $ICON_SET")
  value=$(plutil -extract CFBundleIcons.CFBundleAlternateIcons xml1 -o - "$app/Info.plist" 2>/dev/null \
    | python3 -I -c 'import plistlib, sys; print(" ".join(sorted(plistlib.loads(sys.stdin.buffer.read()))))' \
    || true)
  [[ "$value" == "$alternates" ]] || problems+=("the alternate icons are \"$value\", not $alternates")
  value=$(xcrun --sdk iphoneos assetutil --info "$app/Assets.car" 2>/dev/null \
    | python3 -I -c 'import json, sys; print(" ".join(sorted({e["Name"] for e in json.load(sys.stdin)[1:] if e.get("AssetType") in ("Icon Image", "MultiSized Image")})))' \
    || true)
  [[ "$value" == "$ICON_SET $alternates" ]] \
    || problems+=("the asset catalog's app icons are \"$value\", not only $ICON_SET and its alternates")

  # Debug-only: the ATS exception for local networking, the local network prompt, and the launch arguments that turn
  # the in-app fake host on. The fake host itself ships: it is the demo ("Try without a computer"), reached only from
  # the welcome.
  # (xml1, not raw: raw can't print a dictionary, and would fail as if the key were missing.)
  plutil -extract NSAppTransportSecurity xml1 -o - "$app/Info.plist" >/dev/null 2>&1 \
    && problems+=("Info.plist has NSAppTransportSecurity (Debug's local networking exception)")
  plutil -extract NSLocalNetworkUsageDescription raw -o - "$app/Info.plist" >/dev/null 2>&1 \
    && problems+=("Info.plist has NSLocalNetworkUsageDescription (Debug only)")
  # (grep reads a process substitution, not a pipe: under pipefail, strings cut short by grep -q would fail the test.)
  # A Debug build keeps the app's code in Atelier.debug.dylib (for previews), beside a stub executable.
  grep -qE 'UseFakeHost|FakeHostPaired' <(strings -a "$app/Atelier" "$app"/*.dylib 2>/dev/null) \
    && problems+=("the app reads the fake host's launch arguments (a Debug build?)")
  for value in "$app"/*.dylib; do
    [[ -e "$value" ]] && problems+=("$(basename "$value") is a Debug build's (previews)")
  done

  # The privacy manifests, where App Store Connect looks for them: the app's and AtelierCore's.
  for value in "$app/PrivacyInfo.xcprivacy" "$core/PrivacyInfo.xcprivacy"; do
    plutil -lint -s "$value" >/dev/null 2>&1 || problems+=("no valid privacy manifest at ${value#"$archive/"}")
  done

  # App Store Connect refuses a build whose App Intents name an Apple product, "Mac" included (ITMS-90626, found only
  # after the upload): every title, description and phrase Shortcuts and Siri show, read from the compiled App Intents
  # metadata of the app and its extensions. Its localized texts are the objects with a "key" and "alternatives".
  local apple_words
  apple_words=$(cat <<'PY'
import json, os, re, sys
products = "apple siri iphone ipad ipod mac macbook imac macos ios ipados watchos visionos airpods homepod"
banned = re.compile(r"\b(" + "|".join(products.split()) + r")\b", re.I)
found = {}
def walk(node):
    if isinstance(node, dict):
        if isinstance(node.get("key"), str) and isinstance(node.get("alternatives"), list):
            for text in [node["key"], *[a for a in node["alternatives"] if isinstance(a, str)]]:
                match = banned.search(text)
                if match:
                    found[text] = match.group(0)
        for child in node.values():
            walk(child)
    elif isinstance(node, list):
        for child in node:
            walk(child)
for bundle in sys.argv[1:]:
    path = os.path.join(bundle, "Metadata.appintents", "extract.actionsdata")
    if os.path.exists(path):
        with open(path) as f:
            walk(json.load(f))
for text, word in sorted(found.items()):
    print(f'"{text}" ("{word}")')
PY
)
  if value=$(python3 -I -c "$apple_words" "$app" "$app"/PlugIns/*.appex); then
    local text
    while IFS= read -r text; do
      if [[ -n "$text" ]]; then
        problems+=("an App Intent text names an Apple product, which App Store Connect refuses (ITMS-90626): $text")
      fi
    done <<<"$value"
  else
    problems+=("the App Intents metadata couldn't be read")
  fi

  # Signed for the team, with push in the app and the App Group in the app and every extension.
  codesign --verify --strict --deep "$app" 2>/dev/null || problems+=("the app's signature doesn't verify")
  signed_team=$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p' || true)
  [[ -z "$team" || "$signed_team" == "$team" ]] || problems+=("signed for team \"$signed_team\", not $team")
  for extension in "$app" "$app"/PlugIns/*.appex; do
    entitlements=$(codesign -d --entitlements - --xml "$extension" 2>/dev/null || true)
    grep -q "$APP_GROUP" <<<"$entitlements" || problems+=("$(basename "$extension") isn't entitled to $APP_GROUP")
  done
  entitlements=$(codesign -d --entitlements - --xml "$app" 2>/dev/null || true)
  grep -q 'aps-environment' <<<"$entitlements" || problems+=("Atelier.app has no push entitlement (aps-environment)")

  if (( ${#problems[@]} )); then
    printf '\033[1;31m✗\033[0m The archive is not what TestFlight should get:\n' >&2
    printf '  - %s\n' "${problems[@]}" >&2
    return 1
  fi
  say "Archive checked: $BUNDLE_ID \"$DISPLAY_NAME\" $version ($(plist "$app" CFBundleVersion)), icon $ICON_SET, privacy manifests, signed for team ${signed_team:-?}, no Debug extras."
  # The owner's export compliance answer (docs/releasing.md "Export compliance"), so App Store Connect asks nothing per build.
  [[ "$(plutil -extract ITSAppUsesNonExemptEncryption raw -o - "$app/Info.plist" 2>/dev/null)" == "false" ]] \
    || fail "The archive doesn't say ITSAppUsesNonExemptEncryption false (App/Support/Info.plist): docs/releasing.md \"Export compliance\"."
}

if [[ $mode == check ]]; then
  check_archive "$checked_archive" "" ""
  exit
fi

# The signing team: Config/Local.xcconfig (git-ignored, so a new worktree has none), never the example's placeholder.
team=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]\{10\}\).*/\1/p' \
  Config/Local.xcconfig 2>/dev/null | tail -1 || true)
[[ -n "$team" && "$team" != ABCDE12345 ]] \
  || fail "No signing team: copy Config/Local.xcconfig.example to Config/Local.xcconfig and set DEVELOPMENT_TEAM."

if [[ "${ATELIER_ALLOW_DIRTY:-}" != 1 && -n "$(git status --porcelain)" ]]; then
  fail "Uncommitted changes: commit them first (or ATELIER_ALLOW_DIRTY=1), so the build matches a commit."
fi
build="${ATELIER_BUILD_NUMBER:-$(git rev-list --count HEAD)}"
[[ "$build" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail "ATELIER_BUILD_NUMBER must be a number such as 42 (or 42.1), not \"$build\"."
commit=$(git rev-parse --short HEAD)

out="build/TestFlight/$build-$commit"
[[ $variant == dev ]] || out+="-$variant"
archive="$out/Atelier.xcarchive"
rm -rf "$out"
mkdir -p "$out"
note=""
[[ -z "$(git status --porcelain)" ]] || note=" (uncommitted changes included)"
say "$DISPLAY_NAME ($BUNDLE_ID), build $build, commit $commit$note, team $team."

# What each app has is a branch on origin: the App Store app gets only what Atelier Dev's testers have had.
release_branch=dev
if [[ $mode == upload ]]; then
  git fetch -q origin || fail "Couldn't fetch origin, which says what Atelier Dev and the App Store app have."
  if [[ $variant == store ]]; then
    release_branch=prod
    if [[ "${ATELIER_STORE_FROM_ANY_COMMIT:-}" != 1 ]] && ! git merge-base --is-ancestor HEAD origin/dev 2>/dev/null; then
      fail "The App Store app gets only what Atelier Dev has had: upload $commit to Atelier Dev first (scripts/testflight.sh moves origin/dev to it)."
    fi
  fi
fi

# --archive-only asks the account for nothing: without -allowProvisioningUpdates, xcodebuild signs with what this
# Mac has and fails rather than create a certificate or a profile.
provisioning=()
if [[ $mode == upload ]]; then
  provisioning=(-allowProvisioningUpdates)
  # The team's App Store Connect API key (shared with the team's other apps): it never expires until revoked, unlike
  # Xcode's Apple Account session. A variable already set wins over the file, so a one-off run can use another key.
  asc_env="$HOME/.appstoreconnect/api-key.env"
  asc_value() { [[ -f "$asc_env" ]] && sed -n "s/^$1=//p" "$asc_env" | tail -1 || true; }
  ASC_KEY_ID="${ASC_KEY_ID:-$(asc_value ASC_KEY_ID)}"
  ASC_ISSUER_ID="${ASC_ISSUER_ID:-$(asc_value ASC_ISSUER_ID)}"
  if [[ -n "$ASC_KEY_ID" && -n "$ASC_ISSUER_ID" ]]; then
    key_path="$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8"
    [[ -f "$key_path" ]] || fail "No API key at $key_path."
    provisioning+=(-authenticationKeyPath "$key_path" -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")
    say "Signing in with the API key $ASC_KEY_ID."
  else
    say "Signing in with Xcode's Apple Account (no API key: docs/releasing.md \"TestFlight\")."
  fi
fi

say "Archiving ($CONFIGURATION; log: $out/archive.log)…"
if ! xcodebuild archive -project Atelier.xcodeproj -scheme Atelier -configuration "$CONFIGURATION" \
    -destination 'generic/platform=iOS' -archivePath "$archive" -derivedDataPath build/DerivedData \
    -skipPackagePluginValidation -skipMacroValidation ${provisioning[@]+"${provisioning[@]}"} \
    DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic CURRENT_PROJECT_VERSION="$build" \
    >"$out/archive.log" 2>&1; then
  grep -E 'error:' "$out/archive.log" | sort -u | tail -15 >&2 || tail -30 "$out/archive.log" >&2
  if [[ $mode == archive ]] && grep -qiE 'provisioning profile|signing certificate|allowProvisioningUpdates' "$out/archive.log"; then
    fail "Signing needs a certificate or profile this Mac doesn't have; --archive-only won't ask the Apple account for it (the full run's -allowProvisioningUpdates would)."
  fi
  fail "The archive failed (log: $out/archive.log)."
fi

check_archive "$archive" "$build" "$team"

if [[ $mode == archive ]]; then
  say "Stopped before the upload (--archive-only). The archive: $archive"
  exit 0
fi

cat >"$out/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

say "Uploading to App Store Connect (log: $out/upload.log)…"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$out/ExportOptions.plist" \
  -exportPath "$out/export" "${provisioning[@]}" >"$out/upload.log" 2>&1 \
  || { grep -E 'error' "$out/upload.log" | tail -15 >&2 || true; fail "The upload failed (log: $out/upload.log)."; }

say "$DISPLAY_NAME build $build uploaded. It shows in App Store Connect › TestFlight once Apple has processed it."

# The branch follows the upload, fast-forward only: a build off its line leaves it where it was, and says so.
if git push -q origin "$(git rev-parse HEAD):refs/heads/$release_branch" 2>"$out/push.log"; then
  say "origin/$release_branch is now $commit: what $DISPLAY_NAME has."
else
  say "origin/$release_branch stays where it was: $commit isn't on its line (log: $out/push.log; docs/releasing.md \"Branches\")."
fi
