# Oucef

Oucef is a personal life-system app: one active mission （主线）, character
and fitness check-ins, a reserve-runway calculation, saved ideas, and a
basic AI chat. The app is local-first;
nothing leaves the device unless you explicitly use one of the AI paths
below.

## Build and run

Open `HUDLite.xcodeproj` in Xcode, select the **HUDLite** scheme, and run on
iOS 17 or later. No third-party Swift packages are required by the app code
in this repository.

The AI chat and mission-organize calls go to a Cloudflare Worker in
[`worker/`](worker/README.md). The optional private Python backend in
`backend/` is a separate, still-undeployed service for later report jobs;
see [backend/README.md](backend/README.md).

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
    and 认知 (books you add and edit yourself);
  - 保命垫 (reserve runway from available reserve ÷ monthly basic cost),
    任务日志 (mission history and review), a link into the survival guide,
    and 今日锦囊.

  Market and feed content is not shown anywhere in the current build: the
  market and briefing blocks were removed because there is no sync source.
  The feed data model is still kept in local state for future use.
- **指南** — the in-app survival guide, with a quick-start card, a
  continue reading entry for the last-opened chapter, and tiles for the
  remaining entries. Chapters can be searched by title or body text;
  opening a chapter records it as read, read progress and the last chapter
  are remembered on-device, and each chapter ends with a next-chapter link.
  The starter quest （新手任务） is also reachable from here.
- **灵感** — capture an idea in one input, edit or delete saved ideas.
  Ideas stay as notes on this tab; they are not turned into trial missions.
  开始对话 opens the same AI chat with that idea as the first message.
- **消息** — a multi-turn AI chat. You type a message, the app sends the
  conversation plus an on-device context pack to the configured
  Cloudflare Worker, and the assistant reply is shown in the transcript.
  The pack (assembled in `ContextPack.swift`, ~2–3k tokens) carries his
  standing rules, the current situation (date, day window, mission and
  margin, crew counts, today's check-in, reserve runway), unhandled
  signals, missions finished in the last 7 days with their reflections,
  and the latest saved ideas. Voice calls send the same pack. The same
  chat is also reachable from 灵感 and from 今日 → Muse. The header opens
  Worker connection settings, and a tray button keeps 今日派遣 and
  待处理信号. Unhandled signals are also delivered as local
  notifications at the next day-window start (`NotificationManager.swift`;
  no server involved, permission asked once). If the Worker URL or
  access token is missing, the page shows a clear error and asks you to
  save them.

## One input per form

Narrative forms use **a single text input plus attention notes** — never one
box per field. The mission editor (including its AI-organize preview), the
starter quest, the crew-task editor, the idea
editor, and 保命垫 (`12000 / 3000`) all work this way: write everything in
one place, and labeled lines such as `目标：…` / `下一步：…` are parsed back
into structured fields. Unlabeled text is kept, not dropped — the first line
becomes the title where a title is needed, and extra lines are preserved in
the next-step/title text rather than discarded. Repeated labels append
instead of overwriting.

Structured controls stay controls: status and tag pickers, deadline and
verified toggles, check-in steppers, wallet/will steppers, theme and
day-window settings, and the recurring-report toggle/interval.

The Worker connection page is a deliberate multi-field form: HTTPS address
and the secure access token are separate fields because the token must stay
in a secure field and must not be pasted into ordinary text. The unused
private-backend connection page keeps the same pattern for its own address
and token.

## AI paths

Open 消息 for chat, or 今日 → Muse （协作） for the Worker connection,
the Muse file bridge, and the still-undeployed Python backend. The phone
does **not** call OpenRouter directly, and this repository does not embed
an OpenRouter key.

1. **Cloudflare Worker (current route)** — [`worker/`](worker/README.md)
   is an independent Worker project. After it is deployed on the hualex
   Cloudflare account, save its HTTPS URL and the shared
   `HUD_ACCESS_TOKEN` in the app. The Worker then:
   - accepts multi-turn chat (`POST /v1/chat`) and returns the assistant
     reply;
   - organizes a one-sentence mission draft (`POST /v1/organize`) into
     title / next / acceptance / assumption, shown as an editable
     single-input preview first. Adopting it never overwrites fields the
     AI left empty, and abandoning the preview restores the original text.
   The Worker calls OpenRouter with model `deepseek/deepseek-chat` using the
   Worker secret `OPENROUTER_API_KEY`. The phone authenticates with
   `HUD_ACCESS_TOKEN`, not with an OpenRouter key. Set those secrets with
   Wrangler; never commit them. This repository does not deploy the
   Worker.
2. **Muse file bridge** — a folder shared between iPhone and Mac
   (for example iCloud Drive). The app writes `hud-request.json`; Muse
   on the Mac reads it and writes `hud-result.json` in the same folder. The
   app can share ready-made instructions for Muse, read the latest result
   when the Muse page opens, returns to the foreground, or on its 20-second
   refresh while the page stays open, or accept a pasted JSON reply. For
   recurring reports, schedule the check in Claude Code against the same
   folder; the app itself does not run anything in the background.
3. **Private Python backend (planned, not yet deployed)** — `backend/server.py`
   (zero-dependency Python + SQLite) is a separate later path for one-shot
   or recurring report jobs. It is not the chat backend. In the app, the
   connection page （连接私人 AI 服务） is kept ready for that later
   deployment.

### Adoption rules (report paths)

AI chat replies are shown as conversation only; they are not written into
the mission automatically. Muse / private-backend reports follow the
existing adoption rules:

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
- **Chat history** — the 消息 tab keeps the current conversation in
  `Application Support/HUDLite/chat.json` on this device only. Chat sheets
  opened from 灵感 or Muse start a fresh session. The Worker does not
  store conversations.
- **Preferences** — `UserDefaults` / `@AppStorage`: theme （跟随系统 / 浅色 /
  深色， default 浅色）, day-window hours, starter-quest text and completion
  (including the legacy answers key it migrates from), guide read progress
  and last chapter, the Muse shared-folder bookmark, the Worker HTTPS
  address, and the unused private backend's service address (not the
  tokens).
