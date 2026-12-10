# Shared by the scripts that run on a connected iPhone (sourced, not run): the signing team and the iPhone named.
# shellcheck shell=bash

# The signing team: Config/Local.xcconfig (git-ignored), never the example's placeholder. Empty when there is none.
# `|| true`: without the file, sed fails and pipefail would end the caller before its own message.
signing_team() {
  sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]\{10\}\).*/\1/p' \
    Config/Local.xcconfig 2>/dev/null | tail -1 | grep -v '^ABCDE12345$' || true
}

# A device by its UDID (00008110-001A2B3C4D5E801E, or 40 hex digits on older iPhones) or its name, printed as that
# one iPhone's UDID. A name is looked up in CoreDevice's list (only read, into the folder `$2`); two named alike are
# refused rather than one picked. Nothing is printed, and the status is 1, when no single iPhone matches.
device_udid() {
  local device="$1" folder="$2"
  if [[ "$device" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ || "$device" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    echo "$device"
    return 0
  fi
  mkdir -p "$folder"
  xcrun devicectl list devices --quiet --timeout 30 --json-output "$folder/devices.json" >/dev/null 2>&1 || {
    echo "error: devicectl couldn't list the devices: pass the iPhone's UDID (Xcode › Devices)." >&2
    return 1
  }
  /usr/bin/python3 -I - "$folder/devices.json" "$device" <<'PY'
import json, sys

path, wanted = sys.argv[1:3]
with open(path) as f:
    devices = json.load(f).get("result", {}).get("devices", [])
found = []
for device in devices:
    # The `properties` dictionary, or the older keys it replaces.
    props = device.get("properties") or {}
    hardware = props.get("hardware") or device.get("hardwareProperties") or {}
    name = (props.get("state") or {}).get("name") or (device.get("deviceProperties") or {}).get("name") or ""
    if hardware.get("reality") == "physical" and hardware.get("platform") == "iOS" \
            and name.casefold() == wanted.casefold() and hardware.get("udid"):
        found.append(hardware["udid"])
if len(found) != 1:
    print("error: " + (f"no iPhone named \"{wanted}\" is known to this Mac" if not found else
                       f"{len(found)} iPhones are named \"{wanted}\" ({', '.join(found)}): pass one's UDID"),
          file=sys.stderr)
    sys.exit(1)
print(found[0])
PY
}
