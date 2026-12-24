# HUD AI Worker

这是 HUD Lite 的独立 Cloudflare Worker 后端，用来承接手机上的多轮对话和一句话任务整理。它和 K 线试验站、公司愿景页不是同一个项目，也不复用那些 Worker。

当前仓库只包含可部署源码。**不要把密钥写进 Git，也不要提交 `.dev.vars`。** 本切片不负责真正部署。

## 接口

| 方法与路径 | 鉴权 | 用途 |
| --- | --- | --- |
| `GET /health` | 无 | 存活检查，返回 `{"ok":true,"service":"hud-ai"}` |
| `GET /v1/health` | Bearer `HUD_ACCESS_TOKEN` | App 测试地址和访问令牌 |
| `GET /v1/voice/channels` | Bearer `HUD_ACCESS_TOKEN` | 语音通道列表 |
| `POST /v1/voice/session` | Bearer `HUD_ACCESS_TOKEN` | 签发 AssemblyAI STT/TTS 临时令牌（voice_id aai-mengling） |
| `POST /v1/chat` | Bearer `HUD_ACCESS_TOKEN` | 多轮对话，返回 `{"reply":"...","actions":[...]}`；`Accept: text/event-stream` 时回 SSE 流式（`{"delta":"..."}` + 末尾 `{"done":true,"reply":"...","actions":[...]}`） |
| `POST /v1/auth/apple` | 无需令牌（登录接口） | 验 Apple identityToken（ES256 + JWKS），按 `sub` 认人，发 7 天短期凭证 `{"sessionToken":"...","expiresAt":"...","expiresIn":604800}` |
| `POST /v1/organize` | Bearer `HUD_ACCESS_TOKEN` | 一句话整理任务，返回 `title` / `next` / `acceptance` / `assumption` |
| `GET /v1/signals` | Bearer `HUD_ACCESS_TOKEN` | 读当前信号列表（过期自动过滤），返回 `{"signals":[...],"storage":"kv"}` |
| `POST /v1/signals` | Bearer `HUD_ACCESS_TOKEN` | 写/替换整个信号列表，返回 `{"ok":true,"count":n}` |
| `POST /v1/signals/ingest` | Bearer `HUD_ACCESS_TOKEN` | 按来源合并信号：`{"source":"mail","signals":[...]}` 只替换该来源的旧信号，不动其他来源 |
| `GET /v1/memory` | Bearer `HUD_ACCESS_TOKEN` | 读云端长期记忆列表 |
| `POST /v1/memory` | Bearer `HUD_ACCESS_TOKEN` | 追加一条记忆（App 确认后调用） |
| `DELETE /v1/memory/:id` | Bearer `HUD_ACCESS_TOKEN` | 删一条记忆 |

邮件信号由转发方 POST 到 ingest（source=`mail`）；行情信号由 Worker
cron 每小时自动拉 BTC 价格写入（source=`market`，公开 API 无密钥，
2 小时过期）。记忆存同一 KV 的 `memory` key。

信号由 masa 写、App 只读。一条信号只有六个字段：
`id`、`title`、`content`、`type`、`createdAt`、`expiresAt`（可为 null；
id/createdAt 缺省自动生成，title 必填）。存 Cloudflare KV（binding
`SIGNALS_KV`，key `signals`）：先 `npx wrangler kv namespace create SIGNALS_KV`，
把打印的 namespace id 填进 `wrangler.jsonc` 再部署。KV 没通时自动退到
内存存储（响应里 `storage:"memory"`），只够验证通路，isolate 重启就丢。

`POST /v1/chat` 请求体：

```json
{
  "messages": [
    {"role": "user", "content": "今天先做什么？"},
    {"role": "assistant", "content": "先看当前主线。"},
    {"role": "user", "content": "给我一个最小动作。"}
  ],
  "mission": {
    "title": "可选，当前主线标题",
    "next": "可选",
    "acceptance": "可选",
    "assumption": "可选",
    "obstacle": "可选",
    "status": "可选"
  }
}
```

`POST /v1/organize` 请求体：`{"text":"把要整理的一句话写在这里"}`。

缺少或错误的访问令牌返回 `401 {"error":"unauthorized"}`。Worker 未配置密钥时返回 `503 {"error":"missing_config"}`。

## 密钥

Worker 使用两个 secret，都不要写进 `wrangler.jsonc` 或源码：

| 名称 | 用途 |
| --- | --- |
| `OPENROUTER_API_KEY` | Worker 调用 OpenRouter，默认模型 `deepseek/deepseek-v4.1-flash` |
| `HUD_ACCESS_TOKEN` | 手机访问本 Worker 的共享令牌，不是 OpenRouter 密钥 |
| `ASSEMBLYAI_API_KEY` | 语音会话签发 AssemblyAI 临时令牌 |

生成访问令牌：

```sh
python3 -c 'import secrets; print(secrets.token_urlsafe(32))'
```

本地开发时，把同样的名字写进 `worker/.dev.vars`（该文件已被 gitignore）：

```
OPENROUTER_API_KEY=...
HUD_ACCESS_TOKEN=...
```

部署到 hualex Cloudflare 账户、作为独立 Worker 项目时，由部署的人自己执行：

```sh
cd worker
npm install
npx wrangler secret put OPENROUTER_API_KEY
npx wrangler secret put HUD_ACCESS_TOKEN
npx wrangler deploy
```

`wrangler secret put` 会立刻生成并发布一个新版本。上面的命令只是说明，本仓库的这次改动不会替你部署，也不会改现有 Cloudflare 项目。

建议给这个 Worker 单独开一个 OpenRouter 密钥并设额度上限，和网站密钥分开。

## 本地检查

```sh
cd worker
npm install
npm test
npx wrangler deploy --dry-run
```

单元测试会模拟 OpenRouter，不消耗额度。真实密钥的端到端调用要等 Worker 部署后再验证。

## App 连接

在 iOS 的「消息」页保存 Worker 的 HTTPS 地址和 `HUD_ACCESS_TOKEN`。地址形如 `https://hud-ai.<subdomain>.workers.dev`。访问令牌存在本机钥匙串，不会写进源码。
