#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
#
# Build, ad-hoc sign, and package Samae.
#
# Defaults favour repeat builds:
#   - SWIFT_COMPILATION_MODE=incremental so the derived-data path can reuse work
#   - COMPILER_INDEX_STORE_ENABLE=NO (no IDE index store needed for a release)
#   - DEBUG_INFORMATION_FORMAT=dwarf (skip dSYM generation)
#
# Override any setting with an environment variable, for example:
#   SWIFT_COMPILATION_MODE=wholemodule DEBUG_INFORMATION_FORMAT=dwarf-with-dsym ./scripts/build-ipa.sh

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="${MARKETING_VERSION:-$(grep -m1 'MARKETING_VERSION:' project.yml | awk '{print $2}' | tr -d '"')}"
VERSION="${VERSION:-0.1.0}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-build}"
IPA_PATH="${IPA_PATH:-Samae.ipa}"
COMPILATION_MODE="${SWIFT_COMPILATION_MODE:-incremental}"
DEBUG_FORMAT="${DEBUG_INFORMATION_FORMAT:-dwarf}"
APP="$DERIVED_DATA_PATH/Build/Products/Release-iphoneos/Samae.app"

case "$IPA_PATH" in
  /*) ;;
  *) IPA_PATH="$PWD/$IPA_PATH" ;;
esac

echo "Building Samae $VERSION (Swift: $COMPILATION_MODE)"

# The built-in JavaScript source is authored in source/ and generated into
# the app's resource. Keep both in sync before packaging.
if command -v python3 >/dev/null 2>&1 && [ -f tools/make_source.py ] && [ -d source ]; then
  python3 tools/make_source.py source --inline \
    Sources/Access/SamaeNative/runtime/default_source.json >/dev/null
fi

# The per-app native engines are generated copies of the runtime sources. Keep
# their prefixed symbols in sync before compiling them into the app.
if command -v python3 >/dev/null 2>&1 && [ -f tools/make_app_engine.py ]; then
  python3 tools/make_app_engine.py >/dev/null
fi

xcodebuild -project Samae.xcodeproj -scheme Samae \
  -configuration Release -sdk iphoneos ARCHS=arm64e \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  -parallelizeTargets -quiet \
  MARKETING_VERSION="$VERSION" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  REGISTER_APP_GROUPS=YES \
  SWIFT_COMPILATION_MODE="$COMPILATION_MODE" \
  COMPILER_INDEX_STORE_ENABLE=NO \
  DEBUG_INFORMATION_FORMAT="$DEBUG_FORMAT" \
  build

test -d "$APP" || {
  echo "Build produced no app at $APP" >&2
  exit 1
}

# Match the local builder: ad-hoc sign the embedded widget first, then the app,
# with each bundle's entitlements. This is not a distribution signature; a
# sideloading tool still signs the IPA with your own certificate/profile.
codesign -f -s - --entitlements Sources/Widgets/SamaeWidgets.entitlements \
  "$APP/PlugIns/SamaeWidgets.appex"
codesign -f -s - --entitlements Samae.entitlements "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p "$(dirname "$IPA_PATH")"
rm -f "$IPA_PATH"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/samae-ipa.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
(cd "$STAGE" && zip -qr "$IPA_PATH" Payload)

# The Chinese Font Overwrite converter needs the 232-face PingFang name table.
# Check the packaged IPA, not just the source tree: a target/resource wiring
# mistake must fail CI before an unusable release can be uploaded.
python3 - "$IPA_PATH" <<'PY'
import json
import sys
import zipfile

resource = "PingFangUI-names.json"
with zipfile.ZipFile(sys.argv[1]) as archive:
    matches = [name for name in archive.namelist() if name.endswith("/" + resource)]
    if len(matches) != 1:
        raise SystemExit(f"IPA resource check failed: expected one {resource}, found {matches}")
    try:
        names = json.loads(archive.read(matches[0]).decode("utf-8"))
    except Exception as error:
        raise SystemExit(f"IPA resource check failed: {resource} is not valid JSON ({error})")
fields = {"nameID", "platformID", "platEncID", "langID", "value"}
if len(names) != 232 or not all(
    isinstance(record_set, list) and record_set
    and all(isinstance(record, dict) and fields <= record.keys()
            and isinstance(record["value"], str) for record in record_set)
    for record_set in names
):
    raise SystemExit(f"IPA resource check failed: {resource} does not contain 232 valid face name sets")
postscript = {r["value"] for records in names for r in records if r["nameID"] == 6}
if len(postscript) != 232:
    raise SystemExit(f"IPA resource check failed: {resource} has {len(postscript)} unique PostScript names, expected 232")
print(f"Verified {resource} in the IPA: 232 faces")
PY

echo "IPA: $IPA_PATH"
echo "SHA-256: $(shasum -a 256 "$IPA_PATH" | awk '{print $1}')"
