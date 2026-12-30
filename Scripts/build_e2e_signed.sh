#!/usr/bin/env bash
# Refine Local E2E Stable-Signed Build Script
#
# Builds Refine.app into an isolated directory (.build/e2e-signed/Refine.app)
# and signs it with the local self-created stable certificate from
# Scripts/setup_e2e_cert.sh so macOS TCC Accessibility grants survive rebuilds.
#
# Strictly isolated from Scripts/build_adhoc.sh (regular MVP packaging):
#   - Never modifies Scripts/build_adhoc.sh or .build/derived
#   - Keeps ENABLE_APP_SANDBOX=NO, ENABLE_HARDENED_RUNTIME=NO, zero entitlements
#   - Never calls notarytool / stapler / Developer ID
#   - NEVER silently falls back to ad-hoc "-s -" if the stable certificate is missing
#
# Exit codes:
#   0  Build, signing, and DR stability verification succeeded
#   10 Stable signing certificate missing or missing private key
#   11 Certificate expired or untrusted
#   12 Signature or Designated Requirement stability check failed

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEME="${SCHEME:-Refine}"
CONFIGURATION="Release"
IDENTITY="Refine Local E2E Signing"
OUTPUT_APP="${ROOT}/.build/e2e-signed/Refine.app"
SKIP_BUILD=0
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

usage() {
  cat >&2 <<'EOF'
用法：
  ./Scripts/build_e2e_signed.sh [--identity <CN>] [--configuration <Debug|Release>] [--skip-build] [--output <path>]

说明：
  使用本机自建稳定代码签名证书构建并签名 E2E 专用 Refine.app（默认输出 .build/e2e-signed/Refine.app）。
  证书缺失或不可用时立即报错退出，严禁回退至匿名自签名 "-s -"。
EOF
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --identity)
      [[ $# -ge 2 ]] || usage
      IDENTITY="$2"
      shift 2
      ;;
    --configuration)
      [[ $# -ge 2 ]] || usage
      CONFIGURATION="$2"
      shift 2
      ;;
    --output)
      [[ $# -ge 2 ]] || usage
      OUTPUT_APP="$2"
      shift 2
      ;;
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "未知参数: $1" >&2
      usage
      ;;
  esac
done

if [[ "$CONFIGURATION" != "Debug" && "$CONFIGURATION" != "Release" ]]; then
  echo "无效的 --configuration: ${CONFIGURATION}（仅支持 Debug 或 Release）" >&2
  exit 2
fi

# Step 1: Strictly verify stable certificate exists, is valid, and is trusted.
# Never fall back to ad-hoc "-s -".
CERT_META=""
rc=0
CERT_META=$("$ROOT/Scripts/setup_e2e_cert.sh" --name "$IDENTITY" --check-only) || rc=$?
if [[ "$rc" -ne 0 ]]; then
  echo "E2E 稳定签名构建已阻断：签名身份 '${IDENTITY}' 不可用（退出码 ${rc}）。" >&2
  echo "请先运行：./Scripts/setup_e2e_cert.sh --name \"$IDENTITY\"" >&2
  exit "$rc"
fi

CERT_SHA1=$(printf '%s\n' "$CERT_META" | awk -F= '/^E2E_CERT_SHA1=/{print $2}')
CERT_VALID_UNTIL=$(printf '%s\n' "$CERT_META" | awk -F= '/^E2E_CERT_VALID_UNTIL=/{print $2}')

# Step 2: Build Refine.app into isolated E2E derived data (unless --skip-build).
if [[ "$SKIP_BUILD" -eq 0 ]]; then
  project="$ROOT/Refine.xcodeproj"
  if [[ ! -d "$project" ]]; then
    echo "找不到 ${project}。" >&2
    exit 1
  fi
  derived="$ROOT/.build/e2e-derived"
  xcodebuild \
    -project "$project" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "platform=macOS" \
    -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="-" \
    ENABLE_APP_SANDBOX=NO \
    ENABLE_HARDENED_RUNTIME=NO

  found=""
  for candidate in "$derived/Build/Products/$CONFIGURATION"/*.app; do
    if [[ -d "$candidate" ]]; then
      found="$candidate"
      break
    fi
  done
  if [[ -z "$found" ]]; then
    echo "xcodebuild 完成，但在 $derived/Build/Products/$CONFIGURATION 下没有找到 .app" >&2
    exit 1
  fi

  mkdir -p "$(dirname "$OUTPUT_APP")"
  rm -rf "$OUTPUT_APP"
  ditto "$found" "$OUTPUT_APP"
fi

if [[ ! -d "$OUTPUT_APP" ]]; then
  echo "找不到待签名的 E2E 包: ${OUTPUT_APP}（请去掉 --skip-build 或先完成构建）" >&2
  exit 12
fi

# Verify Bundle ID remains com.refine.mac so TCC identity is preserved.
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$OUTPUT_APP/Contents/Info.plist" 2>/dev/null || true)
if [[ "$BUNDLE_ID" != "com.refine.mac" ]]; then
  echo "Bundle ID 异常（期望 com.refine.mac，实际 '$BUNDLE_ID'），已中止以避免 TCC 身份错乱。" >&2
  exit 12
fi

# Step 3: Sign with stable local certificate (no entitlements, no hardened runtime, no notarization).
if ! codesign --force --deep --keychain "$KEYCHAIN" --sign "$IDENTITY" "$OUTPUT_APP"; then
  echo "codesign 使用稳定证书 '$IDENTITY' 签名失败。" >&2
  exit 12
fi

xattr -cr "$OUTPUT_APP"

if ! codesign --verify --deep --strict --verbose=2 "$OUTPUT_APP"; then
  echo "codesign 严格校验失败: $OUTPUT_APP" >&2
  exit 12
fi

# Step 4: Ensure Designated Requirement anchors to certificate, not ephemeral cdhash-only.
DR_RAW=$(codesign --display --requirements - "$OUTPUT_APP" 2>&1 || true)
DR_LINE=$(printf '%s\n' "$DR_RAW" | grep -E '^(# )?designated => ' | head -n 1 || true)
if [[ -z "$DR_LINE" ]]; then
  echo "无法提取 Designated Requirement：$DR_RAW" >&2
  exit 12
fi

if [[ "$DR_LINE" == *"cdhash H\""* && "$DR_LINE" != *"certificate leaf"* ]]; then
  echo "Designated Requirement 仍退化为纯 cdhash 绑定（重编会丢 TCC）：$DR_LINE" >&2
  exit 12
fi

if [[ "$DR_LINE" != *"certificate leaf"* && "$DR_LINE" != *"certificate root"* && "$DR_LINE" != *"anchor apple"* ]]; then
  echo "Designated Requirement 未包含稳定证书锚定：$DR_LINE" >&2
  exit 12
fi

echo "E2E_APP_PATH=$OUTPUT_APP"
echo "E2E_BUNDLE_ID=$BUNDLE_ID"
echo "E2E_CERT_NAME=$IDENTITY"
echo "E2E_CERT_SHA1=$CERT_SHA1"
echo "E2E_CERT_VALID_UNTIL=$CERT_VALID_UNTIL"
echo "E2E_DR=$DR_LINE"
