#!/usr/bin/env bash
# Exports the screenshots the UI tests attach (one per main screen) into .scratch/screens/iphone/ (git-ignored), from
# the latest result bundles. Run scripts/test.sh ui first.
# Each export replaces the folder; a screenshot a later bundle also has (a test run again alone) replaces the older one.
set -euo pipefail

cd "$(dirname "$0")/.."

tags=(iphone)

found=0
for tag in "${tags[@]}"; do
  # Oldest first: a later run's screenshots win.
  results=$(ls -tdr build/Results-"$tag"-*.xcresult 2>/dev/null || true)
  [[ -z "$results" ]] && continue
  found=1
  out=".scratch/screens/$tag"
  rm -rf "$out"
  mkdir -p "$out"
  for result in $results; do
    raw=$(mktemp -d "${TMPDIR:-/tmp}/atelier-shots.XXXXXX")
    xcrun xcresulttool export attachments --path "$result" --output-path "$raw" >/dev/null
    # The manifest maps exported files to the names the tests gave them.
    python3 -I - "$raw" "$out" <<'PY'
import json, os, shutil, sys
raw, out = sys.argv[1], sys.argv[2]
manifest = json.load(open(os.path.join(raw, "manifest.json")))
for test in manifest:
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", attachment["exportedFileName"])
        # Only the screenshots the tests named ("08-sessions", "motion-02-leaf"): not failure recordings or
        # hierarchies.
        if not (name[:2].isdigit() or name.startswith("motion-") or name.startswith("look-")):
            continue
        shutil.copy(os.path.join(raw, attachment["exportedFileName"]), os.path.join(out, name.split("_")[0] + ".png"))
PY
    rm -rf "$raw"
  done
  ls "$out"/*.png 2>/dev/null || true
done

if [[ $found == 0 ]]; then
  echo "error: no result bundle in build/; run scripts/test.sh ui first." >&2
  exit 1
fi
