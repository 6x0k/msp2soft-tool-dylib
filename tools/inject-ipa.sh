#!/usr/bin/env bash
#
# 6x0k Space — inject XbTweak.dylib into a *decrypted* MSP2 .ipa
#
# Usage:
#   ./inject-ipa.sh <MSP2-decrypted.ipa> <XbTweak.dylib> <output.ipa> [entitlements.plist]
#
# Creates a sideloadable IPA (TrollStore / ESign / Sideloadly) that contains
# the tweak dylib and its scripts. App Store IPAs are FairPlay-encrypted; they
# must be decrypted first, otherwise the executable cannot be modified.
#
# Requires: unzip, zip, insert_dylib (or optool), ldid (optional but recommended).

set -euo pipefail

if [ "$#" -lt 3 ]; then
    echo "Usage: $0 <input.ipa> <XbTweak.dylib> <output.ipa> [entitlements.plist]" >&2
    exit 1
fi

INPUT_IPA="$1"
DYLIB="$2"
OUTPUT_IPA="$3"
ENTITLEMENTS="${4:-}"

[ -f "$INPUT_IPA" ] || { echo "error: $INPUT_IPA not found" >&2; exit 1; }
[ -f "$DYLIB" ] || { echo "error: $DYLIB not found" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOURCE_DIR="$SCRIPT_DIR/../layout/Library/Application Support/XbTweak"
[ -d "$RESOURCE_DIR" ] || { echo "error: resources not found at $RESOURCE_DIR" >&2; exit 1; }

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "==> extracting $INPUT_IPA"
unzip -q "$INPUT_IPA" -d "$WORK_DIR"

APP_DIR="$(find "$WORK_DIR/Payload" -maxdepth 1 -name '*.app' -type d | head -n 1)"
[ -n "$APP_DIR" ] || { echo "error: Payload/*.app not found" >&2; exit 1; }
echo "==> app: $APP_DIR"

EXEC_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP_DIR/Info.plist" 2>/dev/null || true)"
[ -n "$EXEC_NAME" ] || { echo "error: CFBundleExecutable missing" >&2; exit 1; }
EXEC_PATH="$APP_DIR/$EXEC_NAME"
[ -f "$EXEC_PATH" ] || { echo "error: $EXEC_PATH not found" >&2; exit 1; }

echo "==> installing dylib"
mkdir -p "$APP_DIR/Frameworks"
cp "$DYLIB" "$APP_DIR/Frameworks/XbTweak.dylib"

echo "==> copying scripts"
rm -rf "$APP_DIR/XbTweak"
cp -R "$RESOURCE_DIR" "$APP_DIR/XbTweak"

echo "==> adding load command"
if command -v insert_dylib >/dev/null 2>&1; then
    insert_dylib --strip-codesig --inplace \
        "@executable_path/Frameworks/XbTweak.dylib" "$EXEC_PATH" >/dev/null
elif command -v optool >/dev/null 2>&1; then
    optool install -c load \
        -p "@executable_path/Frameworks/XbTweak.dylib" -t "$EXEC_PATH"
else
    echo "error: insert_dylib or optool is required." >&2
    echo "       insert_dylib: https://github.com/Tyilo/insert_dylib/releases" >&2
    exit 1
fi

if command -v ldid >/dev/null 2>&1; then
    echo "==> ad-hoc signing"
    SIGN_ARGS=(-S)
    if [ -n "$ENTITLEMENTS" ]; then
        [ -f "$ENTITLEMENTS" ] || { echo "error: $ENTITLEMENTS not found" >&2; exit 1; }
        SIGN_ARGS=(-S"$ENTITLEMENTS")
    fi
    ldid "${SIGN_ARGS[@]}" "$APP_DIR/Frameworks/XbTweak.dylib"
    ldid "${SIGN_ARGS[@]}" "$EXEC_PATH"
else
    echo "warning: ldid not found — sign the IPA before installing" >&2
fi

echo "==> writing $OUTPUT_IPA"
rm -f "$OUTPUT_IPA"
( cd "$WORK_DIR" && zip -qry "$OUTPUT_IPA" Payload )

echo "==> done: $OUTPUT_IPA"
