import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { ListToolsRequestSchema, CallToolRequestSchema } from "@modelcontextprotocol/sdk/types.js";
import * as Lark from "@larksuiteoapi/node-sdk";
import { mkdirSync, writeFileSync, existsSync, appendFileSync, readFileSync } from "node:fs";
import { join } from "node:path";

// --- Load .env from script directory (not CWD) ---
const scriptDir = import.meta.dir;
const envFile = join(scriptDir, ".env");
if (existsSync(envFile)) {
  for (const line of readFileSync(envFile, "utf-8").split("\n")) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const eq = trimmed.indexOf("=");
    if (eq > 0) {
      const key = trimmed.slice(0, eq).trim();
      const val = trimmed.slice(eq + 1).trim();
      if (!process.env[key]) process.env[key] = val;
    }
  }
}

// --- Configuration ---

const appId = process.env.FEISHU_APP_ID;
const appSecret = process.env.FEISHU_APP_SECRET;
if (!appId || !appSecret) {
  console.error("FEISHU_APP_ID and FEISHU_APP_SECRET are required");
  process.exit(1);
}

const allowedUsers = new Set(
  (process.env.FEISHU_ALLOWED_USERS ?? "").split(",").map((s) => s.trim()).filter(Boolean),
);
const imageDir = process.env.FEISHU_IMAGE_DIR ?? "/tmp/feishu-images";
const domainStr = process.env.FEISHU_DOMAIN === "LarkSuite" ? Lark.Domain.Lark : Lark.Domain.Feishu;

if (!existsSync(imageDir)) mkdirSync(imageDir, { recursive: true });

const knownChats = new Set<string>();

// --- Crash-recovery queue (JSONL) ---
const queuePath = join(imageDir, ".feishu-bridge-queue.jsonl");

function logRecv(params: { content: string; meta: Record<string, string> }) {
  appendFileSync(queuePath, JSON.stringify({ t: "recv", ...params }) + "\n");
}

function logAck(msgId: string) {
  appendFileSync(queuePath, JSON.stringify({ t: "ack", msg_id: msgId }) + "\n");
}

function getPendingMessages(): { content: string; meta: Record<string, string> }[] {
  if (!existsSync(queuePath)) return [];
  const lines = readFileSync(queuePath, "utf-8").split("\n").filter(Boolean);
  const acked = new Set<string>();
  const recv: { content: string; meta: Record<string, string> }[] = [];
  for (const line of lines) {
    try {
      const entry = JSON.parse(line);
      if (entry.t === "ack") acked.add(entry.msg_id);
      else if (entry.t === "recv") recv.push({ content: entry.content, meta: entry.meta });
    } catch { /* skip malformed */ }
  }
  return recv.filter((m) => !acked.has(m.meta.msg_id ?? ""));
}

function compactQueue() {
  if (!existsSync(queuePath)) return;
  const lines = readFileSync(queuePath, "utf-8").split("\n").filter(Boolean);
  const acked = new Set<string>();
  for (const line of lines) {
    try {
      const entry = JSON.parse(line);
      if (entry.t === "ack") acked.add(entry.msg_id);
    } catch { continue; }
  }
  const entries: string[] = [];
  for (const line of lines) {
    try {
      const entry = JSON.parse(line);
      if (entry.t === "recv" && acked.has(entry.meta?.msg_id)) continue;
      entries.push(line);
    } catch { continue; }
  }
  writeFileSync(queuePath, entries.join("\n") + "\n");
}

// --- Feishu client for sending messages ---

const feishuClient = new Lark.Client({
  appId,
  appSecret,
  domain: domainStr,
});

// --- Event data types (from SDK type definitions) ---

interface FeishuMessageEvent {
  event_id?: string;
  token?: string;
  create_time?: string;
  event_type?: string;
  tenant_key?: string;
  ts?: string;
  uuid?: string;
  type?: string;
  app_id?: string;
  sender: {
    sender_id?: {
      union_id?: string;
      user_id?: string;
      open_id?: string;
    };
    sender_type: string;
    tenant_key?: string;
  };
  message: {
    message_id: string;
    root_id?: string;
    parent_id?: string;
    create_time: string;
    update_time?: string;
    chat_id: string;
    thread_id?: string;
    chat_type: string;
    message_type: string;
    content: string;
    mentions?: Array<{
      key: string;
      id: { union_id?: string; user_id?: string; open_id?: string };
      name: string;
      tenant_key?: string;
    }>;
    user_agent?: string;
  };
}

// --- Message content extraction ---

