#!/usr/bin/env bash
# Fetches the pinned XcodeGen release into .tools/ (git-ignored), checks its SHA-256, then generates
# Atelier.xcodeproj from project.yml. Safe to run again: a matching binary is reused.
set -euo pipefail

cd "$(dirname "$0")/.."

# The pre-push hook that keeps what is private out of this public repository.
scripts/public-check.sh --install

XCODEGEN_VERSION="2.48.0"
# SHA-256 of xcodegen.zip from https://github.com/yonaskolb/XcodeGen/releases/tag/2.48.0, checked against the
# digest GitHub publishes for the release asset.
XCODEGEN_SHA256="620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892"
XCODEGEN_URL="https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"

TOOLS=".tools"
BIN="$TOOLS/xcodegen/bin/xcodegen"

installed_version() {
  [[ -x "$BIN" ]] && "$BIN" --version 2>/dev/null | awk '{print $NF}'
}

if [[ "$(installed_version || true)" != "$XCODEGEN_VERSION" ]]; then
  echo "Fetching XcodeGen ${XCODEGEN_VERSION}..."
  download="$TOOLS/downloads"
  rm -rf "$download"
  mkdir -p "$download"
  curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
    --output "$download/xcodegen.zip" "$XCODEGEN_URL"
  echo "$XCODEGEN_SHA256  $download/xcodegen.zip" | shasum -a 256 --check --status || {
    echo "error: xcodegen.zip does not match the pinned SHA-256; refusing to use it." >&2
    exit 1
  }
  rm -rf "$TOOLS/xcodegen"
  unzip -q "$download/xcodegen.zip" -d "$TOOLS"
  rm -rf "$download"
  echo "XcodeGen $(installed_version) ready in $TOOLS/xcodegen."
fi

scripts/generate.sh
