# HUD Lite iOS

A SwiftUI companion to the 地球 Online survival guide. Open
`HUDLite.xcodeproj` in Xcode and run the HUDLite scheme on iOS 17 or later.

Four tabs: **今日 / 指南 / 灵感 / 消息**.

- **今日** — the daily board: wallet strip (gold / diamonds, tap to set),
  configurable day-window progress (default 12:00 → next day 04:00; change
  it under 外观， top-right), the starter quest on first run (shown before
  the mission card), the active mission （主线任务）, character check-in
  （生命 / 体力 / 精神）, will charge （意志充能）, fitness grid （生存）,
  market card （行情， BTC 永续， empty until synced), cognition books
  （认知）, a 简报与动态 preview, 保命垫 (reserve runway), 任务日志， and
  今日锦囊. When nothing has synced yet, 行情 + 简报与动态 collapse into
  one tappable row that opens the AI connection settings instead of
  showing dead cards.
- **指南** — the v6 survival guide （生存地图）: 速通卡， eight chapters,
  and the 工具箱 appendix. Chapters can be searched by title or body
  text, read progress is remembered on-device （已读 x/11), the last-read
  chapter can be resumed from the guide home, and each chapter ends
  with a 下一章 link. The starter quest （新手任务） also lives here.
- **灵感** — capture a note, then turn it into a bounded trial mission.
- **消息** — 今日派遣 (what to do next), 简报与动态 (briefing / X /
  flash / CME feed, empty until synced), and 待处理信号 (mission alerts
  and crew items awaiting review). Unread signals show a dot on the tab.

## One input per form

Narrative forms use **a single text input plus attention notes** — never
one box per field. The mission editor, starter quest, trial mission,
crew task, and 保命垫 all work this way: write everything in one place
(labeled lines like `目标：…` / `下一步：…` are parsed back into fields;
unlabeled text is kept, not dropped). Pickers, steppers, and toggles
(status, deadline, counts) stay as controls. The only multi-field form
is the backend connection page (service address + secure token + note),
because the token must stay in a secure field.

## Three AI paths

In priority order:

1. **Private AI backend (primary)** — `backend/server.py` (Python +
   SQLite) runs jobs server-side, default model `openai/gpt-4o-mini`
   via OpenRouter. Configure address + token in 今日 → Muse → 连接私人
   AI 服务. Deployment and permissions: [backend/README.md](backend/README.md).
2. **Muse file bridge (fallback)** — an iCloud Drive folder shared
   with Muse on a Mac. HUD writes `hud-request.json`; Muse
   writes `hud-result.json` in the same folder. Request/response IDs
   match results to requests and prevent double-adoption; only tapping
   「采纳到主线」 updates the mission. If the mission changed while
   waiting, the stale result is rejected — send a new request. For
   recurring reports, schedule the task in Muse against the same
   folder; iOS reads results back when the Muse page opens or returns
   to the foreground.
3. **Direct OpenRouter (light tasks only)** — the app calls
   `openai/gpt-4o-mini` directly to organize a new mission draft. The
   result is shown as a preview first and never overwrites what you
   already typed; empty AI fields keep your text.

AI replies are always adopted manually — nothing is applied silently.

## Data storage

Everything is on-device unless you connect a path above:

- App state: `Application Support/HUDLite/state.json` (schema-versioned;
  old files decode tolerantly, and a corrupt file blocks writes and can
  be exported or backed up and reset from the banner — never silently
  deleted).
- Preferences (theme incl. 跟随系统， day window, starter text, guide
  read progress, folder bookmark): `UserDefaults` / AppStorage.
- Secrets (OpenRouter key, backend token): Keychain.
- Crew progress, wallet numbers, and financial reserves are entered
  manually. All monetary inputs for the reserve calculation should use
  the same currency.
