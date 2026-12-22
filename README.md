# HUD Lite iOS

A SwiftUI companion to the 地球 Online survival guide. Open
`HUDLite.xcodeproj` in Xcode and run the HUDLite scheme on iOS 17 or later.

- **今日** shows the active mission, next action, acceptance criteria, time
  margin, and character check-in. The mission log tracks results, skills,
  and system improvements separately.
- **灵感** turns a note into a bounded experiment with a stop condition and
  an observable result.
- **消息** shows actionable mission alerts and crew items awaiting review.
- **锦囊** uses the active mission and today's check-in to pick a relevant tip.

Records are stored on the device. Crew progress and financial reserves
are entered manually. All monetary inputs for the reserve calculation
should use the same currency.

## Muse 协作

在 iPhone 的 iCloud Drive 新建一个专用文件夹（例如 HUD Muse）。
HUD 首页点「Muse」，选择该文件夹，再写入第一条请求。打开 Mac 上
同一个文件夹，把「把接入说明发给 Muse」的文字以及该文件夹位置
交给 Muse。首次处理后，在 HUD 的 Muse 页查看或刷新汇报。

Muse 读取 `hud-request.json`，将建议写到同目录的 `hud-result.json`。
新请求替换上一条请求，旧请求的结果不会被采纳。头部的请求 ID
用于匹配回传结果，响应 ID 用于防止重复采纳。只有点「采纳到主线」
才会更新下一步或卡点。主线在等待期间发生变化时，请重新发起请求。

需要循环汇报时，在 Muse 中为这项任务设定频率，并给出同一个文件夹。
约定每次读取最新请求，只在进度变化时写新响应。iOS 在打开 Muse 页
或该页回到前台时读回文件。定时执行由 Muse 提供，取决于 Muse 对
共享文件夹和已授权来源的访问。

## 私人 AI 后台

新增 Python 服务，支持 OpenAI Responses API、Muse 共享目录桥接、定时汇报和主线快照同步。App 在「今日 → Muse → 连接私人 AI 服务」配置服务地址和令牌。部署、权限和运行方式见 [backend/README.md](backend/README.md)。服务尚需自行部署和配置模型密钥或 Muse 运行器。
