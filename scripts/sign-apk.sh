#!/usr/bin/env bash
set -euo pipefail
IN="${1:?input apk}"; OUT="${2:?output apk}"
: "${KS_FILE:?}" "${KS_PASS:?}" "${KEY_ALIAS:?}" "${KEY_PASS:?}"

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
APKSIGNER="$(ls "$SDK"/build-tools/*/apksigner | sort -V | tail -1)"
keepArgs=()
[ "${alignmentPreserved:-}" = "true" ] && keepArgs=(--alignment-preserved true)
echo "Using $APKSIGNER"

"$APKSIGNER" sign \
  --ks "$KS_FILE" --ks-key-alias "$KEY_ALIAS" \
  --ks-pass env:KS_PASS --key-pass env:KEY_PASS \
  --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true \
  "${keepArgs[@]}" \
  --out "$OUT" "$IN"

REPORT="$("$APKSIGNER" verify --verbose --print-certs "$OUT")"
echo "$REPORT" | grep -E "^Verifies|Verified using|Number of signers|certificate SHA-256"
for s in "v2 scheme (APK Signature Scheme v2)" "v3 scheme (APK Signature Scheme v3)"; do
  echo "$REPORT" | grep -qF "Verified using $s: true" || { echo "::error::missing signature: $s"; exit 1; }
done

GOT="$(echo "$REPORT" | grep -m1 'certificate SHA-256 digest' | awk '{print $NF}')"
WANT="$(keytool -list -v -keystore "$KS_FILE" -storepass "$KS_PASS" | grep -m1 'SHA256:' | awk '{print $NF}' | tr -d ':' | tr 'A-F' 'a-f')"
[ -n "$GOT" ] && [ "$GOT" = "$WANT" ] || { echo "::error::certificate mismatch ($GOT != $WANT)"; exit 1; }
echo "OK: signed with the expected key ($GOT)"
