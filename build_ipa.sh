#!/usr/bin/env bash
# =============================================================================
# 泥土启动器（DirtTownLauncher）Mac 一键构建脚本
#
# 用法：
#   ./build_ipa.sh              等同 unsigned：免账号编译未签名 IPA（给 SideStore/AltStore/TrollStore）
#   ./build_ipa.sh gen          只生成 Xcode 工程
#   ./build_ipa.sh open         生成工程并用 Xcode 打开（推荐第一次用：登录 Apple ID 后 Run 到手机）
#   ./build_ipa.sh install <TeamID> [设备UDID]
#                               自动签名编译并安装到已连接的 iPhone/iPad
#
# 仅能在 macOS + Xcode 环境运行。
# =============================================================================
set -euo pipefail

APP_NAME="DirtTownLauncher"
SCHEME="DirtTownLauncher"
VERSION="0.4.0"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DERIVED="$BUILD_DIR/DerivedData"

c_reset="\033[0m"; c_blue="\033[1;34m"; c_green="\033[1;32m"; c_red="\033[1;31m"; c_yellow="\033[1;33m"
# 日志统一走 stderr，保证命令替换 $(build_app) 只捕获最终 .app 路径
info() { echo -e "${c_blue}[信息]${c_reset} $*" >&2; }
ok()   { echo -e "${c_green}[完成]${c_reset} $*" >&2; }
warn() { echo -e "${c_yellow}[注意]${c_reset} $*" >&2; }
die()  { echo -e "${c_red}[错误]${c_reset} $*" >&2; exit 1; }

require_mac() {
  [[ "$(uname -s)" == "Darwin" ]] || die "此脚本必须在 Mac（macOS）上运行，当前是 $(uname -s)。xcodebuild 不存在于 Linux/Windows。"
  if ! command -v xcodebuild >/dev/null 2>&1; then
    die "未找到 xcodebuild。请先从 Mac App Store 安装 Xcode，首次打开完成组件安装，再执行：xcode-select --install"
  fi
}

ensure_xcodegen() {
  if ! command -v xcodegen >/dev/null 2>&1; then
    info "未检测到 XcodeGen，准备安装……"
    if command -v brew >/dev/null 2>&1; then
      brew install xcodegen
    else
      die "未找到 Homebrew，无法自动安装 XcodeGen。
请二选一：
  1) 先安装 Homebrew：https://brew.sh ，然后重新运行本脚本；
  2) 手动安装 XcodeGen：brew install xcodegen 或从 https://github.com/yonaskolb/XcodeGen/releases 下载。"
    fi
  fi
}

gen_project() {
  require_mac
  ensure_xcodegen
  cd "$ROOT_DIR"
  xcodegen generate
  ok "已生成 $APP_NAME.xcodeproj"
}

build_app() {
  local config="$1"        # Debug / Release
  local destination="$2"  # generic/platform=iOS 或 id=xxxx
  local team="${3:-}"      # 空=不签名
  local sign_args=()

  rm -rf "$DERIVED"
  if [[ -z "$team" ]]; then
    sign_args=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")
  else
    sign_args=(-allowProvisioningUpdates "DEVELOPMENT_TEAM=$team" CODE_SIGN_STYLE=Automatic)
  fi

  info "开始编译 (${config} / ${destination}) ..."
  mkdir -p "$BUILD_DIR"
  local log="$BUILD_DIR/xcodebuild-${config}.log"
  # 兼容 macOS 自带 bash 3.2 的空数组展开写法；日志写入文件，避免污染命令替换的 stdout
  if ! xcodebuild \
    -project "$ROOT_DIR/$APP_NAME.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration "$config" \
    -destination "$destination" \
    -derivedDataPath "$DERIVED" \
    ${sign_args[@]+"${sign_args[@]}"} \
    build > "$log" 2>&1; then
    cat "$log" >&2
    die "xcodebuild 编译失败（退出码非 0），详见上方日志"
  fi
  cat "$log" >&2
  if grep -q '\*\* BUILD FAILED \*\*' "$log"; then
    die "xcodebuild 报告 BUILD FAILED，已中止打包"
  fi

  local products_dir="$DERIVED/Build/Products/${config}-iphoneos"
  local app_path
  app_path="$(find "$products_dir" -maxdepth 1 -name "$APP_NAME.app" -type d 2>/dev/null | head -n 1 || true)"
  [[ -n "$app_path" && -d "$app_path" ]] || die "编译结束但未在 $products_dir 找到 $APP_NAME.app"
  [[ -f "$app_path/$APP_NAME" ]] || die "编译产物缺少可执行文件 $app_path/$APP_NAME，拒绝生成空 IPA"
  echo "$app_path"
}

