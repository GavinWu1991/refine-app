#!/usr/bin/env bash
set -euo pipefail

EXPECT_DELTA=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --expect-delta)
      EXPECT_DELTA="$2"
      shift 2
      ;;
    *)
      echo "Usage: $0 [--expect-delta 1|0]" >&2
      exit 2
      ;;
  esac
done

DB_PATH="$HOME/Library/Application Support/com.refine.mac/refine.sqlite"

read -r PNG_HASH RTF_HASH < <(python3 - <<'PY'
import AppKit, hashlib

png = bytes([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
])
rtf = br"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0\fs24 Refine Manual E2E}"

pb = AppKit.NSPasteboard.generalPasteboard()
pb.clearContents()
item = AppKit.NSPasteboardItem.alloc().init()
item.setData_forType_(png, AppKit.NSPasteboardTypePNG)
item.setData_forType_(rtf, AppKit.NSPasteboardTypeRTF)
pb.writeObjects_([item])

print(hashlib.sha256(png).hexdigest(), hashlib.sha256(rtf).hexdigest())
PY
)

if [[ -f "$DB_PATH" ]]; then
  BEFORE_COUNT=$(sqlite3 "$DB_PATH" "SELECT COUNT(*) FROM polish_records WHERE deleted_at IS NULL;")
else
  BEFORE_COUNT=0
fi

echo "Baseline ready:"
echo "  PNG SHA-256 : $PNG_HASH"
echo "  RTF SHA-256 : $RTF_HASH"
echo "  DB records  : $BEFORE_COUNT (expected delta: $EXPECT_DELTA)"
echo ""
read -r -p "Perform your manual Teams / visual polish test now, then press Enter to verify..."

read -r AFTER_PNG_HASH AFTER_RTF_HASH < <(python3 - <<'PY'
import AppKit, hashlib

pb = AppKit.NSPasteboard.generalPasteboard()
png = pb.dataForType_(AppKit.NSPasteboardTypePNG)
rtf = pb.dataForType_(AppKit.NSPasteboardTypeRTF)
print(
    hashlib.sha256(bytes(png)).hexdigest() if png else "MISSING",
    hashlib.sha256(bytes(rtf)).hexdigest() if rtf else "MISSING",
)
PY
)

if [[ -f "$DB_PATH" ]]; then
  AFTER_COUNT=$(sqlite3 "$DB_PATH" "SELECT COUNT(*) FROM polish_records WHERE deleted_at IS NULL;")
else
  AFTER_COUNT=0
fi
DELTA=$((AFTER_COUNT - BEFORE_COUNT))

echo "Verification results:"
echo "  PNG hash match : $([[ "$PNG_HASH" == "$AFTER_PNG_HASH" ]] && echo PASS || echo FAIL)"
echo "  RTF hash match : $([[ "$RTF_HASH" == "$AFTER_RTF_HASH" ]] && echo PASS || echo FAIL)"
echo "  DB delta       : $DELTA (expected $EXPECT_DELTA)"

if [[ "$PNG_HASH" != "$AFTER_PNG_HASH" || "$RTF_HASH" != "$AFTER_RTF_HASH" || "$DELTA" -ne "$EXPECT_DELTA" ]]; then
  echo "Manual E2E verification FAILED" >&2
  exit 1
fi

echo "Manual E2E verification PASSED"