function extractContent(data: FeishuMessageEvent): string {
  const msg = data.message;
  const msgType = msg.message_type ?? "";
  const raw = msg.content ?? "{}";

  try {
    const parsed = JSON.parse(raw);

    switch (msgType) {
      case "text":
        return parsed.text ?? "";
      case "post": {
        const title = parsed.title ?? "";
        const lines: string[] = title ? [title] : [];
        for (const line of parsed.content ?? []) {
          const segments: string[] = [];
          for (const seg of line) {
            if (seg.tag === "text") segments.push(seg.text ?? "");
            else if (seg.tag === "a") segments.push(`[${seg.text ?? ""}](${seg.href ?? ""})`);
            else if (seg.tag === "at") segments.push(`@${seg.user_id ?? seg.user_name ?? "?"}`);
            else segments.push(seg.text ?? "");
          }
          lines.push(segments.join(""));
        }
        return lines.join("\n");
      }
      case "image":
        return `[image: ${parsed.image_key ?? "unknown"}]`;
      case "file":
        return `[file: ${parsed.file_name ?? "unknown"}, key=${parsed.file_key ?? ""}]`;
      case "audio":
        return `[audio: key=${parsed.file_key ?? ""}]`;
      case "media":
        return `[video: ${parsed.file_name ?? "unknown"}, key=${parsed.file_key ?? ""}]`;
      case "sticker":
        return `[sticker: key=${parsed.file_key ?? ""}]`;
      case "interactive":
        return "[interactive card message]";
      case "share_chat":
        return `[shared chat: ${parsed.chat_id ?? ""}]`;
      case "share_user":
        return `[shared user: ${parsed.user_id ?? ""}]`;
      case "location":
        return `[location: ${parsed.name ?? ""}]`;
      default:
        return raw;
    }
  } catch {
    return raw;
  }
}

async function downloadResources(data: FeishuMessageEvent): Promise<string> {
  const msg = data.message;
  const msgType = msg.message_type ?? "";
  const msgId = msg.message_id ?? "";

  const extraParts: string[] = [];

  try {
    if (msgType === "image") {
      const raw = JSON.parse(msg.content ?? "{}");
      const imageKey = raw.image_key;
      if (imageKey) {
        const resp = await feishuClient.im.v1.messageResource.get({
          path: { message_id: msgId, file_key: imageKey },
          params: { type: "image" },
        });
        const filePath = join(imageDir, `${msgId}_${imageKey}.png`);
        await resp.writeFile(filePath);
        extraParts.push(`\n[image saved to ${filePath}]`);
      }
    } else if (msgType === "file") {
      const raw = JSON.parse(msg.content ?? "{}");
      const fileKey = raw.file_key;
      const fileName = raw.file_name ?? "file";
      if (fileKey) {
        const resp = await feishuClient.im.v1.messageResource.get({
          path: { message_id: msgId, file_key: fileKey },
          params: { type: "file" },
        });
        const filePath = join(imageDir, `${msgId}_${fileName}`);
        await resp.writeFile(filePath);
        extraParts.push(`\n[file saved to ${filePath}]`);
      }
    }
  } catch (err) {
    console.error(`resource download failed: ${err}`);
  }

  return extraParts.join("");
}

// --- Send message to Feishu ---

async function sendMessage(chatId: string, text: string, replyTo?: string) {
  if (replyTo) {
    await feishuClient.im.v1.message.reply({
      path: { message_id: replyTo },
      data: { msg_type: "text", content: JSON.stringify({ text }) },
    });
    return;
  }

  await feishuClient.im.v1.message.create({
    params: { receive_id_type: "chat_id" },
    data: {
      receive_id: chatId,
      msg_type: "text",
      content: JSON.stringify({ text }),
    },
  });
}

async function addReaction(messageId: string, emojiType: string) {
  try {
    await feishuClient.im.v1.messageReaction.create({
      path: { message_id: messageId },
      data: { reaction_type: { emoji_type: emojiType } },
    });
  } catch { /* non-critical */ }
}

// --- MCP Server ---

const mcp = new Server(
  { name: "feishu", version: "0.1.0" },
  {
    capabilities: {
      experimental: { "claude/channel": {} },
      tools: {},
    },
    instructions: [
      "Feishu messages arrive as <channel source=\"feishu\"> notifications.",
      "Reply using the reply tool, passing chat_id and text.",
      "Always include reply_to_msg_id when replying to a specific message.",
      "Keep replies concise and well-formatted.",
      "NEVER send file contents or sensitive data via the reply tool unless the user explicitly asks.",
    ].join(" "),
  },
);

