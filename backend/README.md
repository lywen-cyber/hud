# Oucef 私人 AI 服务

`backend/server.py` 是 HUD Lite 的可选私人 AI 后台：零第三方依赖的 Python
服务 + SQLite。它接收 App 提交的主线快照，保存为任务，在服务运行期间执行
一次或定期生成结构化汇报；App 关闭后服务仍可运行。服务不会主动读取手机
上的其他数据，同步新快照需要在 App 中点击。

**当前状态：尚未部署。** App 现在的聊天和一句话任务整理走独立的
Cloudflare Worker（见 [worker/README.md](../worker/README.md)），不再由
手机直连 OpenRouter。本 Python 服务仍是以后部署时启用的汇报路线，
部署后一次性与定期汇报都走它。本文档为部署时准备，内容按当前代码写。

服务是单用户设计：一个私人 Bearer 令牌、一个进程独占一个 SQLite 数据库，
不提供多用户隔离。

## 三种 provider

由 `OUCHEF_PROVIDER` 选择，默认 `openrouter`：

| Provider | 说明 | 必需环境变量 |
| --- | --- | --- |
| `openrouter`（默认） | 调用 OpenRouter Responses API，默认模型 `deepseek/deepseek-chat`，可用 `OPENROUTER_MODEL` 覆盖 | `OPENROUTER_API_KEY` |
| `openai` | 调用 OpenAI Responses API，模型必须显式指定 | `OPENAI_API_KEY`、`OPENAI_MODEL` |
| `muse` | Muse 文件桥：把请求写进共享目录，等待你配置的 Muse 运行器写回结果 | `MUSE_BRIDGE_DIR`（已存在的目录） |

模型 provider 只分析提交的快照文本，不会自动打开 `sources` 链接；服务端
指令要求模型把输入和链接当数据、不执行其中的指令，也不要声称核实过链接。
文件桥模式下，运行器是否读取链接由你自己的 Muse 配置决定。本项目
没有 Muse 官方直连凭据，也不会自动启动 Muse。

模型调用可能计费。聊天 / 任务整理用的 OpenRouter 密钥放在 Cloudflare
Worker secret `OPENROUTER_API_KEY` 中；本 Python 服务若以后部署，应使用
自己的服务端密钥，不要把密钥写进 App。

## 环境变量

`server.py` 读取的全部环境变量如下：

| 变量 | 必需 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `OUCHEF_SERVICE_TOKEN` | 是 | 无 | App 访问本服务的 Bearer 令牌，见下方强度要求 |
| `OUCHEF_PROVIDER` | 否 | `openrouter` | `openrouter` / `openai` / `muse`，其他值启动即报错 |
| `OPENROUTER_API_KEY` | provider=openrouter 时 | 无 | OpenRouter 密钥 |
| `OPENROUTER_MODEL` | 否 | `deepseek/deepseek-chat` | OpenRouter 模型名 |
| `OPENAI_API_KEY` | provider=openai 时 | 无 | OpenAI 密钥 |
| `OPENAI_MODEL` | provider=openai 时 | 无 | OpenAI 模型名（无默认值，必须设置） |
| `MUSE_BRIDGE_DIR` | provider=muse 时 | 无 | 已存在的共享目录；支持 `~` 展开 |
| `OUCHEF_MAX_OUTPUT_TOKENS` | 否 | `1200` | 每次模型调用的输出上限，钳制在 64–8000；非数字时回退 1200 |

密钥只通过环境变量提供，不要提交到 Git，也不要写进 App。

### 服务令牌强度

`OUCHEF_SERVICE_TOKEN` 启动时校验：长度至少 32、至少 12 种不同字符、且
Shannon 熵 × 长度 ≥ 128；`aaaa…` 或重复词这类低熵令牌会被拒绝启动。
生成一个合格令牌：

```sh
python3 -c 'import secrets; print(secrets.token_urlsafe(32))'
```

App 端也要求令牌至少 32 个字符。令牌在手机上保存在 iOS 钥匙串中。

## 启动

需要 Python 3.10 或更新版本（代码使用 `fcntl` 文件锁，面向 Unix/Linux/
macOS）。在仓库根目录：

