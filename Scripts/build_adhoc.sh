#!/usr/bin/env bash
# Refine MVP — Ad-Hoc 自签名与本地部署
#
# 本脚本不申请、不使用付费 Apple Developer Program：
#   - 无 Developer ID
#   - 无 notarization（不要调用 notarytool / stapler / productsign）
#   - 无 App Sandbox、无 entitlements、无 Hardened Runtime 要求
#
# 签名身份是临时自签名 "-"。Gatekeeper 的 spctl --assess 失败是预期结果，
# 不是脚本错误。Bundle ID 必须保持 com.refine.mac，否则辅助功能授权会丢失。
#
# 用法：
#   ./Scripts/build_adhoc.sh /path/to/Refine.app
#   ./Scripts/build_adhoc.sh --build
#   ./Scripts/build_adhoc.sh --build --install
#   ./Scripts/build_adhoc.sh --install /path/to/Refine.app
#
# --build 需要仓库根目录已有 Refine.xcodeproj 与 scheme「Refine」。
# 构建时关闭代码签名（CODE_SIGNING_ALLOWED=NO），再由本脚本做 Ad-Hoc 签名。
# 产物目录：.build/derived（已在 .gitignore）。
#
# --install 复制到 ~/Applications/Refine.app，再次去掉隔离属性并重新 Ad-Hoc 签名。
# 不要安装到需要 sudo 的 /Applications。
#
# 部署后若从浏览器、AirDrop 或压缩包再次拷贝，隔离属性会回来，对那一份重新执行：
#   xattr -cr /path/to/Refine.app
#   codesign --force --deep -s - /path/to/Refine.app
#
# 首次打开被系统拦截时：访达中右键 Refine.app → 打开，
# 或到「系统设置 → 隐私与安全性」选择仍要打开。
# Ad-Hoc 签名的 cdhash 每次重编都会变，辅助功能权限可能需要重新授予。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEME="${SCHEME:-Refine}"
CONFIGURATION="${CONFIGURATION:-Release}"
DEST="${HOME}/Applications/Refine.app"

DO_BUILD=0
DO_INSTALL=0
APP_PATH=""

usage() {
  cat >&2 <<'EOF'
用法：
  ./Scripts/build_adhoc.sh /path/to/Refine.app
  ./Scripts/build_adhoc.sh --build
  ./Scripts/build_adhoc.sh --build --install
  ./Scripts/build_adhoc.sh --install /path/to/Refine.app

--build 需要仓库根目录已有 Refine.xcodeproj 与 scheme「Refine」。
--install 安装到 ~/Applications/Refine.app。
EOF
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) DO_BUILD=1 ;;
    --install) DO_INSTALL=1 ;;
    -h|--help) usage ;;
    --) shift; break ;;
    -*) echo "未知参数: $1" >&2; usage ;;
    *)
      if [[ -n "$APP_PATH" ]]; then
        echo "只能指定一个 .app 路径" >&2
        exit 2
      fi
      APP_PATH="$1"
      ;;
  esac
  shift
done

sign_and_unquarantine() {
  local target="$1"
  if [[ ! -e "$target" ]]; then
    echo "找不到要签名的包: $target" >&2
    exit 1
  fi
  # AGENTS.md 规定的 MVP 签名命令。不要加 --entitlements，不要加 --options runtime。
  codesign --force --deep -s - "$target"
  xattr -cr "$target"
  codesign --verify --deep --strict --verbose=2 "$target"
  echo "已 Ad-Hoc 签名并清除隔离属性: $target"
}

build_app() {
  local project="$ROOT/Refine.xcodeproj"
  if [[ ! -d "$project" ]]; then
    echo "找不到 $project。请先建立 Xcode 工程，或直接传入已构建的 Refine.app。" >&2
    exit 1
  fi
  local derived="$ROOT/.build/derived"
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
  local found=""
  local candidate
  for candidate in "$derived/Build/Products/$CONFIGURATION"/*.app; do
    if [[ -d "$candidate" ]]; then
      found="$candidate"
      break
    fi
  done
  if [[ -z "$found" ]]; then
    echo "xcodebuild 完成，但在 Build/Products/$CONFIGURATION 下没有找到 .app" >&2
    exit 1
  fi
  APP_PATH="$found"
}

if [[ "$DO_BUILD" -eq 1 ]]; then
  build_app
fi

if [[ -z "$APP_PATH" ]]; then
  echo "请传入 Refine.app 路径，或加上 --build。" >&2
  usage
fi

sign_and_unquarantine "$APP_PATH"

if [[ "$DO_INSTALL" -eq 1 ]]; then
  mkdir -p "${HOME}/Applications"
  rm -rf "$DEST"
  ditto "$APP_PATH" "$DEST"
  sign_and_unquarantine "$DEST"
  echo "已安装到 $DEST"
  echo "spctl 评估失败是正常的。本机第一次打开若被拦截，请在访达中右键该 App 并选择「打开」。"
fi