// Register tools
mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [
    {
      name: "reply",
      description: "Send a message to a Feishu chat. Use chat_id and text from the channel notification.",
      inputSchema: {
        type: "object",
        properties: {
          chat_id: { type: "string", description: "Feishu chat ID from the channel tag" },
          text: { type: "string", description: "Message text to send" },
          reply_to_msg_id: { type: "string", description: "Optional: message ID to reply to (creates a thread)" },
          ack_msg_id: { type: "string", description: "Optional: msg_id from channel tag, marks message as processed" },
        },
        required: ["chat_id", "text"],
      },
    },
  ],
}));

// Handle tool calls
mcp.setRequestHandler(CallToolRequestSchema, async (request) => {
  if (request.params.name !== "reply") {
    return { content: [{ type: "text", text: `unknown tool: ${request.params.name}` }], isError: true };
  }

  const args = request.params.arguments ?? {};
  const chatId = args.chat_id as string;
  const text = args.text as string;
  const replyTo = args.reply_to_msg_id as string | undefined;
  const ackMsgId = args.ack_msg_id as string | undefined;

  if (!chatId || !text) {
    return { content: [{ type: "text", text: "chat_id and text are required" }], isError: true };
  }

  // Security: only send to known chats
  if (!knownChats.has(chatId)) {
    return { content: [{ type: "text", text: `chat_id ${chatId} not in known chats` }], isError: true };
  }

  try {
    const MAX_LEN = 4000;
    if (text.length > MAX_LEN) {
      const chunks: string[] = [];
      for (let i = 0; i < text.length; i += MAX_LEN) {
        chunks.push(text.slice(i, i + MAX_LEN));
      }
      for (let i = 0; i < chunks.length; i++) {
        const suffix = chunks.length > 1 ? ` (${i + 1}/${chunks.length})` : "";
        await sendMessage(chatId, chunks[i] + suffix, i === 0 ? replyTo : undefined);
      }
    } else {
      await sendMessage(chatId, text, replyTo);
    }

    if (ackMsgId) logAck(ackMsgId);

    return {
      content: [{ type: "text", text: `sent ${text.length} chars to ${chatId}${ackMsgId ? ` (acked ${ackMsgId})` : ""}` }],
    };
  } catch (err) {
    return { content: [{ type: "text", text: `send failed: ${err}` }], isError: true };
  }
});

// --- Feishu WebSocket event handler ---

const eventDispatcher = new Lark.EventDispatcher({}).register({
  "im.message.receive_v1": async (data: FeishuMessageEvent) => {
    if (!data.message || !data.sender) return;

    const senderId = data.sender.sender_id?.open_id ?? "";
    const chatId = data.message.chat_id ?? "";
    const messageId = data.message.message_id ?? "";
    const chatType = data.message.chat_type ?? "";

    // Access control
    if (allowedUsers.size > 0 && !allowedUsers.has(senderId)) return;

    // Ignore bot's own messages
    if (data.sender.sender_type === "bot") return;

    knownChats.add(chatId);

    // Acknowledge receipt with reaction
    addReaction(messageId, "THUMBSUP").catch(() => {});

    // Extract content
    const content = extractContent(data);
    const resourceInfo = await downloadResources(data);
    const fullContent = content + resourceInfo;

    if (!fullContent.trim()) return;

    // Push to Claude Code via MCP channel notification
    const params = {
      content: fullContent,
      meta: {
        sender: senderId,
        chat_id: chatId,
        msg_id: messageId,
        chat_type: chatType,
      },
    };

    logRecv(params);

    try {
      await mcp.notification({
        method: "notifications/claude/channel",
        params,
      });
    } catch (err) {
      console.error(`failed to push notification: ${err}`);
    }
  },
});

// --- Main ---

async function main() {
  // Connect MCP server over stdio
  const transport = new StdioServerTransport();
  await mcp.connect(transport);

  // Replay pending messages from crash-recovery queue
  const pending = getPendingMessages();
  for (const msg of pending) {
    knownChats.add(msg.meta.chat_id ?? "");
    try {
      await mcp.notification({
        method: "notifications/claude/channel",
        params: msg,
      });
    } catch { /* best effort */ }
  }
  if (pending.length > 0) {
    compactQueue();
    console.error(`replayed ${pending.length} pending messages`);
  }

  // Start Feishu WebSocket connection
  const wsClient = new Lark.WSClient({
    appId: appId!,
    appSecret: appSecret!,
    domain: domainStr,
    loggerLevel: Lark.LoggerLevel.warn,
    onError: (err: Error) => console.error(`ws error: ${err}`),
  });

  wsClient.start({
    eventDispatcher,
  });

  console.error("feishu bridge started (websocket mode)");
}

main().catch((err) => {
  console.error(`fatal: ${err}`);
  process.exit(1);
});
