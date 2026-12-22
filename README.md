# HUD Lite iOS

HUD Lite is a SwiftUI companion to the 地球 Online survival guide. It turns
the guide into a daily operating board: one active mission （主线）, character
and fitness check-ins, a reserve-runway calculation, ideas that can become
bounded trial missions, and optional AI reports. The app is local-first;
nothing leaves the device unless you explicitly use one of the AI paths
below.

## Build and run

Open `HUDLite.xcodeproj` in Xcode, select the **HUDLite** scheme, and run on
iOS 17 or later. No third-party Swift packages are required by the app code
in this repository.

The optional private AI backend is a separate Python service; see
[backend/README.md](backend/README.md).

## Four tabs

The floating bottom tab bar switches between **今日 / 指南 / 灵感 / 消息**.
All four tabs stay mounted, so drafts, scroll position, and the guide
navigation stack survive tab switches. An unread dot on 消息 means there is
an unread feed item or an unread mission/crew alert.

- **今日** — the daily board, top to bottom:
  - wallet strip (gold / diamonds and the clock; tap to set the numbers)
    and configurable day-window progress (default 12:00 → next day 04:00;
    theme and window are under 外观， top-right);
  - the starter quest （新手任务） before the mission card on first run; after
    completion the same card becomes 查看规划， so the plan stays reachable;
  - the active mission （主线任务） with 查看 / 编辑， 协战 (crew tasks for the
    mission, including how many await review), and 收尾 actions. A finished
    mission offers 设定下一条主线 directly instead of becoming a dead end;
  - 角色状态 check-in （生命 / 体力 / 精神， today's plan, training note, and
    exercise counts);
  - the **Oucef cool proud** will banner (tap to set the 0–5 will charge),
    the 生存 fitness grid （深蹲 / 推肩 / 俯卧撑 / 单臂划船 sets plus 5 分钟
    空击； tapping a cell records one more set, 打卡 opens the full editor),
    行情 (BTC 永续 snapshot), 认知 (books you add and edit yourself), and a
    简报与动态 preview;
  - 保命垫 (reserve runway from available reserve ÷ monthly basic cost),
    任务日志 (mission history and review), a link into the survival guide,
    and 今日锦囊.

  行情 and 简报与动态 are display surfaces for data already present in local
  state. The current app code has no built-in market/feed sync writer, so a
  fresh install shows them as unsynced; when both are empty they collapse
  into one tappable row that opens the AI connection settings instead of
  showing dead cards. Connecting an AI path below does not by itself populate
  market or feed data.
- **指南** — the v6 survival guide （生存地图）, with 11 entries in total: the
  速通卡， 登录界面：服务器底层规则， eight numbered chapters （第一章 through
  第八章）, and the 附录：工具箱. The guide home shows the 速通卡， a
  继续阅读 entry for the last-opened chapter, and tiles for the remaining
  entries. Chapters can be searched by title, display name, or body text;
  opening a chapter records it as read （已读 x/11), read progress and the
  last chapter are remembered on-device, and each chapter ends with a
  下一章 link (the last entry ends the guide). The starter quest （新手任务）
  is also reachable from here.
- **灵感** — capture an idea in one input, edit or delete saved ideas, and
  turn one into a bounded trial mission （试探任务） by writing the minimum
  action, the input cap / stop condition, and what result to observe.
  Converted ideas link back to the mission they created.
- **消息** — 今日派遣 (the next action implied by the current mission, or a
  direct 设定主线 / 设定下一条主线 entry when there is no active mission),
  简报与动态 (briefing / X 动态 / 财经快讯 / CME 候选池 items already in local
  state; tapping one marks it read and opens its detail, including body and
  original link when present), and 待处理信号 (deadline-margin warnings,
  blocked missions, and crew tasks awaiting review; crew alerts open the
  crew list directly). When there are no alerts, the section says so instead
  of disappearing.

## One input per form

Narrative forms use **a single text input plus attention notes** — never one
box per field. The mission editor (including its AI-organize preview), the
starter quest, the trial-mission form, the crew-task editor, the idea
editor, and 保命垫 (`12000 / 3000`) all work this way: write everything in
one place, and labeled lines such as `目标：…` / `下一步：…` are parsed back
into structured fields. Unlabeled text is kept, not dropped — the first line
becomes the title where a title is needed, and extra lines are preserved in
the next-step/title text rather than discarded. Repeated labels append
instead of overwriting.

Structured controls stay controls: status and tag pickers, deadline and
verified toggles, check-in steppers, wallet/will steppers, theme and
day-window settings, and the recurring-report toggle/interval.

The one deliberate multi-field form is the private-backend connection page:
service address, secure access token, and the analysis note are separate
fields because the token must stay in a secure field and must not be pasted
into ordinary text. The OpenRouter API key likewise has its own secure
field.

## Three AI paths

Open 今日 → Muse （协作） to reach all three. The current route is direct
OpenRouter; the private backend is planned but **not yet deployed**.

1. **Direct OpenRouter (current route)** — when creating a mission, the
   app calls `openai/gpt-4o-mini` directly from the phone to organize the
   draft text into title / next step / acceptance / assumption. The result
   is shown as an editable single-input preview first; adopting it never
   overwrites fields the AI left empty, and abandoning the preview restores
   your original text. The API key lives in the Keychain; deleting it in
   settings writes a tombstone so organizing really stops, even on builds
   with a prefilled default key (a prefilled key ships inside the app and
   can be extracted from the IPA — revoking it at OpenRouter is the only
   complete kill switch). Recurring reports are not part of this path;
   they arrive with the private backend below.