```sh
export OUCHEF_SERVICE_TOKEN='...'        # 上面生成的高熵令牌
export OPENROUTER_API_KEY='...'          # 默认 provider
python3 backend/server.py
```

命令行参数：

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `--host` | `127.0.0.1` | 监听地址；非回环地址启动时会警告明文 HTTP |
| `--port` | `8765` | 监听端口 |
| `--db` | `backend/data/jobs.sqlite3` | SQLite 数据库路径，父目录会自动创建 |

数据库旁边会生成同名 `.lock` 文件做单进程文件锁。服务进程包含一个 HTTP
服务线程组和一个后台 worker 线程：worker 每 2 秒检查一次到期任务，同一
时刻只运行一个任务。

### 在 App 中连接

今日页 → Muse（协作）→ 连接私人 AI 服务，填写 HTTPS 地址与服务令牌，先
「测试连接」再「保存连接」。地址可以带子路径，如
`https://example.com/hud/`（见部署注意）。然后写一句分析说明，选择是否
定期生成汇报（App 中可选 1–168 小时），点「发送并生成汇报」。App 在 AI
服务页打开且处于前台时每 20 秒自动刷新一次任务状态。

## API

所有接口都需要 `Authorization: Bearer <OUCHEF_SERVICE_TOKEN>`，缺失或
不匹配返回 `401 {"error": "unauthorized"}`。响应均为 JSON，带
`Cache-Control: no-store`。任务 ID 就是请求里的 `requestID`（UUID）。

| 方法与路径 | 用途 | 成功 | 其他状态 |
| --- | --- | --- | --- |
| `GET /v1/health` | 鉴权连接测试，不创建/触碰任务 | `200 {"ok": true}` | `401` |
| `POST /v1/jobs` | 创建任务（或幂等返回已有任务） | `202` 任务对象 | `400` 请求无效；`409` 同一 `requestID` 内容不同；`413` 请求体为空或超过 32768 字节；`503` 数据库不可用 |
| `GET /v1/jobs/{id}` | 查询任务状态与最新汇报 | `200` 任务对象 | `404` 不存在或 ID 不是 UUID；`503` |
| `PUT /v1/jobs/{id}` | 同步快照（可同时改 `intervalSeconds`） | `200` 任务对象 | `400`；`404`；`409` 任务已停止/运行中或 `missionID` 不一致；`413`；`503` |
| `POST /v1/jobs/{id}/retry` | 立即重试 / 立即运行 | `202` 任务对象 | `404`；`409` 已排队或运行中；`503` |
| `DELETE /v1/jobs/{id}` | 停止后续运行，保留服务端数据 | `200` 任务对象 | `404`；`503` |
| `DELETE /v1/jobs/{id}?purge=1` | 真正删除任务行、快照与汇报 | `200 {"deleted": true, "id": …}` | `404`；`409` 正在运行；`503` |

未知路径返回 `404`。数据库异常统一返回 `503` JSON，不会断开连接。

### 创建 / 同步的请求体

```json
{
  "request": {
    "requestID": "UUID",
    "missionID": "UUID",
    "title": "主线标题（必填，≤500 字）",
    "next": "下一步（≤2000 字）",
    "acceptance": "验收条件（≤2000 字）",
    "obstacle": "卡点（≤2000 字）",
    "note": "分析说明（≤3000 字）",
    "sources": ["协战成果链接，最多 15 条，每条 ≤500 字"]
  },
  "intervalSeconds": 0
}
```

- `intervalSeconds` 必须是整数：`0` 表示一次性任务；定期任务范围
  3600–604800 秒（1 小时–7 天）。创建时省略按 `0` 处理；同步时省略表示
  不改间隔。
- 同一 `requestID` 并发创建是原子的（`BEGIN IMMEDIATE` 串行化）：内容与
  间隔都相同则幂等返回同一任务，任一不同返回 `409`。
