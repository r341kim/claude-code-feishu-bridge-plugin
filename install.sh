#!/usr/bin/env bash
#
# Claude Code Feishu Bridge - 自动化安装脚本
#
# 用法:
#   curl -fsSL <raw-url>/install.sh | bash
#   或
#   bash install.sh
#
set -euo pipefail

# ======================== 颜色与工具函数 ========================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
RESET='\033[0m'

info()    { echo -e "${BLUE}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
step()    { echo -e "\n${BOLD}${CYAN}[$1]${RESET} ${BOLD}$2${RESET}"; }

confirm() {
  local prompt="${1:-是否继续？}"
  local default="${2:-Y}"
  local suffix
  if [[ "$default" == "Y" ]]; then
    suffix="[Y/n]"
  else
    suffix="[y/N]"
  fi
  echo -en "  ${prompt} ${suffix} "
  read -r answer
  answer="${answer:-$default}"
  [[ "$answer" =~ ^[Yy] ]]
}

prompt_input() {
  local varname="$1"
  local prompt="$2"
  local default="${3:-}"
  local is_secret="${4:-false}"
  local display_default=""
  if [[ -n "$default" ]]; then
    display_default=" (${default})"
  fi
  if [[ "$is_secret" == "true" ]]; then
    echo -en "  ${prompt}${display_default}: "
    read -rs "$varname"
    echo
  else
    echo -en "  ${prompt}${display_default}: "
    read -r "$varname"
  fi
  if [[ -z "${!varname}" && -n "$default" ]]; then
    eval "$varname=\"\$default\""
  fi
}

# ======================== 全局变量 ========================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRIDGE_DIR=""
FORCE=false

# ======================== 解析参数 ========================

usage() {
  cat <<EOF
${BOLD}用法:${RESET}
  bash install.sh [选项]

${BOLD}选项:${RESET}
  -d, --dir <路径>     安装目录 (默认: ~/claude-code-feishu-bridge-plugin)
  -f, --force          跳过所有交互确认，使用默认值或环境变量
  -h, --help           显示帮助信息

${BOLD}环境变量 (配合 --force 使用):${RESET}
  FEISHU_APP_ID          飞书 App ID
  FEISHU_APP_SECRET      飞书 App Secret
  FEISHU_ALLOWED_USERS   允许的用户 open_id (逗号分隔)
  FEISHU_DOMAIN          Feishu 或 LarkSuite (默认: Feishu)
  FEISHU_IMAGE_DIR       资源下载目录 (默认: /tmp/feishu-images)
EOF
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--dir)   BRIDGE_DIR="$2"; shift 2 ;;
    -f|--force) FORCE=true; shift ;;
    -h|--help)  usage ;;
    *)          error "未知参数: $1"; usage ;;
  esac
done

BRIDGE_DIR="${BRIDGE_DIR:-$HOME/claude-code-feishu-bridge-plugin}"

# ======================== 前置检查 ========================

check_os() {
  case "$(uname -s)" in
    Linux|Darwin) return 0 ;;
    *) error "不支持的操作系统: $(uname -s)。仅支持 Linux 和 macOS。"; exit 1 ;;
  esac
}

check_command() {
  command -v "$1" &>/dev/null
}

# ======================== 步骤 1: 欢迎 ========================

print_banner() {
  echo -e ""
  echo -e "${BOLD}${CYAN}╔══════════════════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}${CYAN}║${RESET}  ${BOLD}Claude Code Feishu Bridge - 安装向导${RESET}          ${BOLD}${CYAN}║${RESET}"
  echo -e "${BOLD}${CYAN}╚══════════════════════════════════════════════════╝${RESET}"
  echo -e ""
  echo -e "  此脚本将完成以下操作:"
  echo -e ""
  echo -e "  ${GREEN}1.${RESET} 检查并安装 Bun 运行时"
  echo -e "  ${GREEN}2.${RESET} 安装项目依赖"
  echo -e "  ${GREEN}3.${RESET} 配置飞书应用凭证 (.env)"
  echo -e "  ${GREEN}4.${RESET} 注册 MCP 服务器到 Claude Code"
  echo -e "  ${GREEN}5.${RESET} 提供启动命令和使用提示"
  echo -e ""
}

