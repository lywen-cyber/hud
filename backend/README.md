# Oucef 私人 AI 服务

服务接收 App 提交的主线快照，保存到 SQLite，并在服务运行期间执行一次或定期生成汇报。App 关闭后服务仍可运行。同步主线需要在 App 中点击，服务不会读取手机上的其他数据。

## 两种运行方式

- 默认使用 OpenRouter 的 GPT-4o-mini 生成结构化汇报。也可配置 OpenAI 直连。需要自己的 API 密钥，调用可能计费。模型只分析提交的文本，不会自动打开链接。
- Muse 文件桥将每次请求写入共享目录，等待 Muse 或你配置的运行器返回结果。需要另行配置能访问该目录的 Muse 运行器。此项目没有 Muse 官方直连凭据，也不会自动启动 Muse。

## 启动

使用 Python 3.10 或更新版本。服务默认监听本机 127.0.0.1:8765。

设置环境变量 OUCHEF_SERVICE_TOKEN（至少 32 个随机字符）和 OPENROUTER_API_KEY，然后运行

```sh
python3 backend/server.py
```

Muse 模式设置 OUCHEF_PROVIDER=muse 和 MUSE_BRIDGE_DIR（已存在的共享目录绝对路径），再运行相同命令。密钥通过安全的环境配置提供，勿提交到 Git。在 Lightsail 上部署时，key 与网站 /api/v1/chat 同源（服务器上的 openrouter-config.php），设进服务环境变量即可。

iPhone 连接需要可访问的 HTTPS 地址。将服务放在带 TLS 的反向代理后面，限制为私人网络访问，保留鉴权头。不要直接将明文 HTTP 端口暴露到公网。服务使用单个私人令牌，适用于单用户部署，暂不提供多用户隔离。数据库和 Muse 文件包含提交的内容，需自行保护和备份。

在 Oucef 打开今日页的 Muse → 连接私人 AI 服务，填写 HTTPS 根地址与服务令牌并保存。选择是否定期运行后点击发送。修改主线后可点击同步，下一次定时运行会使用新快照。停止任务会停止后续运行，已经发出的请求可能完成。

## Muse 文件协议

每次运行生成独立的 `<requestID>-<runID>.request.json`。让 Muse 读取它，将同名的 `.result.json` 原子写入同一目录。返回字段为 runID、requestID、responseID（新 UUID）、summary、next、obstacle、sources。next 和 obstacle 可为 null。sources 只能包含实际读取且出现在请求中的链接。服务等待最多 180 秒，超时记为失败。自行配置 Muse 的轮询或任务计划，并限制它的目录和来源权限。请求和结果文件由管理员按需清理。

## 测试

```sh
python3 -m unittest discover -s backend -v
```

测试使用本地模拟模型和 Muse 文件响应，不消耗 API 额度。真实模型调用和手机连接需要配置后验证。

## OpenRouter 默认配置

默认模型为 `openai/gpt-4o-mini`，服务使用 `OPENROUTER_API_KEY` 和 `OUCHEF_SERVICE_TOKEN`。可用 `OPENROUTER_MODEL` 覆盖模型。设置 `OUCHEF_PROVIDER=openai` 可切换回 OpenAI 直连，设置 `OUCHEF_PROVIDER=muse` 使用文件桥。

App 也支持个人 OpenRouter 密钥。进入今日页的 Muse → GPT-4o mini 密钥设置，密钥保存在设备钥匙串。创建主线时点击「GPT-4o mini 整理预览」会发送该任务文字至 OpenRouter（模型 openai/gpt-4o-mini，与服务端默认一致），整理结果先预览确认再保存，可能产生费用。服务端密钥和手机上的个人密钥相互独立。

## 任务操作：重试、同步、停止、删除

