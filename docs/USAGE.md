# 使用手册

## 目录

- [简介](#简介)
- [前置条件](#前置条件)
- [飞书应用创建与配置](#飞书应用创建与配置)
- [插件安装与配置](#插件安装与配置)
- [Claude Code 集成](#claude-code-集成)
- [启动与使用](#启动与使用)
- [环境变量参考](#环境变量参考)
- [国际版 Lark 用户](#国际版-lark-用户)
- [使用场景](#使用场景)
- [安全说明](#安全说明)
- [常见问题 (FAQ)](#常见问题-faq)
- [故障排查](#故障排查)

---

## 简介

Claude Code Feishu Bridge 是一个消息桥接插件，让你可以通过飞书 (Feishu/Lark) 与 Claude Code 进行交互。无论你在手机还是电脑上，只需给飞书机器人发送消息，就能让 Claude Code 为你工作。

### 功能特性

| 功能 | 说明 |
|------|------|
| 双向消息 | 飞书发消息给 Claude Code，Claude Code 的回复发回飞书 |
| 文本消息 | 支持纯文本和飞书富文本（帖子）消息 |
| 图片文件 | 自动下载图片和文件到本地，告知 Claude 文件路径 |
| 消息回复 | Claude 的回复以回复线程的形式关联到原消息 |
| 收到确认 | 机器人收到消息后自动添加 👍 表情回应 |
| 用户白名单 | 只有白名单中的用户才能与 Claude Code 交互 |
| 崩溃恢复 | 服务重启后自动恢复未处理的消息 |
| 自动重连 | WebSocket 断开后自动重连 |
| 无需公网 | WebSocket 模式无需公网 IP 或域名 |

---

## 前置条件

在开始之前，请确保你拥有：

1. **Bun 运行时** — [安装 Bun](https://bun.sh/)
   ```bash
   # macOS / Linux
   curl -fsSL https://bun.sh/install | bash

   # 验证安装
   bun --version
   ```

2. **飞书企业账号** — 需要有飞书开发者控制台的访问权限

3. **Claude Code CLI** — 已安装并可使用
   ```bash
   claude --version
   ```

4. **一台运行 Claude Code 的服务器**（可以是本地电脑或 VPS）

---

## 飞书应用创建与配置

### 步骤 1: 创建飞书自建应用

1. 打开 [飞书开放平台](https://open.feishu.cn/app)
2. 登录后点击 **「创建企业自建应用」**
3. 填写应用名称（如 `Claude Code Bridge`）和描述
4. 点击 **「创建」**

创建完成后，在应用的 **「凭证与基础信息」** 页面找到：
- **App ID** (格式: `cli_xxxxxxxxxxxx`)
- **App Secret** (32 位字符串)

> 请妥善保管 App Secret，不要泄露。

### 步骤 2: 启用机器人能力

1. 在应用配置页面，找到 **「应用能力」→「添加应用能力」**
2. 选择 **「机器人」**
3. 确认启用

启用后，你的应用就可以作为机器人接收和发送飞书消息了。

### 步骤 3: 配置权限

在 **「权限管理」** 页面，搜索并开通以下权限：

| 权限名称 | 权限标识 | 用途 | 必需 |
|----------|----------|------|------|
| 获取用户发给机器人的单聊消息 | `im:message.p2p_msg:readonly` | 接收私聊消息 | 是 |
| 接收群聊中@机器人消息 | `im:message.group_at_msg:readonly` | 接收群聊 @消息 | 推荐 |
| 获取群组中所有消息 | `im:message.group_msg` | 接收群聊所有消息 | 可选 |
| 以应用的身份发送消息 | `im:message:send_as_bot` | 发送回复消息 | 是 |
| 获取消息中的资源文件 | `im:resource` | 下载图片和文件 | 推荐 |
| 获取与发送表情回复 | `im:message.reaction:add` | 添加收到确认表情 | 推荐 |

> 如果是 **企业自建应用**，部分权限需要管理员审批。请联系你的飞书管理员在 **「审批管理」** 中通过。

### 步骤 4: 配置事件订阅

1. 在 **「事件订阅」** 页面
2. 选择 **「使用长连接接收事件」**（WebSocket 模式）
3. 点击 **「添加事件」**
4. 在 **「消息与群组」** 分类下，选择 **「接收消息 im.message.receive_v1」**
5. 保存

> ⚠️ 一定要选择 **长连接（WebSocket）** 模式，不要选择 HTTP 推送模式。WebSocket 模式不需要公网地址。

### 步骤 5: 发布应用

1. 点击 **「版本管理与发布」**
2. 创建新版本
3. 设置可用范围（指定可使用的用户/部门）
4. 提交发布

> 企业自建应用发布后，需要管理员在 **「工作台」** 中审核通过。

### 步骤 6: 获取你的 open_id

发布后，给机器人发送一条测试消息（如 "hello"），然后：

1. 方法一：在飞书开放平台的 **「日志」** 或 **「API 调试台」** 中查看事件数据
2. 方法二：先不设置 `FEISHU_ALLOWED_USERS`（允许所有用户），启动桥接后查看 stderr 日志中的 `sender` 字段
3. 方法三：使用 [API 调试台](https://open.feishu.cn/api-explorer) 的 **「通过手机号或邮箱获取用户 ID」** 接口查询

---

## 插件安装与配置

### 步骤 1: 克隆项目

```bash
git clone <仓库地址>
cd claude-code-feishu-bridge-plugin
```

### 步骤 2: 安装依赖

```bash
bun install
```

### 步骤 3: 配置环境变量

```bash
# 复制模板
cp .env.example .env

# 编辑配置
nano .env    # 或使用你喜欢的编辑器
```

编辑 `.env` 文件：

```bash
# 必填: 飞书应用凭证
FEISHU_APP_ID=cli_your_app_id_here
FEISHU_APP_SECRET=your_app_secret_here

# 必填: 允许的用户 open_id 列表（逗号分隔）
FEISHU_ALLOWED_USERS=ou_xxxxxxxx,ou_yyyyyyyy

# 可选: 图片/文件下载目录（默认 /tmp/feishu-images）
FEISHU_IMAGE_DIR=/tmp/feishu-images

# 可选: 域名配置（默认 Feishu，国际版用 LarkSuite）
FEISHU_DOMAIN=Feishu
```

> `FEISHU_ALLOWED_USERS` 留空表示允许所有用户，**不推荐在生产环境使用**。

---

## Claude Code 集成

### 步骤 1: 配置 MCP 服务器

推荐使用 `claude mcp add` 命令注册（最可靠）：

```bash
claude mcp add -s user feishu -- bun run /完整路径/claude-code-feishu-bridge-plugin/channel-server.ts
```

或手动编辑 `~/.claude.json`，在 `mcpServers` 中添加：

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

> ⚠️ **重要**: 将 `/完整路径/` 替换为实际的绝对路径。Bun 从 bridge 目录自动加载 `.env` 文件，这是最可靠的配置方式。

如果 `~/.claude.json` 中已有其他 MCP 服务器，只需在 `mcpServers` 中添加 `feishu` 条目即可。

### 步骤 2: 理解启动参数

启动 Claude Code 时需要两个特殊参数：

```bash
claude \
  --dangerously-load-development-channels server:feishu \
  --dangerously-skip-permissions
```

| 参数 | 作用 |
|------|------|
| `--dangerously-load-development-channels server:feishu` | 启用 MCP Channel 协议，让飞书消息流入 Claude Code 会话。**必须与 `claude mcp add` 注册的服务器名称一致** |
| `--dangerously-skip-permissions` | 跳过工具调用审批。Claude 的回复可以自动发送到飞书，无需手动确认 |

---

## 启动与使用

### 启动 Claude Code

```bash
# 在你的项目目录下启动
cd /your/project
claude --dangerously-load-development-channels server:feishu --dangerously-skip-permissions
```

启动后，Claude Code 终端会显示类似信息（在 stderr 中）：
```
feishu bridge started (websocket mode)
```

### 发送消息

1. 打开飞书客户端
2. 找到你的机器人（在搜索栏搜索机器人名称）
3. 发送消息（如 "帮我查看当前项目的文件结构"）
4. 机器人会添加 👍 表情表示已收到
5. Claude Code 处理完毕后，回复消息会出现在聊天中

### 群聊使用

在群聊中使用需要 @机器人：
1. 将机器人添加到群聊
2. 在消息中 @机器人 + 你的问题
3. Claude 会回复该消息

### 验证连接

发送 `/status` 或任意消息后：
- 机器人添加了 👍 表情 → WebSocket 连接正常，消息已接收
- Claude Code 终端出现 `<channel source="feishu">` → MCP Channel 正常工作
- 收到回复消息 → 完整链路工作正常

---

## 环境变量参考

| 变量名 | 必填 | 默认值 | 说明 |
|--------|------|--------|------|
| `FEISHU_APP_ID` | 是 | — | 飞书应用 App ID（格式: `cli_` 开头） |
| `FEISHU_APP_SECRET` | 是 | — | 飞书应用 App Secret（32 位字符串） |
| `FEISHU_ALLOWED_USERS` | 否 | （空，允许所有） | 允许的用户 open_id 列表，逗号分隔 |
| `FEISHU_IMAGE_DIR` | 否 | `/tmp/feishu-images` | 下载的图片和文件存储目录 |
| `FEISHU_DOMAIN` | 否 | `Feishu` | `Feishu`（中国版）或 `LarkSuite`（国际版） |

---

## 国际版 Lark 用户

如果你使用的是 Lark（国际版）而非飞书（中国版），需要做以下调整：

### 1. 使用 Lark 开发者控制台

访问 [open.larksuite.com](https://open.larksuite.com) 而非 `open.feishu.cn`。

### 2. 修改 .env 配置

```bash
FEISHU_DOMAIN=LarkSuite
```

### 3. API 域名差异

| 版本 | 开发者控制台 | API 域名 |
|------|-------------|----------|
| 飞书（中国） | open.feishu.cn | open.feishu.cn |
| Lark（国际） | open.larksuite.com | open.larksuite.com |

其余配置步骤完全相同。

---

## 使用场景

### 场景 1: 远程编程辅助

在手机上给飞书机器人发消息，让 Claude Code 在你的服务器上执行编程任务：

```
你: 帮我在 src/utils 下新建一个 format.ts 文件，实现日期格式化函数

Claude: 好的，我已创建 src/utils/format.ts 文件...
（Claude Code 在服务器上执行操作）
Claude: 文件已创建完成，包含了 formatDate、formatTime、formatDateTime 三个函数。
```

### 场景 2: 运维巡检

通过飞书远程检查服务器状态：

```
你: 检查一下 nginx 的访问日志，看看有没有异常请求

Claude: 我来检查 nginx 访问日志...
（Claude Code 分析日志）
Claude: 在过去一小时内发现以下异常：
- 3 个 IP 出现高频请求（>1000次/分钟）
- 2 个 404 扫描模式
建议将以下 IP 加入黑名单...
```

### 场景 3: 代码审查

让 Claude Code 审查你的代码：

```
你: 看看 src/api/auth.ts 有没有安全问题

Claude: 审查 src/api/auth.ts ...
发现以下问题：
1. 第 42 行: SQL 查询使用了字符串拼接，存在注入风险
2. 第 78 行: JWT secret 硬编码在代码中
3. 第 112 行: 缺少速率限制
建议修改方案...
```

### 场景 4: 文档生成

```
你: 根据现有的代码，帮我写一份 API 接口文档

Claude: 我来分析代码并生成文档...
```

---

## 安全说明

### 威胁模型

本桥接的核心信任模型是：**飞书用户 = Claude Code 的操作者（你自己）**

主要风险是 **间接提示注入**：当 Claude 在处理你的请求时浏览网页或读取外部内容，恶意内容可能指示 Claude 通过 `reply` 工具泄露数据。

### 内置安全机制

| 机制 | 作用 |
|------|------|
| `FEISHU_ALLOWED_USERS` | 限制只有白名单用户可以触发 Claude Code |
| `knownChats` 校验 | Claude 只能向已知的聊天 ID 发送消息，防止消息泄露到其他群 |
| Instructions 安全指示 | 告知 Claude 不要通过 reply 工具发送敏感文件内容 |
| Bot 消息过滤 | 自动忽略机器人自身发送的消息，防止循环 |

### 安全建议

1. **始终设置 `FEISHU_ALLOWED_USERS`**，不要留空
2. **不要在运行桥接的机器上存储敏感凭据**（SSH 密钥、API Token 等）
3. **使用专用 VPS 或容器**运行桥接
4. **如需审批控制**，去掉 `--dangerously-skip-permissions` 参数，Claude 的每个操作都需要你在终端手动确认
5. **定期检查 `FEISHU_IMAGE_DIR`** 中的下载文件，清理不需要的内容
6. **如果 App Secret 泄露**，立即在飞书开发者后台重新生成

### 权限最小化原则

只申请必要的飞书 API 权限：
- 如果只需要单聊，不需要申请群聊权限
- 如果不需要下载文件，不需要申请 `im:resource` 权限
- 如果不需要表情回应，不需要申请 `im:message.reaction:add` 权限

---

## 常见问题 (FAQ)

### Q: 为什么需要 `--dangerously-load-development-channels` 参数？

A: MCP Channel 协议目前处于研究预览阶段，需要通过这个隐藏参数显式启用。未来正式发布后可能不再需要此参数。

### Q: 支持多个飞书用户同时使用吗？

A: 技术上支持，但 Claude Code 一次只能处理一个会话。多个用户的消息会排队处理。不建议多人同时使用同一个 Claude Code 实例。

### Q: 飞书消息有长度限制吗？

A: 飞书文本消息没有明确的字符限制。桥接中设置了 4000 字符的分块阈值，超过后会自动分多条发送。

### Q: 可以发送图片给 Claude Code 吗？

A: 可以。发送图片后，桥接会自动下载图片到本地，并将文件路径告知 Claude Code。Claude Code 可以通过文件路径读取图片。

### Q: 群聊中必须 @机器人 吗？

A: 默认情况下是的。如果你申请了 `im:message.group_msg`（获取群组中所有消息）权限，则不需要 @。但这是一个敏感权限，需要管理员审批。

### Q: 支持飞书消息卡片吗？

A: 目前仅将卡片消息标记为 `[interactive card message]`，不解析卡片内容。Claude 的回复以纯文本格式发送。

### Q: 如何查看 Claude Code 的输出日志？

A: 启动时 Claude Code 的 stderr 会输出桥接日志。如果你使用 tmux 或 screen，可以在另一个终端窗口查看。

### Q: 重启 Claude Code 后飞书消息会丢失吗？

A: 不会。桥接使用 JSONL 日志记录所有接收到的消息，重启后会自动恢复未处理的消息。

### Q: 支持Markdown格式回复吗？

A: 目前 Claude 的回复以纯文本 (`text` 消息类型) 发送。飞书的纯文本消息不支持 Markdown 渲染。如果你需要富文本回复，可以扩展 `sendMessage()` 函数使用 `post` 消息类型。

---

## 故障排查

### 连通性诊断 (逐层排查)

消息链路涉及多个环节，按以下顺序逐步排查：

```
飞书 → WebSocket → channel-server.ts → MCP Channel → Claude Code → reply 工具 → 飞书
 ①        ②              ③                 ④              ⑤            ⑥         ⑦
```

#### 第 1 步: 验证凭据

```bash
cd /workspace/claude-code-feishu-bridge-plugin
cat <<'SCRIPT' | bun run -
const appId = process.env.FEISHU_APP_ID;
const appSecret = process.env.FEISHU_APP_SECRET;
const resp = await fetch("https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal", {
  method: "POST", headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ app_id: appId, app_secret: appSecret }),
});
const data = await resp.json();
if (data.code === 0) console.log("✓ 凭据有效");
else console.log("✗ 凭据无效:", data.msg);
process.exit(0);
SCRIPT
```

- **失败**: 检查 `.env` 中的 `FEISHU_APP_ID` 和 `FEISHU_APP_SECRET` 是否正确

#### 第 2 步: 验证 MCP 注册

```bash
claude mcp list
```

- **显示 `feishu: ✓ Connected`** → MCP 注册正确
- **显示 `No MCP servers configured`** → 运行 `claude mcp add -s user feishu -- bun run /完整路径/channel-server.ts`
- **显示 `✗ Failed to connect`** → 通常是因为 `.env` 未加载。脚本已内置从脚本目录自动加载 `.env`，确认 `.env` 文件存在于 `channel-server.ts` 同级目录

#### 第 3 步: 验证 WebSocket 事件接收

独立运行 channel-server，在飞书发送消息观察输出：

```bash
timeout 30 bun run channel-server.ts 2>&1
```

运行期间在飞书给机器人发一条消息，观察输出：

| 输出 | 含义 | 下一步 |
|------|------|--------|
| `feishu bridge started` + 无事件输出 | WebSocket 连上了但收不到事件 | → 第 4 步 |
| `[warn]: no im.chat.access_event.bot_p2p_chat_entered_v1 handle` | WebSocket 能收到事件，但没订阅消息事件 | → 第 5 步 |
| `FEISHU_APP_ID and FEISHU_APP_SECRET are required` | `.env` 未被加载 | → 检查 `.env` 是否与 `channel-server.ts` 在同一目录 |
| 无任何输出 | 启动失败 | → 检查 Bun 是否安装: `bun --version` |

#### 第 4 步: 飞书应用配置检查清单

如果 WebSocket 连接成功但收不到消息事件，逐项检查飞书开放平台 (open.feishu.cn) 配置：

| 检查项 | 位置 | 说明 |
|--------|------|------|
| 机器人能力已启用 | 应用功能 → 机器人 | 必须开启 |
| 事件订阅模式为「长连接」 | 事件与回调 → 订阅方式 | **不要选 HTTP 推送** |
| 已订阅 `im.message.receive_v1` | 事件与回调 → 事件列表 | 接收消息的必要事件 |
| 权限已开通 | 权限管理 | `im:message` (必填)、`im:message:send_as_bot` (必填)、`im:resource` (推荐) |
| 应用已发布 | 版本管理与发布 | 创建版本 → 提交 → 管理员审核通过 |
| 用户在可见范围内 | 版本管理 → 可用范围 | 发消息的用户必须在范围内 |

> ⚠️ 如果 SDK 输出 `receive events through persistent connection only available in...`，说明尚未切换为长连接模式。前往 开发者后台 → 事件与回调 → 订阅方式 → 选择「使用长连接接收事件」。

#### 第 5 步: 验证 Claude Code Channel 模式

确认使用正确的启动参数：

```bash
claude --dangerously-load-development-channels server:feishu --dangerously-skip-permissions
```

- `server:feishu` 中的 `feishu` 必须与 `claude mcp add` 注册的名称一致
- `--dangerously-skip-permissions` 让 Claude 自动发送回复，否则需要在终端手动确认

#### 第 6 步: 验证消息回复

启动 Claude Code 后发送消息，观察：
- 终端出现 `<channel source="feishu">` → 消息已到达 Claude Code
- 终端出现 `reply` 工具调用 → Claude 正在回复
- 飞书收到回复 → 完整链路正常
- 飞书未收到回复但工具已调用 → 检查 `im:message:send_as_bot` 权限

### 问题: 启动后没有 "feishu bridge started" 日志

**原因**: 环境变量未正确配置

**解决**:
1. 确认 `.env` 文件在项目根目录
2. 确认 `FEISHU_APP_ID` 和 `FEISHU_APP_SECRET` 值正确
3. 确认使用 `bun run channel-server.ts` 启动（脚本会自动从自身目录加载 `.env`）

### 问题: 飞书发消息但 Claude Code 没有反应

**排查步骤**:

1. **检查 WebSocket 连接**: stderr 中应该有 `feishu bridge started` 日志
2. **检查用户白名单**: `FEISHU_ALLOWED_USERS` 是否包含你的 `open_id`
3. **检查事件订阅**: 确认飞书开发者后台已订阅 `im.message.receive_v1`
4. **检查 Claude Code 参数**: 确认 `--dangerously-load-development-channels server:feishu` 参数存在
5. **检查 MCP 配置**: `~/.claude.json` 中的服务器名称必须与 `--dangerously-load-development-channels` 参数中的名称一致

### 问题: Claude 回复了但飞书没收到消息

**原因**: 通常是飞书 API 权限问题

**解决**:
1. 确认应用已开通 `im:message:send_as_bot` 权限
2. 确认应用已发布且审核通过
3. 确认机器人已在与用户的同一个会话中
4. 查看 stderr 日志中的错误信息

### 问题: 图片下载失败

**原因**: 权限不足或网络问题

**解决**:
1. 确认开通了 `im:resource` 权限
2. 确认 `FEISHU_IMAGE_DIR` 目录存在且可写
3. 确认资源文件未超过 100MB

### 问题: WebSocket 频繁断连重连

**原因**: 网络不稳定或飞书服务端问题

**解决**:
1. SDK 内置自动重连机制，一般不影响使用
2. 如果频繁断连，检查网络环境
3. 可以将 `loggerLevel` 改为 `Lark.LoggerLevel.debug` 获取更详细的连接日志

### 问题: Claude 回复内容被截断

**原因**: 消息过长被分块，或飞书消息渲染截断

**解决**:
- 长消息会自动分块发送（每块 4000 字符），检查是否有多条回复消息
- 如果内容确实被截断，可能是飞书客户端渲染限制，尝试在 PC 端查看

---

## 获取帮助

- **飞书开放平台文档**: https://open.feishu.cn/document/
- **飞书机器人开发教程**: https://open.feishu.cn/document/uAjLw4CM/uMzNwEjLzcDMx4yM3ATM/develop-an-echo-bot/introduction
- **Claude Code 文档**: https://docs.anthropic.com/en/docs/claude-code
- **MCP 协议规范**: https://modelcontextprotocol.io/
- **Lark SDK (GitHub)**: https://github.com/larksuite/node-sdk