# ======================== 步骤 2: 安装 Bun ========================

install_bun() {
  step "1/5" "检查 Bun 运行时"

  if check_command bun; then
    local bun_ver
    bun_ver="$(bun --version 2>/dev/null || echo unknown)"
    success "Bun 已安装: v${bun_ver}"
    return 0
  fi

  if [[ "$FORCE" == true ]]; then
    info "Bun 未安装，自动安装中..."
  elif confirm "Bun 未安装。是否现在安装？" "Y"; then
    :
  else
    error "Bun 是必需的运行时。请手动安装: https://bun.sh/"
    exit 1
  fi

  info "正在安装 Bun..."
  if check_command curl; then
    curl -fsSL https://bun.sh/install | bash
  elif check_command wget; then
    wget -qO- https://bun.sh/install | bash
  else
    error "需要 curl 或 wget 来安装 Bun"
    exit 1
  fi

  # 加载到当前 shell
  export BUN_INSTALL="${BUN_INSTALL:-$HOME/.bun}"
  export PATH="$BUN_INSTALL/bin:$PATH"

  if check_command bun; then
    success "Bun 安装成功: $(bun --version)"
  else
    error "Bun 安装可能失败。请重新打开终端后重试。"
    exit 1
  fi
}

# ======================== 步骤 3: 安装项目 ========================

install_project() {
  step "2/5" "安装项目依赖"

  # 判断是否从项目目录内运行
  if [[ -f "$SCRIPT_DIR/channel-server.ts" && -f "$SCRIPT_DIR/package.json" ]]; then
    BRIDGE_DIR="$SCRIPT_DIR"
    info "检测到当前目录即为项目目录"
  else
    error "未找到项目文件。请确保在项目根目录运行此脚本，或先 clone 项目。"
    echo -e ""
    echo -e "  ${DIM}git clone <repo-url> ${BRIDGE_DIR}${RESET}"
    echo -e "  ${DIM}cd ${BRIDGE_DIR}${RESET}"
    echo -e "  ${DIM}bash install.sh${RESET}"
    exit 1
  fi

  cd "$BRIDGE_DIR"

  # 检查是否已安装依赖
  if [[ -d "node_modules" && -f "bun.lock" ]]; then
    success "依赖已安装"
  else
    info "正在安装依赖 (bun install)..."
    bun install
    success "依赖安装完成"
  fi
}

# ======================== 步骤 4: 配置 .env ========================

configure_env() {
  step "3/5" "配置飞书应用凭证"

  local env_file="$BRIDGE_DIR/.env"

  # 如果 .env 已存在
  if [[ -f "$env_file" ]]; then
    if [[ "$FORCE" == true ]]; then
      info "检测到已有 .env 文件，使用 --force 模式更新"
    else
      if confirm "已存在 .env 文件，是否重新配置？" "N"; then
        :
      else
        success "保留现有 .env 配置"
        return 0
      fi
    fi
  fi

  # 获取配置值
  local app_id="${FEISHU_APP_ID:-}"
  local app_secret="${FEISHU_APP_SECRET:-}"
  local allowed_users="${FEISHU_ALLOWED_USERS:-}"
  local domain="${FEISHU_DOMAIN:-Feishu}"
  local image_dir="${FEISHU_IMAGE_DIR:-/tmp/feishu-images}"

  if [[ "$FORCE" != true ]]; then
    echo -e ""
    echo -e "  ${DIM}请在飞书开放平台 (https://open.feishu.cn/app) 获取以下信息${RESET}"
    echo -e "  ${DIM}如果不确定，可以先留空，稍后编辑 .env 文件${RESET}"
    echo -e ""
  fi

  if [[ -z "$app_id" ]]; then
    prompt_input app_id "飞书 App ID (格式: cli_xxxxx)" "" false
  fi
  if [[ -z "$app_secret" ]]; then
    prompt_input app_secret "飞书 App Secret" "" true
  fi
  if [[ -z "$allowed_users" && "$FORCE" != true ]]; then
    prompt_input allowed_users "允许的用户 open_id (逗号分隔，留空允许所有)" "" false
  fi
  if [[ "$FORCE" != true ]]; then
    prompt_input domain "域名配置 (Feishu/LarkSuite)" "$domain" false
    prompt_input image_dir "资源下载目录" "$image_dir" false
  fi

  # 校验必填项
  if [[ -z "$app_id" || -z "$app_secret" ]]; then
    warn "App ID 或 App Secret 为空。请稍后编辑 ${env_file}"
  fi

  # 写入 .env
  cat > "$env_file" <<EOF
# Feishu app credentials (from open.feishu.cn developer console)
FEISHU_APP_ID=${app_id}
FEISHU_APP_SECRET=${app_secret}

# Comma-separated list of allowed Feishu user open_ids
# Only messages from these users will be forwarded to Claude Code
FEISHU_ALLOWED_USERS=${allowed_users}

# Directory for downloaded images/files (default: /tmp/feishu-images)
FEISHU_IMAGE_DIR=${image_dir}

# Domain: "Feishu" for China (default), "LarkSuite" for international Lark
FEISHU_DOMAIN=${domain}
EOF

  chmod 600 "$env_file"
  success ".env 配置已写入: ${env_file}"

  # 创建图片目录
  mkdir -p "$image_dir" 2>/dev/null || true
}