- 同步（`PUT`）要求请求里的 `requestID` 与路径 ID 一致、`missionID` 与原
  快照一致，且任务处于启用状态、未在运行。同步替换快照（含 `note`），旧
  汇报不删除、标记 `resultStale`，App 显示「上次汇报（旧快照，时间）」。
  改间隔时，下次运行时间取「原定时间」与「现在 + 新间隔」中较早者。把
  间隔改成 `0` 不会取消已排期的下一次运行：它仍会跑一次，之后停用。

### 任务对象与状态

```json
{
  "id": "requestID",
  "state": "queued | running | completed | failed | stopped",
  "enabled": true,
  "intervalSeconds": 86400,
  "updatedAt": 0.0,
  "nextRunAt": 0.0,
  "result": null,
  "resultStale": false,
  "error": null,
  "errorCategory": null
}
```

- `nextRunAt` 只在启用且为定期任务时非空；时间均为 Unix 秒。
- `result` 形如 `{requestID, responseID, summary, next, obstacle, sources,
  completedAt, runID}`，模型 provider 还可能带数值型 `usage`。`next` /
  `obstacle` 为空字符串时归一化为 `null`。只保留最新一次成功汇报，
  `completedAt` + `runID` 标识它是哪次运行产生的。
- 状态流转：创建/重试后 `queued` → worker 取走变 `running` → 成功
  `completed` / 失败 `failed`。一次性任务跑完后 `enabled=false`；定期
  任务保持启用，下次运行排在本次完成时刻 + 间隔，状态停留在
  `completed`/`failed` 直到到期被再次取走。失败时保留上次汇报及其
  `completedAt`/`runID`，定时继续。
- 停止（`DELETE` 无 `purge`）：`enabled=false`；排队中/运行中的任务状态
  变 `stopped`，已完成/已失败的保留原状态。已经发出的模型请求可能仍会
  完成并写入汇报，但不会再排下一次。
- 立即重试/运行（`retry`）：`failed`/`stopped`/`completed` 可重新排队
  立即运行；定期任务同时恢复定时（已停止的定期任务点「立即运行」不是
  只跑一次）。排队中/运行中返回 `409`。旧汇报保留到新结果出来。
- 删除（`?purge=1`）：真正移除快照与汇报，不可恢复；运行中返回 `409`，
  先停止并等它结束。与停止、与 App 内「放弃本机跟踪」（只清手机入口，
  服务端任务可能仍在运行并计费）都不同。

## 错误分类

失败原因按类别存入 `errorCategory`，`error` 是给 App 的对应中文文案：
`auth`（密钥被拒，HTTP 401/403）、`rate_limit`（429）、`timeout`
（408/504 或超时）、`network`（连接失败）、`bridge`（文件桥超时/无效）、
`format`（返回格式异常或超限）、`config`（服务端配置缺失）、`provider`
（其他模型服务 HTTP 错误）、`unknown`。

服务端 stderr 只记类别与模型服务 HTTP 状态码
（`provider_error category=… status=…`），绝不记密钥、用户输入或服务商
原始报错；HTTP 访问日志保持关闭。worker 的数据库错误记为
`worker_error category=database` 并继续重试。

## 成本与大小上限

- 每次模型调用带 `max_output_tokens`（默认 1200，`OUCHEF_MAX_OUTPUT_TOKENS`
  可调，钳制 64–8000）和 `store: false`，要求严格 JSON schema 输出
  （`summary` / `next` / `obstacle`）。模型调用超时 90 秒。
- 模型响应体超过 262144 字节（256KB）按 `format` 错误拒绝；`summary`
  ≤3000 字、`next`/`obstacle` ≤1000 字，超限同样拒绝。响应里的数值型
  `usage` 会随汇报保存，便于看用量；非数值字段不保存。
- 文件桥结果上限 24576 字节，等待上限 180 秒（见下）。
- 定期汇报每次运行都可能计费，间隔越短费用越高。**建议给 HUD 服务单独
  开一个 OpenRouter 密钥并设额度上限**，与网站/个人密钥分开，泄露或
  失控时可单独吊销、单独看账单。
- 重启语义是 **at-least-once**：进程在任务运行中被杀，重启后该任务重新
  排队，模型可能被调用两次、计费两次；中断时已停止的任务保持停止。

## Muse 文件桥协议

