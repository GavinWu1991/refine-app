#!/usr/bin/env bash
# Refine Local E2E Stable Code-Signing Certificate Setup
#
# Creates or checks a local self-signed Code Signing certificate in the current
# user's Login Keychain (~/Library/Keychains/login.keychain-db) ONLY for local
# E2E builds (Scripts/build_e2e_signed.sh).
#
# Never modifies regular MVP packaging (Scripts/build_adhoc.sh).
# Never touches API key items (com.refine.mac.apikey).
# Never stores private keys or .p12 files inside the repository.
#
# Exit codes:
#   0  Valid stable signing certificate ready
#   10 Certificate missing or missing private key
#   11 Certificate expired or not trusted for code signing

set -euo pipefail

CERT_NAME="Refine Local E2E Signing"
CHECK_ONLY=0
VALIDITY_DAYS=365
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

usage() {
  cat >&2 <<'EOF'
用法：
  ./Scripts/setup_e2e_cert.sh [--name <CN>] [--check-only] [--validity-days <N>]

说明：
  仅在当前用户登录钥匙串中检查或创建 E2E 专用代码签名证书（默认 CN: "Refine Local E2E Signing"）。
  不影响 Scripts/build_adhoc.sh 常规 MVP 无证书打包流程，也不触碰 com.refine.mac.apikey。
EOF
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name)
      [[ $# -ge 2 ]] || usage
      CERT_NAME="$2"
      shift 2
      ;;
    --check-only)
      CHECK_ONLY=1
      shift
      ;;
    --validity-days)
      [[ $# -ge 2 ]] || usage
      VALIDITY_DAYS="$2"
      shift 2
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

print_cert_metadata() {
  local pem_data="$1"
  local sha1 not_after_raw not_after_iso
  sha1=$(printf '%s' "$pem_data" | openssl x509 -noout -fingerprint -sha1 | sed 's/.*=//;s/://g' | tr '[:lower:]' '[:upper:]')
  not_after_raw=$(printf '%s' "$pem_data" | openssl x509 -noout -enddate | sed 's/^notAfter=//')
  not_after_iso=$(python3 - "$not_after_raw" <<'PY'
import datetime, sys
raw = sys.argv[1].strip()
dt = datetime.datetime.strptime(raw, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=datetime.timezone.utc)
print(dt.strftime("%Y-%m-%dT%H:%M:%SZ"))
PY
)
  echo "E2E_CERT_NAME=$CERT_NAME"
  echo "E2E_CERT_KEYCHAIN=$KEYCHAIN"
  echo "E2E_CERT_SHA1=$sha1"
  echo "E2E_CERT_VALID_UNTIL=$not_after_iso"
}

check_existing_cert() {
  if [[ ! -f "$KEYCHAIN" ]]; then
    echo "找不到登录钥匙串: $KEYCHAIN" >&2
    return 10
  fi

  local pem_data
  if ! pem_data=$(security find-certificate -c "$CERT_NAME" -p "$KEYCHAIN" 2>/dev/null) || [[ -z "$pem_data" ]]; then
    return 10
  fi

  if ! printf '%s' "$pem_data" | openssl x509 -noout -checkend 0 >/dev/null 2>&1; then
    echo "证书 '$CERT_NAME' 已过期。" >&2
    print_cert_metadata "$pem_data" >&2
    return 11
  fi

  local identities
  identities=$(security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null || true)
  if ! printf '%s\n' "$identities" | grep -F "\"$CERT_NAME\"" >/dev/null 2>&1; then
    # Check if identity exists without trust (-p codesigning without -v).
    local all_identities
    all_identities=$(security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null || true)
    if ! printf '%s\n' "$all_identities" | grep -F "\"$CERT_NAME\"" >/dev/null 2>&1; then
      echo "找到证书 '$CERT_NAME'，但在登录钥匙串中缺少可用私钥。" >&2
      return 10
    fi
    echo "证书 '$CERT_NAME' 存在且含私钥，但尚未被系统信任用于代码签名。" >&2
    echo "请在「钥匙串访问」中打开登录钥匙串 -> '$CERT_NAME' -> 信任 -> 将「代码签名」设为「始终信任」，" >&2
    echo "或重新运行不带 --check-only 的 ./Scripts/setup_e2e_cert.sh。" >&2
    print_cert_metadata "$pem_data" >&2
    return 11
  fi

  print_cert_metadata "$pem_data"
  return 0
}

if check_existing_cert; then
  exit 0
else
  status=$?
fi

if [[ "$CHECK_ONLY" -eq 1 ]]; then
  if [[ "$status" -eq 10 ]]; then
    echo "未找到可用的 E2E 稳定签名证书 '$CERT_NAME'。请先运行 ./Scripts/setup_e2e_cert.sh" >&2
  fi
  exit "$status"
fi

# If cert exists with private key but is untrusted, only guide/apply trust instead of regenerating.
if [[ "$status" -eq 11 ]]; then
  existing_pem=$(security find-certificate -c "$CERT_NAME" -p "$KEYCHAIN" 2>/dev/null || true)
  if [[ -n "$existing_pem" ]] && printf '%s' "$existing_pem" | openssl x509 -noout -checkend 0 >/dev/null 2>&1; then
    tmp_trust_dir=$(mktemp -d "${TMPDIR:-/tmp}/refine-e2e-cert-XXXXXX")
    trap 'rm -rf "$tmp_trust_dir"' EXIT
    printf '%s' "$existing_pem" > "$tmp_trust_dir/cert.pem"
    echo "正在将已有证书 '$CERT_NAME' 设为登录钥匙串代码签名受信任（系统可能弹出授权提示）..." >&2
    security add-trusted-cert -d -r trustRoot -p codeSign -k "$KEYCHAIN" "$tmp_trust_dir/cert.pem"
    check_existing_cert
    exit $?
  fi
  echo "现有证书 '$CERT_NAME' 已过期。请在「钥匙串访问」中删除旧证书后重新运行本脚本。" >&2
  exit 11
fi

TMP_CERT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/refine-e2e-cert-XXXXXX")
trap 'rm -rf "$TMP_CERT_DIR"' EXIT

OPENSSL_CFG="$TMP_CERT_DIR/codesign.cnf"
KEY_PATH="$TMP_CERT_DIR/key.pem"
CERT_PATH="$TMP_CERT_DIR/cert.pem"
P12_PATH="$TMP_CERT_DIR/cert.p12"
P12_PASS=$(openssl rand -hex 24)

cat > "$OPENSSL_CFG" <<EOF
[req]
distinguished_name = req_distinguished_name
x509_extensions = v3_codesign
prompt = no

[req_distinguished_name]
CN = ${CERT_NAME}

[v3_codesign]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "正在创建 E2E 专用自建代码签名证书 '$CERT_NAME'（有效期 ${VALIDITY_DAYS} 天）..." >&2
openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$KEY_PATH" \
  -out "$CERT_PATH" \
  -days "$VALIDITY_DAYS" \
  -config "$OPENSSL_CFG" >/dev/null 2>&1

openssl pkcs12 -export \
  -inkey "$KEY_PATH" \
  -in "$CERT_PATH" \
  -out "$P12_PATH" \
  -passout "pass:${P12_PASS}" >/dev/null 2>&1

security import "$P12_PATH" \
  -k "$KEYCHAIN" \
  -P "$P12_PASS" \
  -T /usr/bin/codesign \
  -T /usr/bin/security >/dev/null

echo "正在为 '$CERT_NAME' 设置代码签名信任（系统可能弹出一次确认框）..." >&2
if ! security add-trusted-cert -d -r trustRoot -p codeSign -k "$KEYCHAIN" "$CERT_PATH"; then
  echo "无法自动完成证书信任设置。" >&2
  echo "请在「钥匙串访问」→「登录」中双击 '$CERT_NAME'，展开「信任」，将「代码签名」设为「始终信任」。" >&2
  exit 11
fi

check_existing_cert
echo "E2E 稳定签名证书已就绪。" >&2
