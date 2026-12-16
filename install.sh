#!/usr/bin/env bash
set -euo pipefail

# CI 上传时会替换为 vars.PUBLIC_DL_HOST；默认指向 https://refine.gavwu.top，本地执行时可通过环境变量覆写
PUBLIC_DL_HOST="${PUBLIC_DL_HOST:-https://refine.gavwu.top}"
if [[ "$PUBLIC_DL_HOST" == "https://refine.gavwu.top" || -z "$PUBLIC_DL_HOST" ]]; then
  PUBLIC_DL_HOST="https://refine.gavwu.top"
fi
PUBLIC_DL_HOST="${PUBLIC_DL_HOST%/}"
MANIFEST_URL="${PUBLIC_DL_HOST}/latest.json"

APP_NAME="Refine.app"
USER_APPS="${HOME}/Applications"
SYSTEM_APPS="/Applications"
if [[ ! -d "${USER_APPS}/${APP_NAME}" && -d "${SYSTEM_APPS}/${APP_NAME}" ]]; then
  INSTALL_DIR="$SYSTEM_APPS"
else
  INSTALL_DIR="$USER_APPS"
  mkdir -p "$INSTALL_DIR"
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

json_field() {
  local json="$1"
  local key="$2"
  printf '%s' "$json" | plutil -extract "$key" raw -o - - 2>/dev/null || true
}

echo "🔍 正在获取 Refine 最新版本清单..."
MANIFEST=$(curl -fsSL "$MANIFEST_URL")

VERSION=$(json_field "$MANIFEST" "version")
DOWNLOAD_URL=$(json_field "$MANIFEST" "downloadUrl")
EXPECTED_SHA=$(json_field "$MANIFEST" "sha256")

if [[ -z "$DOWNLOAD_URL" || -z "$VERSION" ]]; then
  echo "❌ 无法解析最新安装包清单，请稍后重试。" >&2
  exit 1
fi

echo "⬇️ 正在下载 Refine v${VERSION}..."
curl -fL --progress-bar "$DOWNLOAD_URL" -o "$TMP_DIR/Refine.zip"

if [[ -n "$EXPECTED_SHA" ]]; then
  ACTUAL_SHA=$(shasum -a 256 "$TMP_DIR/Refine.zip" | awk '{print $1}')
  if [[ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]]; then
    echo "❌ SHA256 校验失败（预期: $EXPECTED_SHA，实际: $ACTUAL_SHA），安装已中止。" >&2
    exit 1
  fi
fi

echo "📦 正在解压并安装至 ${INSTALL_DIR}/${APP_NAME}..."
ditto -x -k "$TMP_DIR/Refine.zip" "$TMP_DIR/unpacked"
if [[ ! -d "$TMP_DIR/unpacked/$APP_NAME" ]]; then
  echo "❌ 压缩包内未找到 ${APP_NAME}，安装已中止。" >&2
  exit 1
fi

if pgrep -x "Refine" >/dev/null 2>&1; then
  osascript -e 'quit app "Refine"' 2>/dev/null || true
  for _ in {1..10}; do
    pgrep -x "Refine" >/dev/null 2>&1 || break
    sleep 0.5
  done
  if pgrep -x "Refine" >/dev/null 2>&1; then
    echo "❌ Refine 仍在运行，请先手动退出后再执行升级。" >&2
    exit 1
  fi
fi

TARGET_APP="${INSTALL_DIR}/${APP_NAME}"
BACKUP_APP="${TMP_DIR}/${APP_NAME}.bak"
if [[ -d "$TARGET_APP" ]]; then
  mv "$TARGET_APP" "$BACKUP_APP"
fi

if ! mv "$TMP_DIR/unpacked/$APP_NAME" "$TARGET_APP"; then
  if [[ -d "$BACKUP_APP" ]]; then
    mv "$BACKUP_APP" "$TARGET_APP" || true
  fi
  echo "❌ 写入 ${TARGET_APP} 失败，已保留原版本。" >&2
  exit 1
fi

# 移除 macOS Gatekeeper 隔离属性，确保 Ad-Hoc 签名版本可直接运行
xattr -cr "$TARGET_APP"

open "$TARGET_APP"
echo "✅ Refine v${VERSION} 已成功安装至 ${TARGET_APP}！"
echo "💡 提示：Ad-Hoc 重编后 cdhash 会变化，如快捷键取词未生效，请前往「系统设置 → 隐私与安全性 → 辅助功能」移除旧项并重新勾选 Refine。"
