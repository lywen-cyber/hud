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
