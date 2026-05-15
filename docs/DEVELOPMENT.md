# 开发文档

## 目录

- [项目架构](#项目架构)
- [技术选型](#技术选型)
- [代码详解](#代码详解)
- [MCP Channel 协议](#mcp-channel-协议)
- [飞书 API 集成](#飞书-api-集成)
- [消息处理流程](#消息处理流程)
- [崩溃恢复机制](#崩溃恢复机制)
- [扩展开发指南](#扩展开发指南)
- [调试指南](#调试指南)
- [构建与部署](#构建与部署)

---

## 项目架构

```
claude-code-feishu-bridge-plugin/
├── channel-server.ts      # 主程序：MCP Channel Server（约 445 行）
├── package.json           # 项目依赖配置
├── tsconfig.json          # TypeScript 编译配置
├── .env.example           # 环境变量模板
├── .env                   # 实际环境变量（不入库）
├── .gitignore
├── CLAUDE.md              # Claude Code 运行时上下文
├── README.md              # 项目简介
└── docs/
    ├── DEVELOPMENT.md     # 本文档
    └── USAGE.md           # 使用手册
```

### 核心设计原则

1. **单文件架构**: 所有逻辑集中在 `channel-server.ts` 中，约 445 行代码，保持简洁可维护
2. **参考实现**: 架构参照 [kirilly/telegram-bridge](https://github.com/kirilly/telegram-bridge)（约 80 行 TypeScript）
3. **无构建步骤**: 使用 Bun 运行时直接执行 TypeScript，无需编译
4. **stdio 通信**: MCP 服务器通过 stdin/stdout 与 Claude Code 通信，日志输出到 stderr

---

## 技术选型

| 技术 | 选择 | 原因 |
|------|------|------|
| 运行时 | Bun | 原生 TypeScript 支持，自动加载 `.env`，快速启动 |
| 飞书 SDK | `@larksuiteoapi/node-sdk` | 官方 SDK，支持 WebSocket 长连接和 REST API |
| MCP SDK | `@modelcontextprotocol/sdk` | 官方 MCP SDK，提供 Server 和 StdioServerTransport |
| 语言 | TypeScript | 类型安全，SDK 类型定义完善 |
| 消息接收 | WebSocket 长连接 | 无需公网地址，支持 NAT/防火墙环境 |
| 消息发送 | REST API | 通过 `tenant_access_token` 调用飞书消息 API |

### 为什么选择 WebSocket 而非 HTTP Webhook

| 对比项 | WebSocket | HTTP Webhook |
|--------|-----------|--------------|
| 公网地址 | 不需要 | 需要（ngrok/cloudflared） |
| 防火墙 | 无影响 | 需要开放端口 |
| 配置复杂度 | 低 | 高 |
| 实时性 | 毫秒级 | 依赖网络延迟 |
| 连接稳定性 | 自动重连 | 依赖隧道稳定性 |
| 适用场景 | 本地开发、VPS | 生产环境、已有基础设施 |

---

## 代码详解

### 1. .env 加载（第 8-22 行）

脚本启动时自动从**脚本所在目录**（非 CWD）加载 `.env` 文件：

```typescript
const scriptDir = import.meta.dir;
const envFile = join(scriptDir, ".env");
// 逐行解析 .env，不覆盖已有的环境变量
```

这样无论 Claude Code 从哪个目录启动 MCP 进程，`.env` 都能正确加载。

### 2. 配置读取（第 24-41 行）

```typescript
const appId = process.env.FEISHU_APP_ID;
const appSecret = process.env.FEISHU_APP_SECRET;
const domainStr = process.env.FEISHU_DOMAIN === "LarkSuite" ? Lark.Domain.Lark : Lark.Domain.Feishu;
```

- `FEISHU_DOMAIN` 控制使用飞书（中国）还是 Lark（国际版）
- `Domain` 枚举: `Feishu = 0`, `Lark = 1`

### 3. FeishuMessageEvent 类型（第 98-138 行）

定义了飞书 `im.message.receive_v1` 事件的 TypeScript 类型。字段与飞书开放平台文档一致：

```typescript
interface FeishuMessageEvent {
  sender: {
    sender_id?: { union_id?: string; user_id?: string; open_id?: string };
    sender_type: string;  // "user" 或 "bot"
  };
  message: {
    message_id: string;      // 消息唯一 ID
    chat_id: string;         // 聊天会话 ID
    chat_type: string;       // "p2p"（单聊）或 "group"（群聊）
    message_type: string;    // 消息类型：text, post, image, file 等
    content: string;         // JSON 字符串，内容格式因 message_type 而异
  };
}
```

### 4. 消息内容解析 — extractContent()（第 140-192 行）

将飞书的 JSON 消息内容转换为纯文本/Markdown：

| 消息类型 | 输入格式 | 输出 |
|----------|----------|------|
| `text` | `{"text": "hello"}` | `hello` |
| `post` | 富文本结构 | Markdown（保留链接、@提及） |
| `image` | `{"image_key": "xxx"}` | `[image: xxx]`（稍后下载） |
| `file` | `{"file_name": "a.pdf", "file_key": "xxx"}` | `[file: a.pdf, key=xxx]` |
| `audio` | `{"file_key": "xxx"}` | `[audio: key=xxx]` |
| `media` | 视频信息 | `[video: ...]` |
| `sticker` | 表情包 | `[sticker: key=...]` |
| `interactive` | 卡片消息 | `[interactive card message]` |

富文本（post）消息的解析会将飞书的段落结构转为 Markdown：
- `text` → 纯文本
- `a` → `[文本](链接)`
- `at` → `@用户ID`

### 5. 资源下载 — downloadResources()（第 194-233 行）

对于图片和文件类型的消息，通过飞书 `messageResource.get` API 下载资源：

```typescript
const resp = await feishuClient.im.v1.messageResource.get({
  path: { message_id: msgId, file_key: imageKey },
  params: { type: "image" },
});
await resp.writeFile(filePath);  // SDK 提供 writeFile 方法直接保存
```

- 下载路径: `{FEISHU_IMAGE_DIR}/{message_id}_{file_key}.ext`
- 图片最大支持 100MB
- 下载失败不会阻断消息推送，仅记录错误日志

### 6. 消息发送 — sendMessage()（第 235-254 行）

两种发送模式：

**回复消息**（有 `replyTo` 参数时）:
```typescript
feishuClient.im.v1.message.reply({
  path: { message_id: replyTo },
  data: { msg_type: "text", content: JSON.stringify({ text }) },
});
```

**主动发送消息**（无 `replyTo` 时）:
```typescript
feishuClient.im.v1.message.create({
  params: { receive_id_type: "chat_id" },
  data: { receive_id: chatId, msg_type: "text", content: JSON.stringify({ text }) },
});
```

长消息自动分割（超过 4000 字符时分块发送）。

### 7. MCP Server 定义（第 265-348 行）

#### Server 能力声明

```typescript
capabilities: {
  experimental: { "claude/channel": {} },  // 启用 Channel 协议
  tools: {},                                // 提供工具
}
```

#### Instructions

`instructions` 字段会在 MCP 初始化握手时注入到 Claude 的系统提示中，指导 Claude 如何处理飞书消息。

#### Reply 工具

注册了 `reply` 工具，参数:
- `chat_id` (必填): 飞书聊天 ID
- `text` (必填): 消息文本
- `reply_to_msg_id` (可选): 回复目标消息 ID
- `ack_msg_id` (可选): 确认处理完毕的消息 ID

安全机制:
- `chat_id` 必须在 `knownChats` 集合中，防止向任意聊天发送消息
- 长消息自动分块

### 8. 事件处理器（第 350-401 行）

```
飞书消息到达
    |
    v
[1] 检查 sender 是否在白名单
    |
    v
[2] 过滤 bot 自身消息
    |
    v
[3] 添加 THUMBSUP (👍) 表情回应（异步，不阻塞）
    |
    v
[4] 解析消息内容
    |
    v
[5] 下载资源文件（如有）
    |
    v
[6] 写入 JSONL 队列
    |
    v
[7] 推送 MCP Channel 通知
```

### 9. 启动流程 — main()（第 403-445 行）

```
[1] 连接 MCP stdio 传输层
     |
     v
[2] 恢复未处理的队列消息
     |
     v
[3] 压缩 JSONL 日志
     |
     v
[4] 创建 WSClient 并启动 WebSocket 连接
```

---

## MCP Channel 协议

### 协议层次

MCP Channel 协议建立在标准 MCP 协议之上，使用 JSON-RPC 2.0 over stdio（换行分隔）。

### 消息格式

**Channel 通知（服务器 → Claude Code）**:
```json
{
  "jsonrpc": "2.0",
  "method": "notifications/claude/channel",
  "params": {
    "content": "用户消息文本",
    "meta": {
      "sender": "ou_xxxx",
      "chat_id": "oc_xxxx",
      "msg_id": "om_xxxx",
      "chat_type": "p2p"
    }
  }
}
```

Claude Code 内部将其转换为:
```xml
<channel source="feishu" sender="ou_xxxx" chat_id="oc_xxxx" msg_id="om_xxxx" chat_type="p2p">
用户消息文本
</channel>
```

**工具调用（Claude Code → 服务器）**:
```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "method": "tools/call",
  "params": {
    "name": "reply",
    "arguments": {
      "chat_id": "oc_xxxx",
      "text": "这是回复内容",
      "reply_to_msg_id": "om_xxxx"
    }
  }
}
```

### 完整生命周期

```
Claude Code              channel-server.ts              飞书
    |                          |                          |
    |--- initialize --------->|                          |
    |<-- capabilities --------|                          |
    |                          |                          |
    |--- initialized -------->|                          |
    |--- tools/list ---------->|                          |
    |<-- tools definition ----|                          |
    |                          |                          |
    |                          |<=== WebSocket 连接 ======|
    |                          |                          |
    |                          |<--- 消息事件 ------------|
    |                          |--- 表情回应 ----------->|
    |<-- channel notification -|                          |
    |                          |                          |
    |--- tools/call (reply) -->|                          |
    |                          |--- 发送消息 ----------->|
    |<-- tool result ----------|                          |
```

---

## 飞书 API 集成

### 使用的 API

| API | 用途 | 认证方式 |
|-----|------|----------|
| `WSClient` | WebSocket 长连接接收事件 | App ID + App Secret |
| `im.v1.message.create` | 主动发送消息 | tenant_access_token（SDK 自动管理） |
| `im.v1.message.reply` | 回复消息 | 同上 |
| `im.v1.messageResource.get` | 下载消息中的资源文件 | 同上 |
| `im.v1.messageReaction.create` | 添加表情回应 | 同上 |

### Token 管理

`@larksuiteoapi/node-sdk` 的 `Client` 类自动管理 `tenant_access_token` 的获取和刷新：
- Token 有效期 2 小时
- SDK 自动缓存和续期
- 无需手动处理 Token 过期

### Domain 配置

| Domain | 枚举值 | 适用范围 |
|--------|--------|----------|
| `Feishu` | 0 | 中国版飞书 (open.feishu.cn) |
| `Lark` | 1 | 国际版 Lark (open.larksuite.com) |

---

## 消息处理流程

### 单聊消息

```
用户 → 飞书 Bot → WebSocket 事件 → extractContent()
                                          |
                                          v
                                   downloadResources() (如需)
                                          |
                                          v
                                   MCP 通知 → Claude Code
                                          |
                                          v
                                   Claude 回复 → reply 工具
                                          |
                                          v
                                   sendMessage() → 飞书 API → 用户
```

### 群聊消息

群聊中需要 @机器人 才能触发事件（除非申请了 `im:message.group_msg` 权限）。其余流程相同。

### 消息类型处理

```
text        → 直接提取文本
post        → 转换为 Markdown
image       → 下载到本地 + 附加文件路径信息
file        → 下载到本地 + 附加文件路径信息
audio       → 仅记录信息（不下载）
media       → 仅记录信息（不下载）
sticker     → 仅记录信息
interactive → 标记为卡片消息
```

---

## 崩溃恢复机制

### 设计

使用 JSONL（JSON Lines）追加写入日志实现崩溃恢复：

- **文件位置**: `{FEISHU_IMAGE_DIR}/.feishu-bridge-queue.jsonl`
- **写入时机**: 每次推送 MCP 通知前写入 `recv` 记录
- **确认时机**: Claude 调用 reply 工具时写入 `ack` 记录

### 日志格式

```jsonl
{"t":"recv","content":"用户消息","meta":{"sender":"ou_xxx","chat_id":"oc_xxx","msg_id":"om_001"}}
{"t":"recv","content":"另一条消息","meta":{"sender":"ou_xxx","chat_id":"oc_xxx","msg_id":"om_002"}}
{"t":"ack","msg_id":"om_001"}
```

### 恢复流程

1. 启动时读取 JSONL 文件
2. 找出所有 `recv` 记录中没有对应 `ack` 的消息
3. 重新推送这些消息到 Claude Code
4. 压缩日志文件（删除已确认的记录）

### 局限性

- 仅恢复 MCP 通知推送，不恢复飞书表情回应
- 如果 JSONL 文件损坏，跳过无法解析的行
- 不保证消息顺序（Claude 可能按不同顺序处理恢复的消息）

---

## 扩展开发指南

### 添加新的消息类型支持

在 `extractContent()` 函数中添加新的 case：

```typescript
case "your_new_type":
  return `[your_new_type: ${parsed.some_field ?? ""}]`;
```

如果需要下载资源，在 `downloadResources()` 中添加处理逻辑。

### 添加新的 MCP 工具

1. 在 `ListToolsRequestSchema` 处理器的 `tools` 数组中添加工具定义
2. 在 `CallToolRequestSchema` 处理器中添加工具处理逻辑

例如，添加一个 `send_image` 工具：

```typescript
// 在 tools 数组中添加
{
  name: "send_image",
  description: "Send an image to a Feishu chat",
  inputSchema: {
    type: "object",
    properties: {
      chat_id: { type: "string", description: "Feishu chat ID" },
      image_path: { type: "string", description: "Local file path of the image" },
    },
    required: ["chat_id", "image_path"],
  },
}

// 在 CallToolRequestSchema 中处理
if (request.params.name === "send_image") {
  // 调用飞书图片上传 + 消息发送 API
}
```

### 添加权限中继（Permission Relay）

在 MCP Server 能力中添加：

```typescript
capabilities: {
  experimental: {
    "claude/channel": {},
    "claude/channel/permission": {},  // 启用权限中继
  },
  tools: {},
}
```

然后在飞书事件处理中监听权限请求通知并转发给用户。

### 支持流式回复

飞书 SDK 的 `createLarkChannel` 提供了 `stream()` 方法，可以实现打字机效果的流式回复：

```typescript
await channel.stream(chatId, {
  markdown: async (s) => {
    for await (const chunk of llmStream(content)) {
      await s.append(chunk);
    }
  },
}, { replyTo: messageId });
```

这需要将低级 API 替换为 `createLarkChannel` 高级 API。

---

## 调试指南

### 查看日志

所有日志输出到 **stderr**（stdout 用于 MCP 协议）：

```bash
# 直接运行查看日志
bun run channel-server.ts

# 输出到文件
bun run channel-server.ts 2>bridge.log
```

### 常见日志消息

| 日志 | 含义 |
|------|------|
| `feishu bridge started (websocket mode)` | 启动成功 |
| `replayed N pending messages` | 恢复了 N 条未处理消息 |
| `resource download failed: ...` | 资源下载失败（权限或网络问题） |
| `failed to push notification: ...` | MCP 通知推送失败 |
| `ws error: ...` | WebSocket 连接错误 |
| `[info]: [ "client ready" ]` | 飞书 SDK WebSocket 客户端就绪 |
| `[info]: [ "event-dispatch is ready" ]` | 事件分发器就绪 |
| `[warn]: no im.chat.xxx handle` | 收到未注册处理器的事件，无害，可忽略 |
| `reaction type is invalid (231001)` | 表情类型不支持，检查 `emoji_type` 参数值 |

### 连通性诊断方法

当消息不通时，按以下步骤逐层排查：

**1. 独立运行测试 WebSocket 连接**:

```bash
timeout 30 bun run channel-server.ts 2>&1
# 在飞书发消息，观察是否收到事件
```

**2. 验证 MCP 注册**:

```bash
claude mcp list
# 应显示 feishu: ✓ Connected
```

**3. 验证凭据有效性**:

```bash
# 手动请求 tenant_access_token
curl -s -X POST https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal \
  -H "Content-Type: application/json" \
  -d '{"app_id":"YOUR_APP_ID","app_secret":"YOUR_APP_SECRET"}'
# code=0 表示凭据有效
```

**4. 验证 Claude Code Channel 模式**:

确认启动参数包含 `--dangerously-load-development-channels server:feishu`，且名称与 MCP 注册名称一致。

### 常见问题排查

**问题: 消息没有出现在 Claude Code 中**

1. 检查 stderr 日志是否有输出
2. 确认 `--dangerously-load-development-channels server:feishu` 参数已添加
3. 确认 `~/.claude.json` 中 MCP server 名称与启动参数匹配
4. 检查 `FEISHU_ALLOWED_USERS` 是否包含你的 `open_id`

**问题: 飞书 Bot 收到消息但 Claude 不回复**

1. 检查 Claude Code 会话是否处于活跃状态
2. 确认 `--dangerously-skip-permissions` 参数已添加（否则需要手动批准）
3. 查看 Claude Code 终端是否有工具调用请求

**问题: WebSocket 连接失败**

1. 确认 App ID 和 App Secret 正确
2. 确认已在飞书开发者后台启用 WebSocket 事件订阅
3. 确认已订阅 `im.message.receive_v1` 事件
4. 检查网络连接

**问题: 资源下载失败**

1. 确认应用拥有 `im:resource` 权限
2. 确认 `FEISHU_IMAGE_DIR` 目录可写
3. 检查资源文件是否超过 100MB

---

## 构建与部署

### 本地开发

```bash
# 安装依赖
bun install

# 类型检查
bunx tsc --noEmit

# 运行（需要配置 .env）
bun run channel-server.ts
```

### VPS 部署

推荐使用 systemd 管理进程：

```ini
# /etc/systemd/system/claude-feishu-bridge.service
[Unit]
Description=Claude Code Feishu Bridge
After=network.target

[Service]
Type=simple
User=claude
WorkingDirectory=/opt/claude-code-feishu-bridge-plugin
ExecStart=/usr/local/bin/bun run channel-server.ts
Restart=on-failure
RestartSec=10
Environment=NODE_ENV=production

[Install]
WantedBy=multi-user.target
```

### Docker 部署

```dockerfile
FROM oven/bun:1

WORKDIR /app
COPY package.json bun.lockb ./
RUN bun install --frozen-lockfile
COPY . .

CMD ["bun", "run", "channel-server.ts"]
```

```bash
docker build -t claude-feishu-bridge .
docker run -d \
  --env-file .env \
  -v /tmp/feishu-images:/tmp/feishu-images \
  claude-feishu-bridge
```

注意：Docker 部署方式需要额外配置 Claude Code 如何连接到容器中的 MCP 服务器（使用 HTTP 传输模式替代 stdio）。