cmd_unsigned() {
  gen_project
  local app_path
  app_path="$(build_app Release "generic/platform=iOS" "")"

  rm -rf "$BUILD_DIR/Payload"
  mkdir -p "$BUILD_DIR/Payload"
  cp -R "$app_path" "$BUILD_DIR/Payload/"

  local ipa="$BUILD_DIR/$APP_NAME-$VERSION-unsigned.ipa"
  rm -f "$ipa"
  ( cd "$BUILD_DIR" && zip -qry "$(basename "$ipa")" Payload )
  rm -rf "$BUILD_DIR/Payload"

  ok "未签名 IPA 已生成：$ipa"
  cat <<'TIP'

安装方式（任选其一）：
  1. SideStore / AltStore：在手机端用“安装 IPA”选择该文件，用自己的 Apple ID 签名；
     免费 Apple ID 签名 7 天有效，SideStore 可在同一 Wi-Fi 下自动重签。
  2. TrollStore（仅支持的 iOS 版本/设备）：把 IPA 分享到 TrollStore 永久安装。
  3. 有付费开发者账号：运行 ./build_ipa.sh open，在 Xcode 中 Product > Archive 导出正式包。
TIP
}

cmd_open() {
  gen_project
  info "用 Xcode 打开工程……"
  open "$ROOT_DIR/$APP_NAME.xcodeproj"
  cat <<'TIP'

Xcode 中的操作（免费 Apple ID 即可）：
  1. 左侧点最顶部蓝色 DirtTownLauncher 项目 → Target「DirtTownLauncher」→ Signing & Capabilities；
  2. Team 选 Add Account… 登录 Apple ID，再选你的 Personal Team；
  3. 若提示 Bundle Identifier 冲突，把 com.doubao.dirttownlauncher 改成唯一值，例如 com.你的名字.dirttown；
  4. iPhone/iPad 数据线连接 Mac、解锁并点“信任此电脑”，顶部设备选择你的真机，按 ▶（Cmd+R）；
  5. 手机上：设置 → 通用 → VPN与设备管理 → 信任你的 Apple ID 描述文件；
     iOS 16+ 还需：设置 → 隐私与安全性 → 开发者模式 → 打开并重启。
TIP
}

cmd_install() {
  local team="${1:-}"
  local udid="${2:-}"
  [[ -n "$team" ]] || die "用法：./build_ipa.sh install <TeamID> [设备UDID]
TeamID 查看：https://developer.apple.com/account → Membership details（免费账号在 Xcode 登录后也会生成 Team）。
设备 UDID 可不填；多台设备时用：xcrun devicectl list devices 查看。"

  gen_project
  local dest="generic/platform=iOS"
  [[ -n "$udid" ]] && dest="id=$udid"

  local app_path
  app_path="$(build_app Debug "$dest" "$team")"
  ok "已签名编译：$app_path"

  if [[ -n "$udid" ]]; then
    info "安装到设备 $udid ……"
    xcrun devicectl device install app --device "$udid" "$app_path" \
      && ok "安装完成。首次打开前记得在“设置→通用→VPN与设备管理”信任开发者。" \
      || warn "自动安装失败，请把手机连接并解锁后重试，或改用 ./build_ipa.sh open 在 Xcode 里 Run。"
  else
    warn "未指定设备 UDID，已完成签名编译。连接唯一一台真机后可执行："
    echo "    xcrun devicectl list devices"
    echo "    ./build_ipa.sh install $team <UDID>"
    echo "或直接运行 ./build_ipa.sh open 用 Xcode 安装。"
  fi
}

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
}

main() {
  local cmd="${1:-unsigned}"
  case "$cmd" in
    unsigned|ipa) cmd_unsigned ;;
    gen)          gen_project ;;
    open|xcode)   cmd_open ;;
    install)      shift; cmd_install "$@" ;;
    -h|--help|help) usage ;;
    *) die "未知命令: ${cmd}; 运行 ./build_ipa.sh --help 查看用法。" ;;
  esac
}

main "$@"
