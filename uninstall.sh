#!/usr/bin/env bash
#
# Claude Code Feishu Bridge - 卸载脚本
#
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
RESET='\033[0m'

info()    { echo -e "${BLUE}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_USER_CONFIG="$HOME/.claude.json"

echo ""
echo -e "${BOLD}${RED}Claude Code Feishu Bridge - 卸载${RESET}"
echo ""

# 1. 使用 claude mcp remove（官方命令）
if command -v claude &>/dev/null; then
  if claude mcp list 2>/dev/null | grep -q '"feishu"' || claude mcp list 2>/dev/null | grep -q 'feishu'; then
    claude mcp remove -s user feishu 2>/dev/null && success "已通过 claude mcp remove 移除 feishu 配置"
  else
    info "claude mcp list 中未找到 feishu 配置"
  fi
else
  # 回退: 手动从 ~/.claude.json 移除
  if [[ -f "$CLAUDE_USER_CONFIG" ]]; then
    if grep -q '"feishu"' "$CLAUDE_USER_CONFIG" 2>/dev/null; then
      if command -v python3 &>/dev/null; then
        python3 - "$CLAUDE_USER_CONFIG" <<'PYEOF'
import json, sys
path = sys.argv[1]
with open(path, "r") as f:
    config = json.load(f)
if "mcpServers" in config and "feishu" in config["mcpServers"]:
    del config["mcpServers"]["feishu"]
    if not config["mcpServers"]:
        del config["mcpServers"]
    with open(path, "w") as f:
        json.dump(config, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print("REMOVED")
else:
    print("NOT_FOUND")
PYEOF
        success "已从 ~/.claude.json 中移除 feishu MCP 配置"
      elif command -v jq &>/dev/null; then
        tmp="$(mktemp)"
        jq 'del(.mcpServers.feishu)' "$CLAUDE_USER_CONFIG" > "$tmp" && mv "$tmp" "$CLAUDE_USER_CONFIG"
        success "已从 ~/.claude.json 中移除 feishu MCP 配置"
      else
        warn "无法自动移除 MCP 配置，请手动编辑 ~/.claude.json"
      fi
    else
      info "~/.claude.json 中未找到 feishu 配置"
    fi
  else
    info "~/.claude.json 不存在"
  fi
fi

# 2. 提示删除项目文件
echo ""
echo -e "  ${BOLD}项目文件:${RESET} ${SCRIPT_DIR}"
echo -e "  ${BOLD}环境变量:${RESET} ${SCRIPT_DIR}/.env"
echo -e "  ${BOLD}下载资源:${RESET} /tmp/feishu-images/"
echo ""

read -p "  是否删除项目文件和下载资源？[y/N] " answer
if [[ "$answer" =~ ^[Yy] ]]; then
  rm -rf "$SCRIPT_DIR/node_modules" "$SCRIPT_DIR/bun.lock"
  rm -f "$SCRIPT_DIR/.env"
  rm -rf /tmp/feishu-images/
  success "已清理依赖、配置和下载资源"
  echo ""
  echo -e "  ${YELLOW}项目源文件保留在: ${SCRIPT_DIR}${RESET}"
  echo -e "  ${YELLOW}如需完全删除: rm -rf ${SCRIPT_DIR}${RESET}"
else
  info "跳过文件删除"
fi

echo ""
success "卸载完成"
echo ""