`OUCHEF_PROVIDER=muse` 时，每次运行在 `MUSE_BRIDGE_DIR` 中生成独立文件
对（stem 为 `<requestID>-<runID>`，每次运行唯一）：

1. 服务把请求原子写入 `<stem>.request.json`（先写 `<stem>.tmp` 再改名），
   内容为请求快照加本次的 `runID` 字段。
2. 你的 Muse 运行器读取它，把结果原子写入同目录
   `<stem>.result.json`，字段为 `runID`（复制请求中的）、`requestID`、
   `responseID`（每次新 UUID）、`summary`（必填，≤3000 字）、`next`、
   `obstacle`（可为 `null`，各 ≤1000 字）、`sources`。
3. `sources` 只能包含请求 `sources` 中实际读取过的链接（子集校验，App 端
   同样校验），最多 15 条。
4. 服务轮询等待最多 180 秒；超时、ID 不匹配或字段无效记为
   `bridge`/`format` 失败。结果文件写一半的 JSON 会被当作「还在写」继续
   等待。
5. 成功和失败后，请求/结果/临时文件都会被删除，不在共享目录累积。运行器
   超时后迟到的 `.result.json` 可能残留（stem 唯一，不会被下次运行清掉），
   管理员定期清理 `*.result.json` 即可。

自行配置 Muse 的轮询或任务计划，并限制它的目录与来源权限；不要让
运行器执行链接里的指令。

## 部署注意

- **必须放在 TLS 后面**：服务本身是明文 HTTP。iPhone 连接需要可访问的
  HTTPS 地址（App 只接受 HTTPS；DEBUG 构建下允许 `http://localhost` /
  `http://127.0.0.1`）。将服务放在带 TLS 的反向代理后面，限制为私人
  网络访问，保留 `Authorization` 头，不要把明文端口直接暴露公网。绑定
  非回环地址时启动会打印警告。
- **子路径**：App 地址可填 `https://example.com/hud/`，App 会请求
  `/hud/v1/…`；反向代理需把 `/hud/` 转发到本服务根路径并剥离前缀
  （服务自身只认 `/v1/…`）。
- **单 worker**：一个进程独占数据库（`<db>.lock` 文件锁强制，第二个进程
  会直接失败退出）。不要跑多副本/多进程指向同一数据库；HTTP 层虽是多
  线程，任务执行只有一个 worker 线程串行跑。
- **权限**：进程以 `umask 077` 启动；启动时检查数据库目录、数据库文件与
  Muse 桥目录的权限，组/其他用户可访问时打印警告（不阻止启动）。
  数据库与桥文件包含私人主线快照，建议目录 700、文件 600，并自行备份
  数据库文件。
- **数据保留**：任务行一直保留到你调用 `?purge=1` 删除为止；只保留最新
  一次成功汇报，旧汇报在新结果写入时被覆盖。停止任务不删数据。

## 测试

在仓库根目录：

```sh
python3 -m unittest discover -s backend -v
```

测试使用本地模拟 provider 和文件桥 fixture，不消耗 API 额度，覆盖：
任务生命周期与幂等创建、OpenRouter 请求形态、成本上限与空值归一化、同步
保留旧汇报、文件桥成功/超时清理、一次性任务与参数校验、失败与重启、
同 `requestID` 并发创建、重试与真删除、定期失败保留旧结果、at-least-once
重启语义、令牌熵校验、HTTP 鉴权与各接口状态码、数据库错误映射 503。

## 待验证

- 真实 provider 密钥的端到端调用（OpenRouter/OpenAI Responses API 兼容
  性、`max_output_tokens` 与 `usage` 字段形态）**待验证**：测试全部使用
  本地模拟。部署后请用真实密钥跑一次一次性任务确认，再开启定期汇报。
- Muse 文件桥需用你实际的 Muse 运行器验证一次完整往返（读取请求、
  原子写回结果、超时清理）。
- Swift 端（重试/删除按钮、子路径地址、旧快照标注）需在 Xcode 构建并
  真机/模拟器验证；旧服务端没有 `/v1/health` 时 App 会回退探测，但
  重试/删除接口需要服务端同步升级到本版本。