# ======================== 步骤 5: 配置 Claude Code ========================

CLAUDE_USER_CONFIG="$HOME/.claude.json"

configure_claude() {
  step "4/5" "注册 MCP 服务器到 Claude Code"

  local bridge_path="$BRIDGE_DIR/channel-server.ts"
  local bun_cmd
  bun_cmd="$(command -v bun)"

  if [[ -z "$bun_cmd" ]]; then
    bun_cmd="bun"
  fi

  # 检查是否已配置
  local already_configured=false
  if [[ -f "$CLAUDE_USER_CONFIG" ]] && grep -q '"feishu"' "$CLAUDE_USER_CONFIG" 2>/dev/null; then
    already_configured=true
  fi

  if [[ "$already_configured" == true ]]; then
    if [[ "$FORCE" != true ]]; then
      if ! confirm "已存在 feishu MCP 配置，是否更新？" "Y"; then
        success "保留现有 Claude Code 配置"
        return 0
      fi
    fi
  fi

  local write_ok=false

  # 方法 1: claude mcp add（官方命令，最可靠）
  if [[ "$write_ok" != true ]] && check_command claude; then
    info "使用 claude mcp add 注册..."
    if claude mcp add -s user feishu -- "$bun_cmd" run "$bridge_path" &>/dev/null; then
      write_ok=true
      success "通过 claude mcp add 注册成功"
    else
      warn "claude mcp add 失败，尝试其他方法..."
    fi
  fi

  # 方法 2: python3 写入 ~/.claude.json
  if [[ "$write_ok" != true ]] && check_command python3; then
    info "使用 python3 更新 ${CLAUDE_USER_CONFIG}..."
    local py_result
    py_result="$(python3 - "$CLAUDE_USER_CONFIG" "$bun_cmd" "$bridge_path" <<'PYEOF'
import json, sys

config_path, bun_cmd, bridge_path = sys.argv[1], sys.argv[2], sys.argv[3]

try:
    with open(config_path, "r") as f:
        config = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    config = {}

if "mcpServers" not in config:
    config["mcpServers"] = {}

config["mcpServers"]["feishu"] = {
    "type": "stdio",
    "command": bun_cmd,
    "args": ["run", bridge_path]
}

with open(config_path, "w") as f:
    json.dump(config, f, indent=2, ensure_ascii=False)
    f.write("\n")

print("OK")
PYEOF
)" && [[ "$py_result" == "OK" ]]
    if [[ $? -eq 0 ]]; then
      write_ok=true
      success "通过 python3 写入成功"
    else
      warn "python3 写入失败，尝试其他方法..."
    fi
  fi

  # 方法 3: jq 写入 ~/.claude.json
  if [[ "$write_ok" != true ]] && check_command jq; then
    info "使用 jq 更新 ${CLAUDE_USER_CONFIG}..."
    local tmp
    tmp="$(mktemp)"

    if [[ ! -f "$CLAUDE_USER_CONFIG" ]] || [[ ! -s "$CLAUDE_USER_CONFIG" ]]; then
      echo '{}' > "$CLAUDE_USER_CONFIG"
    fi

    if jq --arg cmd "$bun_cmd" --arg path "$bridge_path" \
      '.mcpServers.feishu = {"type": "stdio", "command": $cmd, "args": ["run", $path]}' \
      "$CLAUDE_USER_CONFIG" > "$tmp" 2>/dev/null; then
      mv "$tmp" "$CLAUDE_USER_CONFIG"
      write_ok=true
      success "通过 jq 写入成功"
    else
      rm -f "$tmp"
      warn "jq 写入失败，尝试其他方法..."
    fi
  fi

  # 方法 4: 纯 bash（最后手段，会覆盖整个文件）
  if [[ "$write_ok" != true ]]; then
    info "使用 bash 直接写入 ${CLAUDE_USER_CONFIG}..."

    if [[ -f "$CLAUDE_USER_CONFIG" ]]; then
      cp "$CLAUDE_USER_CONFIG" "${CLAUDE_USER_CONFIG}.bak.$(date +%s)"
      warn "原有配置已备份，此方法会覆盖整个文件"
    fi

    cat > "$CLAUDE_USER_CONFIG" <<SETTINGSJSON
{
  "mcpServers": {
    "feishu": {
      "type": "stdio",
      "command": "${bun_cmd}",
      "args": ["run", "${bridge_path}"]
    }
  }
}
SETTINGSJSON
    write_ok=true
    success "通过 bash 写入完成（如丢失其他配置，请从备份文件恢复）"
  fi

  # 写入后校验
  if grep -q '"feishu"' "$CLAUDE_USER_CONFIG" 2>/dev/null; then
    success "MCP 服务器已注册"
  else
    error "写入后校验失败！请手动运行以下命令："
    echo ""
    echo -e "  ${CYAN}claude mcp add -s user feishu -- ${bun_cmd} run ${bridge_path}${RESET}"
    echo ""
    return 1
  fi
}