2. **Muse file bridge** — a folder shared between iPhone and Mac
   (for example iCloud Drive). The app writes `hud-request.json`; Muse
   on the Mac reads it and writes `hud-result.json` in the same folder. The
   app can share ready-made instructions for Muse, read the latest result
   when the Muse page opens, returns to the foreground, or on its 20-second
   refresh while the page stays open, or accept a pasted JSON reply. For recurring reports, schedule the check in Claude
   Code against the same folder; the app itself does not run anything in the
   background.
3. **Private AI backend (planned, not yet deployed)** — `backend/server.py`
   (zero-dependency Python + SQLite) will run one-shot or recurring report
   jobs server-side while the phone app is closed, once it is deployed.
   The default provider is OpenRouter with model `openai/gpt-4o-mini`; the
   backend can also be configured for OpenAI direct or the Muse file
   bridge (see [backend/README.md](backend/README.md)). In the app, the
   connection page （连接私人 AI 服务） is kept ready for deployment:
   configure the HTTPS address (a subpath such as
   `https://example.com/hud/` is supported) and token, test the
   connection, then submit the current mission with an analysis note and
   an optional recurring interval (1–168 hours in the app). From the same
   page you can refresh, sync the current mission snapshot to the next
   run, run/retry immediately, stop future runs, delete the server-side
   data, or abandon local tracking (which leaves the server job
   untouched). Syncing keeps the previous report and labels it as an old
   snapshot.

### Adoption rules (all paths)

AI output is never applied silently:

- Backend and file-bridge reports only change the mission when you tap
  采纳到主线， and the button is only offered when the report contains a
  non-empty next-step or obstacle suggestion.
- A report is tied to the mission snapshot it was produced from (title, next
  step, acceptance, obstacle). If the mission changed or was finished while
  waiting, adoption is rejected as stale — send a new request. Each response
  ID can be adopted at most once.
- Adopting writes only the suggested next step and/or obstacle; a non-empty
  obstacle suggestion also marks the mission 卡住了.
- Report sources must be a subset of the crew result links sent with the
  request; anything else is rejected as an invalid reply.

## Data storage and privacy

Everything is on-device unless you explicitly use an AI path or open a feed
link.

- **App state** — `Application Support/HUDLite/state.json`, currently schema
  version 2. Files from older builds (no `schemaVersion`, missing board
  fields) decode tolerantly with defaults and are rewritten as v2 on the
  next save; unknown enum values fall back to defaults. A corrupt file, or
  one written by a newer schema, blocks writes instead of being silently
  overwritten: the banner offers 导出原文件 (share/export the original) and
  重置本地记录， which renames the original to a `state-backup-…json` backup
  before starting fresh. Writes are queued on a serial background queue and
  flushed when the app leaves the foreground.
- **Preferences** — `UserDefaults` / `@AppStorage`: theme （跟随系统 / 浅色 /
  深色， default 浅色）, day-window hours, starter-quest text and completion
  (including the legacy answers key it migrates from), guide read progress
  and last chapter, the Muse shared-folder bookmark, and the private
  backend's service address (not the token).
- **Secrets** — the OpenRouter API key and the private-backend token live in
  the iOS Keychain (`AfterFirstUnlockThisDeviceOnly`), never in
  `state.json` or preferences. The settings pages show only whether a key
  is configured; the stored secret is never displayed back.
- **Manual data** — wallet numbers, will charge, check-ins, fitness counts,
  cognition books, crew progress, and reserve/monthly-cost figures are all
  entered by hand; nothing real is baked in. Use one currency for both
  保命垫 inputs. Market and feed content is only displayed if it already
  exists in local state (see the note under 今日）.

What leaves the device, per path:

- **Private backend** — on submit/sync, the mission snapshot (mission and
  request IDs, title, next step, acceptance, obstacle), your analysis note,
  and up to 15 crew result links are sent over HTTPS to your service and
  stored in its SQLite database. The configured model provider then receives
  that request JSON. Model providers do not browse the links; the backend
  instructs the model to treat input and links as data, not instructions.
  停止 keeps the server data; 删除服务端数据 removes it; 放弃本机跟踪 only
  removes the phone's pointer to the job.
- **Muse file bridge** — the same snapshot is written as `hud-request.json`
  into the folder you chose, where your Mac (and its sync service, e.g.
  iCloud Drive) can read it. Muse may open the authorized source links
  you included; the shared instructions tell it not to execute instructions
  found in links, modify projects, or accept work on your behalf.
- **Direct OpenRouter** — only the mission draft text you asked to organize,
  sent to OpenRouter with your personal key (`store: false`,
  `max_output_tokens: 700`). Calls may be billed to that key.
- **Feed links** — open in the browser only when you tap 打开原文链接.

## Tests

- **iOS** — `HUDLiteTests` covers `state.json` migration (v1 files without
  board fields, re-encoding as the current schema, round-tripping board
  fields, corrupt values and future schema versions throwing instead of
  downgrading, unknown enum fallbacks, store load/save, and corrupt-file
  write blocking plus backup-on-reset), the labeled-text parser used by the
  single-input forms, and the 保命垫 amount-pair parser. Run them from Xcode
  with Product → Test on the HUDLite scheme.
- **Backend** — from the repository root:

  ```sh
  python3 -m unittest discover -s backend -v
  ```

  The tests use local mock providers and file-bridge fixtures and consume no
  API quota. Real-key end-to-end calls still need verification after
  deployment; see the 待验证 section in
  [backend/README.md](backend/README.md).

## Repository layout

```text
HUDLite/        SwiftUI app source (tabs, board, guide content, AI clients)
HUDLiteTests/   XCTest target (state migration, single-input parsers)
backend/        Private AI service (server.py), its tests, and its README
README.md       This file
```