- **立即重试 / 立即运行**（`POST /v1/jobs/{id}/retry`）：失败、已停止或已完成的任务可马上再跑一次；定期任务同时恢复其定时。排队中/运行中返回 409。旧汇报保留到新结果出来，并带完成时间（`completedAt`）与运行 ID（`runID`），App 会标注为旧快照。
- **同步**（`PUT /v1/jobs/{id}`）：替换快照（含分析说明 note），可同时改 `intervalSeconds`。旧汇报不删除，标记 `resultStale`，App 显示「上次汇报（旧快照，时间）」。改间隔后下次运行不晚于新间隔。
- **停止**（`DELETE /v1/jobs/{id}`）：只停后续运行，服务端数据保留。
- **删除服务端数据**（`DELETE /v1/jobs/{id}?purge=1`）：真正删除任务行、快照与汇报，不可恢复，与停止、App 内「放弃本机跟踪」都不同。运行中返回 409，先停止并等它结束再删。
- 同一 `requestID` 并发创建是原子的：内容相同幂等返回同一任务，内容不同返回 409；数据库异常返回 503 JSON，不会断开连接。

## 错误分类

失败原因按类别存入 `errorCategory` 并给 App 对应文案：`auth`（密钥被拒）、`rate_limit`（限流/额度）、`timeout`、`network`、`bridge`（Muse 文件桥超时/无效）、`format`（模型返回格式异常）、`config`（服务端配置缺失）、`provider`、`unknown`。服务端 stderr 只记类别与模型服务 HTTP 状态码，绝不记密钥、输入或服务商原始报错；HTTP 访问日志保持关闭。定期任务某次失败时保留上次汇报（带其完成时间），定时继续。

## 成本上限

- 每次模型调用带 `max_output_tokens`（默认 1200，可用 `OUCHEF_MAX_OUTPUT_TOKENS` 调整，范围 64–8000）；模型响应体超过 256KB 直接按格式错误拒绝。响应里的数值型 `usage` 会随汇报保存，便于看用量。
- 定期汇报每次运行都可能计费；间隔越短费用越高。**建议给 HUD 服务单独开一个 OpenRouter 密钥并设额度上限**，与网站/个人密钥分开，泄露或失控时可单独吊销、单独看账单。手机端个人密钥与服务端密钥相互独立。
- 重启语义是 **at-least-once**：进程在运行中被杀，重启后该任务会重新排队，模型可能被调用两次、计费两次。已停止的任务重启后保持停止。

## 部署注意

- **单 worker**：一个进程独占数据库（文件锁强制），不要跑多副本/多进程指向同一数据库。
- 服务地址支持子路径：App 可填 `https://example.com/hud/`，反向代理把 `/hud/` 转发到本服务根路径即可（代理需剥离前缀）。
- 令牌须为 32+ 高熵字符，启动时会校验（重复词/低熵会被拒）。生成：`python3 -c 'import secrets; print(secrets.token_urlsafe(32))'`。
- 绑定非回环地址时启动会警告：这是明文 HTTP，必须放在 TLS 反向代理后面，不要把端口直接暴露公网。
- 启动时检查数据库目录/文件与 Muse 桥目录权限，组/其他用户可访问会警告（内容含私人快照，建议 700/600）。
- Muse 文件桥的请求/结果文件在成功和失败后都会删除，不在共享目录累积；运行器超时后迟到的结果文件可能残留，管理员定期清理 `*.result.json` 即可。桥结果的 `sources` 必须是请求 `sources` 的子集，App 端同样校验；`next`/`obstacle` 为空字符串时服务端归一化为 null，App 只在有非空建议时显示采纳按钮。

## 待验证

- 真实 OpenRouter 密钥的端到端调用（Responses API 兼容性、`max_output_tokens` 与 `usage` 字段形态）**待验证**：本批未做真实密钥测试，测试全部使用本地模拟。部署后请用真实密钥跑一次一次性任务确认。
- Swift 端（重试/删除按钮、子路径地址、旧快照标注）需在 Xcode 构建并真机/模拟器验证。