# ======================== 步骤 6: 验证安装 ========================

verify_installation() {
  step "5/5" "验证安装"

  local has_error=false

  # 检查 Bun
  if check_command bun; then
    success "Bun: $(bun --version)"
  else
    error "Bun: 未找到"
    has_error=true
  fi

  # 检查项目文件
  if [[ -f "$BRIDGE_DIR/channel-server.ts" ]]; then
    success "channel-server.ts: 存在"
  else
    error "channel-server.ts: 未找到"
    has_error=true
  fi

  if [[ -d "$BRIDGE_DIR/node_modules" ]]; then
    success "依赖: 已安装"
  else
    error "依赖: 未安装"
    has_error=true
  fi

  # 检查 .env
  if [[ -f "$BRIDGE_DIR/.env" ]]; then
    if grep -qE '^FEISHU_APP_ID=[^$]' "$BRIDGE_DIR/.env" 2>/dev/null; then
      success ".env: 已配置"
    else
      warn ".env: 存在但 App ID 为空，请编辑 $BRIDGE_DIR/.env"
    fi
  else
    error ".env: 未找到"
    has_error=true
  fi

  # 检查 Claude Code 配置
  if [[ -f "$CLAUDE_USER_CONFIG" ]]; then
    if grep -q '"feishu"' "$CLAUDE_USER_CONFIG" 2>/dev/null; then
      success "Claude Code MCP: 已注册"
    else
      warn "Claude Code MCP: ~/.claude.json 中未找到 feishu 配置"
    fi
  else
    warn "Claude Code MCP: ~/.claude.json 不存在"
  fi

  # 检查 claude 命令
  if check_command claude; then
    success "Claude Code CLI: 已安装"
  else
    warn "Claude Code CLI: 未找到 (请确认已安装 Claude Code)"
  fi

  if [[ "$has_error" == true ]]; then
    echo ""
    warn "存在错误，请检查上方输出并修复后重试。"
    return 1
  fi
}