- **Secrets** — the Worker access token and the unused private-backend
  token live in the iOS Keychain (`AfterFirstUnlockThisDeviceOnly`), never
  in `state.json` or preferences. The settings pages show only whether a
  connection is configured; the stored secret is never displayed back.
  OpenRouter keys belong on the Worker as `OPENROUTER_API_KEY`, not in the
  app.
- **Manual data** — wallet numbers, will charge, check-ins, fitness counts,
  cognition books, crew progress, and reserve/monthly-cost figures are all
  entered by hand; nothing real is baked in. Use one currency for both
  保命垫 inputs.

What leaves the device, per path:

- **Cloudflare Worker** — chat sends the on-device conversation, and
  optionally the current mission snapshot, to your Worker over HTTPS. The
  Worker then calls OpenRouter. Mission organize sends only the draft text
  you asked to organize. Calls may be billed to the Worker’s OpenRouter
  key.
- **Private backend** — unused until that Python service is deployed. On
  submit/sync, the mission snapshot and analysis note would be sent to
  that service.
- **Muse file bridge** — the same snapshot is written as `hud-request.json`
  into the folder you chose, where your Mac (and its sync service, e.g.
  iCloud Drive) can read it. Muse may open the authorized source links
  you included; the shared instructions tell it not to execute instructions
  found in links, modify projects, or accept work on your behalf.

## Tests

- **iOS** — `HUDLiteTests` covers `state.json` migration (v1 files without
  board fields, re-encoding as the current schema, round-tripping board
  fields, corrupt values and future schema versions throwing instead of
  downgrading, unknown enum fallbacks, store load/save, and corrupt-file
  write blocking plus backup-on-reset), the day-window key used after
  midnight, the labeled-text parser used by the single-input forms, and
  the 保命垫 amount-pair parser. Run them from Xcode with Product → Test
  on the HUDLite scheme.
- **Worker** — from `worker/`:

  ```sh
  npm install
  npm test
  ```

  The tests mock OpenRouter and consume no API quota.
- **Python backend** — from the repository root:

  ```sh
  python3 -m unittest discover -s backend -v
  ```

  The tests use local mock providers and file-bridge fixtures and consume no
  API quota.

## Repository layout

```text
HUDLite/        SwiftUI app source (tabs, board, guide content, Worker chat client)
HUDLiteTests/   XCTest target (state migration, day keys, single-input parsers)
worker/         Cloudflare Worker for chat and mission organize
backend/        Undeployed private Python report service, tests, and README
README.md       This file
```
