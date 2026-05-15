# CLAUDE.md — Claude Code 飞书桥接插件

## 项目概述

本项目是一个 Claude Code 的飞书 (Feishu/Lark) 消息桥接插件。它作为一个 MCP Channel Server 运行，将飞书用户消息推送到 Claude Code 会话中，并将 Claude 的回复发送回飞书。

## 技术栈

- **运行时**: Bun (TypeScript)
- **飞书 SDK**: `@larksuiteoapi/node-sdk` v1.64+
- **MCP SDK**: `@modelcontextprotocol/sdk` v1.28+
- **传输协议**: stdio (stdin/stdout JSON-RPC 2.0)

## 架构

```
飞书开放平台
      |  (WebSocket 长连接)
      v
channel-server.ts (MCP Channel Server)
      |  stdin/stdout JSON-RPC
      v
Claude Code (--dangerously-load-development-channels server:feishu)
```

## 核心文件

- `channel-server.ts` — 唯一的源代码文件，包含所有逻辑
- `package.json` — 项目依赖
- `.env` — 运行时配置（App ID、App Secret、允许的用户列表等）

## 代码结构 (channel-server.ts)

| 区段 | 行范围 | 功能 |
|------|--------|------|
| Load .env | 8-22 | 从脚本所在目录加载 .env（非 CWD） |
| Configuration | 24-41 | 读取环境变量，初始化配置 |
| Crash-recovery queue | 43-88 | JSONL 日志队列，防止消息丢失 |
| Feishu client | 90-96 | 初始化飞书 REST API 客户端 |
| FeishuMessageEvent | 98-138 | 事件数据类型定义 |
| extractContent() | 140-192 | 解析各种飞书消息类型为文本 |
| downloadResources() | 194-233 | 下载图片/文件到本地磁盘 |
| sendMessage() | 235-254 | 发送消息或回复消息到飞书 |
| addReaction() | 256-263 | 添加表情回应 |
| MCP Server | 265-348 | MCP 服务器定义、工具注册、工具调用处理 |
| Event handler | 350-401 | 飞书 WebSocket 事件处理 |
| Main | 403-445 | 启动流程 |

## MCP Channel 协议要点

- 服务器必须声明 `experimental: { 'claude/channel': {} }` 能力
- 推送消息: `notifications/claude/channel` (params: { content, meta })
- Claude 接收格式: `<channel source="feishu" sender="..." chat_id="..." msg_id="...">消息内容</channel>`
- Claude 通过 `reply` 工具回复，工具参数: chat_id, text, reply_to_msg_id, ack_msg_id

## 安全注意事项

- `FEISHU_ALLOWED_USERS` 控制允许的用户白名单
- `knownChats` 集合防止 Claude 向未知的聊天发送消息
- instructions 中指示 Claude 不得通过 reply 工具发送敏感文件内容
- 不要在运行此桥接的机器上存储敏感凭据

## 开发命令

```bash
bun install          # 安装依赖
bunx tsc --noEmit    # 类型检查
bun run channel-server.ts  # 直接运行
```

## 调试

查看 stderr 输出获取日志信息（stdout 用于 MCP 协议通信，不能包含日志）：
- `feishu bridge started (websocket mode)` — 启动成功
- `replayed N pending messages` — 恢复了 N 条未处理的消息
- `resource download failed: ...` — 资源下载失败
- `failed to push notification: ...` — MCP 通知推送失败
- `ws error: ...` — WebSocket 连接错误