# ======================== 步骤 7: 输出启动指南 ========================

print_next_steps() {
  echo ""
  echo -e "${BOLD}${GREEN}╔══════════════════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}${GREEN}║${RESET}  ${BOLD}安装完成!${RESET}                                      ${BOLD}${GREEN}║${RESET}"
  echo -e "${BOLD}${GREEN}╚══════════════════════════════════════════════════╝${RESET}"
  echo ""
  echo -e "  ${BOLD}启动命令:${RESET}"
  echo ""
  echo -e "    ${CYAN}cd /your/project${RESET}                          ${DIM}# 进入你的项目目录${RESET}"
  echo -e "    ${CYAN}claude --dangerously-load-development-channels server:feishu \\${RESET}"
  echo -e "    ${CYAN}      --dangerously-skip-permissions${RESET}"
  echo ""
  echo -e "  ${BOLD}或使用 tmux 后台运行:${RESET}"
  echo ""
  echo -e "    ${CYAN}tmux new -s claude${RESET}                       ${DIM}# 创建 tmux 会话${RESET}"
  echo -e "    ${CYAN}claude --dangerously-load-development-channels server:feishu --dangerously-skip-permissions${RESET}"
  echo -e "    ${CYAN}# Ctrl+B 然后 D 分离会话${RESET}                    ${DIM}# 后台运行${RESET}"
  echo -e "    ${CYAN}tmux attach -t claude${RESET}                    ${DIM}# 重新连接${RESET}"
  echo ""
  echo -e "  ${BOLD}配置文件:${RESET}"
  echo ""
  echo -e "    ${DIM}环境变量:${RESET}  ${BRIDGE_DIR}/.env"
  echo -e "    ${DIM}Claude设置:${RESET} ~/.claude.json"
  echo ""
  echo -e "  ${BOLD}后续步骤:${RESET}"
  echo ""
  echo -e "    ${GREEN}1.${RESET} 确保飞书应用已发布并通过审核"
  echo -e "    ${GREEN}2.${RESET} 确保已订阅 ${BOLD}im.message.receive_v1${RESET} 事件 (WebSocket 模式)"
  echo -e "    ${GREEN}3.${RESET} 在飞书中找到机器人，发送一条测试消息"
  echo -e "    ${GREEN}4.${RESET} 查看 Claude Code 终端是否收到消息"
  echo ""

  if [[ -z "${FEISHU_ALLOWED_USERS:-}" ]] && ! grep -qE '^FEISHU_ALLOWED_USERS=.+' "$BRIDGE_DIR/.env" 2>/dev/null; then
    echo -e "  ${YELLOW}⚠ FEISHU_ALLOWED_USERS 未设置，任何用户都可以向 Claude 发消息${RESET}"
    echo -e "  ${YELLOW}  建议编辑 ${BRIDGE_DIR}/.env 设置允许的用户白名单${RESET}"
    echo ""
  fi

  echo -e "  ${DIM}详细文档: ${BRIDGE_DIR}/docs/USAGE.md${RESET}"
  echo -e "  ${DIM}开发文档: ${BRIDGE_DIR}/docs/DEVELOPMENT.md${RESET}"
  echo ""
}

# ======================== 可选: 测试运行 ========================

offer_test_run() {
  if [[ "$FORCE" == true ]]; then
    return 0
  fi

  if ! confirm "是否进行测试运行（验证 WebSocket 连接）？" "N"; then
    return 0
  fi

  echo ""
  info "启动 channel-server 进行连接测试 (10 秒后自动退出)..."
  echo ""

  cd "$BRIDGE_DIR"
  timeout 10 bun run channel-server.ts 2>&1 || true

  echo ""
  success "测试完成（上方如有 'feishu bridge started' 说明连接正常）"
}

# ======================== 主流程 ========================

main() {
  check_os
  print_banner

  if [[ "$FORCE" != true ]]; then
    if ! confirm "开始安装？" "Y"; then
      echo "已取消。"
      exit 0
    fi
  fi

  install_bun
  install_project
  configure_env
  configure_claude
  verify_installation
  print_next_steps
  offer_test_run
}

main "$@"
