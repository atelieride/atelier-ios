#!/usr/bin/env bash
# Exports the screenshots the UI tests attach (one per main screen) from the latest result bundle into
# .scratch/screens/ (git-ignored). Run scripts/test.sh ui first.
set -euo pipefail

cd "$(dirname "$0")/.."

result=$(ls -td build/Results-*.xcresult 2>/dev/null | head -1)
if [[ -z "$result" ]]; then
  echo "error: no result bundle in build/; run scripts/test.sh ui first." >&2
  exit 1
fi

out=".scratch/screens"
rm -rf "$out"
mkdir -p "$out/raw"
xcrun xcresulttool export attachments --path "$result" --output-path "$out/raw" >/dev/null
# The manifest maps exported files to the names the tests gave them.
python3 -I - "$out" <<'PY'
import json, os, shutil, sys
out = sys.argv[1]
manifest = json.load(open(os.path.join(out, "raw", "manifest.json")))
for test in manifest:
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", attachment["exportedFileName"])
        base = name.split("_")[0] if name[:2].isdigit() else name
        shutil.copy(os.path.join(out, "raw", attachment["exportedFileName"]), os.path.join(out, base + ".png"))
PY
ls "$out"/*.png
