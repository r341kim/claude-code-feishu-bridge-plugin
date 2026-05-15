# Claude Code Feishu Bridge

[English](#english) | [中文](#中文)

---

<a id="中文"></a>

## 概述

Claude Code 飞书桥接插件 —— 通过飞书 (Feishu/Lark) 与 Claude Code 实时交互，随时随地让 AI 为你编程。

```
你 (飞书) → 机器人 → WebSocket → Claude Code → 执行任务 → 回复消息 → 你 (飞书)
```

## 快速开始

### 一键安装

```bash
# 克隆项目后运行安装脚本
git clone <仓库地址> && cd claude-code-feishu-bridge-plugin
bash install.sh
```

安装脚本会自动：检查/安装 Bun → 安装依赖 → 交互式配置 .env → 注册 MCP 到 Claude Code

也可以跳过交互，通过环境变量自动配置：

```bash
FEISHU_APP_ID=cli_xxx FEISHU_APP_SECRET=xxx bash install.sh --force
```

> 详细步骤请参阅下方手动安装指南

### 手动安装

#### 1. 创建飞书应用

在 [飞书开放平台](https://open.feishu.cn/app) 创建企业自建应用：
- 启用 **机器人** 能力
- 开通权限: `im:message.p2p_msg:readonly`、`im:message:send_as_bot`、`im:resource`
- 事件订阅: 选择 **WebSocket 模式**，订阅 `im.message.receive_v1`
- 记录 **App ID** 和 **App Secret**

> 详细步骤请参阅 [使用手册](docs/USAGE.md#飞书应用创建与配置)

#### 2. 安装插件

```bash
git clone <仓库地址>
cd claude-code-feishu-bridge-plugin
bun install
cp .env.example .env
# 编辑 .env，填入 App ID、App Secret 和你的 open_id
```

#### 3. 配置 Claude Code

运行以下命令注册 MCP 服务器：

```bash
claude mcp add -s user feishu -- bun run /完整路径/claude-code-feishu-bridge-plugin/channel-server.ts
```

或手动在 `~/.claude.json` 的 `mcpServers` 中添加：

```json
{
  "mcpServers": {
    "feishu": {
      "type": "stdio",
      "command": "bun",
      "args": ["run", "/完整路径/claude-code-feishu-bridge-plugin/channel-server.ts"]
    }
  }
}
```

#### 4. 启动

```bash
claude --dangerously-load-development-channels server:feishu --dangerously-skip-permissions
```

#### 5. 使用

打开飞书，给机器人发消息。Claude Code 收到后会处理任务并回复。

## 功能

| 功能 | 说明 |
|------|------|
| 双向消息桥接 | 飞书 → Claude Code → 飞书 |
| 多消息类型 | 文本、富文本、图片（自动下载）、文件 |
| 消息回复线程 | 回复自动关联原消息 |
| 收到确认 | 👍 表情回应 |
| 用户白名单 | 限制允许的用户 |
| 崩溃恢复 | JSONL 队列防止消息丢失 |
| 自动重连 | WebSocket 断线自动重连 |
| 无需公网 | WebSocket 模式适用于 NAT/防火墙环境 |

## 环境变量

| 变量 | 必填 | 默认值 | 说明 |
|------|------|--------|------|
| `FEISHU_APP_ID` | 是 | — | 飞书 App ID |
| `FEISHU_APP_SECRET` | 是 | — | 飞书 App Secret |
| `FEISHU_ALLOWED_USERS` | 否 | （允许所有） | 允许的 open_id，逗号分隔 |
| `FEISHU_IMAGE_DIR` | 否 | `/tmp/feishu-images` | 资源下载目录 |
| `FEISHU_DOMAIN` | 否 | `Feishu` | `Feishu`（中国版）或 `LarkSuite`（国际版） |

## 文档

| 文档 | 说明 |
|------|------|
| [使用手册](docs/USAGE.md) | 完整的安装配置指南、使用场景、FAQ、故障排查 |
| [开发文档](docs/DEVELOPMENT.md) | 架构设计、代码详解、扩展指南、调试方法 |
| [CLAUDE.md](CLAUDE.md) | Claude Code 运行时上下文 |

## 安全

> 此桥接在 `--dangerously-skip-permissions` 模式下赋予 Claude 无限制的系统访问权限。

- **务必** 设置 `FEISHU_ALLOWED_USERS` 白名单
- **不要** 在运行桥接的机器上存储敏感凭据
- **推荐** 使用专用 VPS 或容器部署
- 详见 [使用手册 - 安全说明](docs/USAGE.md#安全说明)

## 技术架构

```
┌──────────┐    WebSocket     ┌──────────────────┐    stdio/JSON-RPC    ┌─────────────┐
│  飞书     │ ◄════════════► │ channel-server.ts │ ◄══════════════════► │ Claude Code  │
│ 开放平台  │    (接收消息)    │  (MCP Channel     │   (Channel 通知 /    │             │
│          │    (发送回复)    │   Server)         │    工具调用)          │             │
└──────────┘                 └──────────────────┘                      └─────────────┘
```

- **运行时**: Bun (TypeScript)
- **飞书 SDK**: `@larksuiteoapi/node-sdk` v1.64+
- **MCP SDK**: `@modelcontextprotocol/sdk` v1.28+

## License

MIT
