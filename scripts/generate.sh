#!/usr/bin/env bash
# Regenerates Atelier.xcodeproj from project.yml (run scripts/bootstrap.sh once first), and the Debug Info.plist
# from the Release one: Debug adds only the ATS exception for local networking, so a phone or the Simulator can reach
# a relay on the Mac over http. Both generated files are committed so Xcode opens the project as is.
set -euo pipefail

cd "$(dirname "$0")/.."

BIN=".tools/xcodegen/bin/xcodegen"
if [[ ! -x "$BIN" ]]; then
  echo "error: XcodeGen is missing; run scripts/bootstrap.sh first." >&2
  exit 1
fi

release_plist="App/Support/Info.plist"
debug_plist="App/Support/Info-Debug.plist"
cp "$release_plist" "$debug_plist"
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$debug_plist"
plutil -lint -s "$debug_plist"

"$BIN" generate --quiet --spec project.yml
echo "Generated Atelier.xcodeproj."
