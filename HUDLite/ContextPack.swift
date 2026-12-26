import Foundation
import Combine

/// The assistant's context pack: assembled on-device before every chat
/// or voice turn so the model knows who the user is, what is happening
/// now, and what was decided recently — not just the current mission.
///
/// Four layers, each trimmed to a character budget so the whole pack
/// stays around 2–3k tokens:
/// 1. profile — standing rules/preferences (UserDefaults, editable later)
/// 2. now — date, day window, mission + margin, crew counts, today's
///    check-in, reserve runway, unhandled signals
/// 3. recent — finished missions from the last 7 days (title + gains +
///    reflection), standing in for a decisions store until the memory
///    layer lands
/// 4. ideas — latest saved ideas, so the assistant can resurface them
///
/// Memories (the `memories` layer, plus the facts folded into `recent`)
/// are picked by relevance to the current conversation (`topic`), not
/// by recency alone — see MemoryRelevance. Without a topic they fall
/// back to the newest entries.
struct AssistantContext: Encodable, Sendable {
    var profile: String
    var now: String
    var mission: ChatMissionContext?
    var signals: [String]
    var recent: [String]
    var ideas: [String]
    var memories: [String]

    static let profileKey = "assistant.profile"
    static let defaultProfile =
        "回复要短，只给能直接动手的东西：下一步、草稿、判断或选项。"
        + "不要把事情整理成任务表格，不要反问一堆问题。"
        + "不知道的直说，别编造。涉及对外发送或不可撤回的决定，先问他。"

    /// Total character budget across all layers (~2–3k tokens).
    static let budget = 6000

    @MainActor
    static func build(store: HUDStore, on date: Date = Date(), topic: String? = nil,
                      missionID: UUID? = nil) -> AssistantContext {
        let data = store.data
        if let missionID {
            guard let mission = data.missions.first(where: { $0.id == missionID }) else {
                return AssistantContext(profile: "", now: "主线已不存在。", mission: nil,
                                        signals: [], recent: [], ideas: [], memories: [])
            }
            let lines = mission.steps.enumerated().map { index, step in
                "\(index + 1). [\(step.state.rawValue)] \(step.title) (stepID: \(step.id.uuidString))"
                    + (step.detail.isEmpty ? "" : "：\(step.detail)")
                    + (step.needsConfirmation ? "（需确认）" : "")
                    + (step.tool == .none ? "" : "（工具：\(step.tool.title)）")
            }
            var scoped = AssistantContext(
                profile: "", now: "本主线步骤：\n" + lines.joined(separator: "\n"),
                mission: ChatMissionContext(mission: mission),
                signals: [], recent: [],
                ideas: data.ideas.filter { $0.id == mission.sourceIdeaID }.map(\.text),
                memories: []
            )
            scoped.trimToBudget()
            return scoped
        }
        let memory = MemoryStore.confirmedContext(topic: topic)
        let profile = ((UserDefaults.standard.string(forKey: profileKey) ?? defaultProfile)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            + (memory.rules.isEmpty ? "" : "\n已确认规矩：" + memory.rules.joined(separator: "；")))

        // Layer 2: now.
        let startHour = UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
            ?? DayWindow.defaultStart
        let endHour = UserDefaults.standard.object(forKey: DayWindow.endKey) as? Int
            ?? DayWindow.defaultEnd
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm EEEE"
        var nowLines = [
            "现在：\(formatter.string(from: date))",
            "他的日窗口：\(DayWindow.describe(start: startHour, end: endHour))，窗口外的事别催。",
        ]
        if let mission = store.current, mission.finishedAt == nil {
            if let margin = mission.margin(on: date) {
                nowLines.append("主线时间余量：\(margin) 天（已扣恢复天数）。")
            }
            let crew = data.crew.filter { $0.missionID == mission.id }
            if !crew.isEmpty {
                let review = crew.filter { $0.state == .review }.count
                let blocked = crew.filter { $0.state == .blocked }.count
                let working = crew.filter { $0.state == .working }.count
                nowLines.append("协战：执行中 \(working)、待验收 \(review)、受阻 \(blocked)，共 \(crew.count)。")
            }
        } else {
            nowLines.append("当前没有进行中的主线。")
        }
        if let check = data.days[HUDStore.dayKey(date)] {
            var line = "今日状态：生命 \(check.health)/5、体力 \(check.energy)/5、精神 \(check.focus)/5"
            if check.plan != .unset { line += "，计划：\(check.plan.rawValue)" }
            if !check.training.isEmpty { line += "，训练：\(check.training)" }
            if !check.note.isEmpty { line += "，记录：\(check.note)" }
            nowLines.append(line + "。状态低时自动降载，别推难以撤回的决定。")
        }
        if data.monthlyCost > 0 {
            let months = data.reserve / data.monthlyCost
            nowLines.append(String(format: "保命垫：约 %.1f 个月。", months))
        }

        let calendarSummary = CalendarSignals.summary()
        if !calendarSummary.isEmpty {
            nowLines.append(calendarSummary)
        }
        let healthSummary = HealthSignals.summary()
        if !healthSummary.isEmpty {
            nowLines.append(healthSummary)
        }

        let signals = store.alerts(on: date)
            .filter { !data.readIDs.contains($0.id) }
            .map { "\($0.title)：\($0.detail)" }

        // Layer 3: recent decisions/lessons from finished missions.
        let cutoff = date.addingTimeInterval(-7 * 24 * 3600)
        let recent = data.missions
            .filter { ($0.finishedAt ?? .distantPast) >= cutoff }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
            .prefix(5)
            .map { mission -> String in
                var line = "已收尾：\(mission.title)"
                let gains = mission.gains.map(\.rawValue).sorted()
                if !gains.isEmpty { line += "（收获：\(gains.joined(separator: "、"))）" }
                if !mission.reflection.isEmpty { line += "。复盘：\(mission.reflection)" }
                return line
            }

        let ideas = data.ideas.suffix(5).map(\.text)

        var context = AssistantContext(
            profile: profile,
            now: nowLines.joined(separator: "\n"),
            mission: ChatMissionContext(mission: store.current),
            signals: signals,
            // The deployed Worker accepts at most five recent lines.
            recent: Array(memory.facts.prefix(3)) + Array(recent.prefix(2)),
            ideas: Array(ideas),
            memories: CloudMemoryStore.confirmedContents(topic: topic)
        )
        context.trimToBudget()
        return context
    }

    /// Drop lowest-value layers first (ideas, then recent, then signals)
    /// until the pack fits the budget. Profile/now/mission always stay.
    /// Memories are most-relevant-first, so trimming drops the least
    /// relevant from the end.
    mutating func trimToBudget() {
        func size() -> Int {
            profile.count + now.count
                + signals.joined().count + recent.joined().count + ideas.joined().count
                + memories.joined().count
                + (mission.map { $0.title.count + $0.next.count + $0.acceptance.count
                    + $0.assumption.count + $0.obstacle.count } ?? 0)
        }
        while size() > Self.budget, !ideas.isEmpty { ideas.removeFirst() }
        while size() > Self.budget, memories.count > 5 { memories.removeLast() }
        while size() > Self.budget, !recent.isEmpty { recent.removeLast() }
        while size() > Self.budget, signals.count > 3 { signals.removeLast() }
        if size() > Self.budget {
            profile = String(profile.prefix(1000))
            now = String(now.prefix(2000))
        }
    }
}


/// Relevance ranking for confirmed memories: pick the memories that
/// match the current conversation instead of only the newest ones.
///
/// Chinese has no spaces, so tokens are Latin words (2+ chars) plus
/// CJK runs and their bigrams — "不喜欢在早上开会" yields the whole
/// run and windows like "不喜"、"喜欢"、"早上"、"开会". A memory scores
/// by the total length of the topic tokens it contains, so longer,
/// more specific matches beat single-character overlap. Ties break by
/// recency, so a conversation with no matches still gets the freshest
/// memories. With no topic it falls back to recency outright.
enum MemoryRelevance {
    static func tokens(from text: String) -> [String] {
        let lower = text.lowercased()
        var found = Set<String>()
        for word in lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
        where word.count >= 2 {
            found.insert(word)
        }
        var run: [Character] = []
        func flush() {
            defer { run = [] }
            guard run.count >= 2 else { return }
            if run.count <= 8 { found.insert(String(run)) }
            for i in 0..<(run.count - 1) {
                found.insert(String(run[i...i + 1]))
            }
        }
        for ch in lower {
            if ch.isCJK { run.append(ch) } else { flush() }
        }
        flush()
        return Array(found)
    }

    static func score(content: String, tokens: [String]) -> Int {
        let lower = content.lowercased()
        return tokens.reduce(0) { $0 + (lower.contains($1) ? $1.count : 0) }
    }

    /// Rank contents by relevance to `topic`, most relevant first.
    /// Input is chronological (oldest first). `limit` caps the result.
    static func rank(contents: [String], topic: String?, limit: Int) -> [String] {
        guard !contents.isEmpty, limit > 0 else { return [] }
        let tokens = topic.map { self.tokens(from: $0) } ?? []
        guard !tokens.isEmpty else {
            return Array(contents.suffix(limit).reversed())
        }
        let scored = contents.enumerated().map { (index, content) in
            (content: content, score: score(content: content, tokens: tokens), index: index)
        }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.index > $1.index
        }
        return Array(scored.prefix(limit).map(\.content))
    }
}

extension Character {
    var isCJK: Bool {
        guard unicodeScalars.count == 1, let scalar = unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x4E00...0x9FFF).contains(v)   // CJK Unified Ideographs
            || (0x3400...0x4DBF).contains(v)   // Extension A
            || (0xF900...0xFAFF).contains(v)   // Compatibility Ideographs
    }
}


/// A signal written by masa to the Worker and read by the app.
/// Fields mirror the Worker's Signal shape exactly.
struct RemoteSignal: Decodable, Identifiable, Sendable {
    var id: String
    var title: String
    var content: String
    var type: String
    var createdAt: String
    var expiresAt: String?
}

// Local memory is separate from state.json. Unconfirmed candidates never
// enter the model context, and a corrupt file is never overwritten.
struct AssistantMemory: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case fact = "事实与决定", lesson = "事件与教训", rule = "规矩"
        var id: String { rawValue }
    }
    enum Source: String, Codable {
        case chat = "聊天", closure = "任务收尾", manual = "手工"
    }
    var id = UUID()
    var kind: Kind
    var content: String
    var source: Source
    var date = Date()
    var confidence = 1.0
    var confirmed = false
}

struct MemoryFile: Codable {
    var paused = false
    var entries: [AssistantMemory] = []
    var actions: [AssistantActionLog] = []
}

struct AssistantActionLog: Codable, Identifiable {
    var id = UUID()
    var kind: String
    var summary: String
    var date = Date()
}

@MainActor
final class MemoryStore: ObservableObject {
    @Published private(set) var value = MemoryFile()
    @Published private(set) var error: String?
    private let file: URL
    private var canWrite = true
    /// Serial queue for JSON encode + atomic write, shared across
    /// instances: throwaway writers (`MemoryStore().propose/log`) and
    /// the long-lived chat instance serialize on the same queue, so a
    /// later write always supersedes (and repairs) an earlier one.
    private static let ioQueue = DispatchQueue(label: "com.hudlite.memory.write", qos: .utility)
    /// In-memory snapshot per file, so `confirmedContext` (called on
    /// every context build) does not re-read the file from disk.
    /// Updated on every load and every update.
    private static var cachedFiles: [URL: MemoryFile] = [:]
    /// Queued-but-unlanded writes per file. `reload()` skips the disk
    /// read while a write is in flight: memory already holds the newer
    /// content, and the disk copy is stale until the write lands.
    private static var pendingWrites: [URL: Int] = [:]
    /// The one in-app instance: every production writer (chat, mission
    /// closure, action log) goes through it, so edits always apply to
    /// the same in-memory value instead of racing throwaway instances
    /// loaded from a stale disk copy.
    static let shared = MemoryStore()
    /// Bumped per queued write (main actor only); completions from older
    /// writes must not set the error of a newer one.
    private var writeGeneration = 0

    init(file: URL = .applicationSupportDirectory.appending(path: "HUDLite/memory.json")) {
        self.file = file
        // A fresh instance has no in-memory value to protect, so it
        // always reads the disk as it stands. Without the force, a
        // write whose landing was seen by a poller but whose
        // pendingWrites decrement had not run yet would make init skip
        // the read — a corrupt file would then look writable and the
        // next update would overwrite it.
        reload(forceDiskRead: true)
    }

    func reload(forceDiskRead: Bool = false) {
        // A write is in flight: memory already holds the newer content
        // and the disk copy is stale. Skipping keeps the cache and the
        // published value from being downgraded; the next reload after
        // the write lands reads the fresh file. A fresh instance has
        // nothing to downgrade, so it always reads.
        guard forceDiskRead || Self.pendingWrites[file, default: 0] == 0 else { return }
        do {
            value = try JSONDecoder().decode(MemoryFile.self, from: Data(contentsOf: file))
            canWrite = true
            error = nil
            Self.cachedFiles[file] = value
        } catch CocoaError.fileReadNoSuchFile {
            value = MemoryFile()
            canWrite = true
            error = nil
            Self.cachedFiles[file] = value
        } catch {
            canWrite = false
            self.error = "记忆文件无法读取，原文件已保留；请先备份再处理。"
            // Keep the last good snapshot: the corrupt bytes stay on
            // disk untouched, and context keeps serving what was known.
        }
    }

    /// Applies the edit in memory immediately and queues the encode +
    /// atomic write on a shared serial background queue.
    ///
    /// Semantics change vs. the old synchronous write: `true` now means
    /// "applied and queued", not "already on disk". A disk failure
    /// surfaces asynchronously via `error` instead of a `false` return,
    /// and the next update rewrites the full snapshot, so a transient
    /// failure self-heals. `false` is still returned when writes are
    /// blocked after a failed load.
    @discardableResult
    func update(_ edit: (inout MemoryFile) -> Void) -> Bool {
        guard canWrite else { return false }
        var next = value
        edit(&next)
        value = next
        error = nil
        Self.cachedFiles[file] = next
        Self.pendingWrites[file, default: 0] += 1
        writeGeneration += 1
        let generation = writeGeneration
        let snapshot = next
        let fileURL = file
        // Strong capture is deliberate and temporary: a throwaway
        // instance lives until its write lands, then the cycle breaks.
        Self.ioQueue.async {
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
            } catch {
                Task { @MainActor in
                    self.noteWriteFailure(generation: generation)
                }
            }
            Task { @MainActor in
                let remaining = max(0, Self.pendingWrites[fileURL, default: 0] - 1)
                if remaining == 0 {
                    Self.pendingWrites.removeValue(forKey: fileURL)
                } else {
                    Self.pendingWrites[fileURL] = remaining
                }
            }
        }
        return true
    }

    private func noteWriteFailure(generation: Int) {
        // A newer write already superseded this snapshot; its result
        // is the one that counts.
        guard generation == writeGeneration else { return }
        error = "记忆保存失败，请检查本机存储。"
    }

    /// "Delete all my data": drop the in-memory snapshot and delete
    /// memory.json outright — no backup copy is kept. The write queue
    /// is drained first so a queued snapshot cannot land after the
    /// delete and resurrect the data. The next update() that runs will
    /// write the fresh (empty) file, which is fine — the old data is
    /// gone.
    func deleteLocalData() {
        Self.ioQueue.sync {}
        try? FileManager.default.removeItem(at: file)
        value = MemoryFile()
        error = nil
        Self.cachedFiles.removeValue(forKey: file)
    }

    func propose(_ content: String, kind: AssistantMemory.Kind, source: AssistantMemory.Source = .chat) {
        let clean = String(content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !value.paused, !clean.isEmpty else { return }
        _ = update { file in
            guard !file.entries.contains(where: { $0.kind == kind && $0.content == clean }) else { return }
            file.entries.insert(AssistantMemory(kind: kind, content: clean, source: source), at: 0)
        }
    }

    func log(kind: String, summary: String) {
        _ = update { file in
            file.actions.insert(AssistantActionLog(kind: kind, summary: String(summary.prefix(200))), at: 0)
            if file.actions.count > 100 { file.actions.removeLast(file.actions.count - 100) }
        }
    }

    /// Test hook: drop the in-memory snapshots (production path is
    /// reload/update, which keep them warm).
    static func resetCacheForTests() {
        cachedFiles.removeAll()
    }

    /// Confirmed entries only. Rules stay in file order (they are
    /// standing instructions, always in the profile). Facts/lessons
    /// are ranked by relevance to `topic` so the model gets the memories
    /// the conversation is actually about, not just the newest eight.
    static func confirmedContext(topic: String? = nil) -> (rules: [String], facts: [String]) {
        let file = URL.applicationSupportDirectory.appending(path: "HUDLite/memory.json")
        // Prefer the in-memory snapshot: this runs on every context
        // build (every message sent) and must not hit the disk. The
        // first call before any instance exists falls back to one read.
        let memory: MemoryFile
        if let cached = cachedFiles[file] {
            memory = cached
        } else if let data = try? Data(contentsOf: file),
                  let decoded = try? JSONDecoder().decode(MemoryFile.self, from: data) {
            memory = decoded
            cachedFiles[file] = decoded
        } else {
            return ([], [])
        }
        let confirmed = memory.entries.filter(\.confirmed)
        let rules = confirmed.filter { $0.kind == .rule }.prefix(8).map(\.content)
        let factEntries = confirmed.filter { $0.kind != .rule }.sorted { $0.date < $1.date }
        let ranked = MemoryRelevance.rank(contents: factEntries.map(\.content), topic: topic, limit: 8)
        // Contents are unique per kind (propose dedupes), so each ranked
        // content maps back to its entry to re-attach the kind label.
        let byContent = Dictionary(grouping: factEntries, by: \.content)
        let facts = ranked.map { content -> String in
            if let entry = byContent[content]?.first {
                return "\(entry.kind.rawValue)：\(content)"
            }
            return content
        }
        return (rules, facts)
    }
}

extension AssistantMemory {
    private enum CodingKeys: String, CodingKey {
        case id, kind, content, source, date, confidence, confirmed
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(Kind.self, forKey: .kind)
        content = try c.decode(String.self, forKey: .content)
        source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .manual
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 1
        confirmed = try c.decodeIfPresent(Bool.self, forKey: .confirmed) ?? false
    }
}

extension MemoryFile {
    private enum CodingKeys: String, CodingKey { case paused, entries, actions }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        entries = try c.decodeIfPresent([AssistantMemory].self, forKey: .entries) ?? []
        actions = try c.decodeIfPresent([AssistantActionLog].self, forKey: .actions) ?? []
    }
}

/// One long-term memory entry in cloud storage (Worker KV, key
/// "memory"). kind: fact / lesson / rule. Only confirmed entries are
/// fed into the context pack.
struct MemoryEntry: Codable, Identifiable, Sendable {
    var id: String
    var kind: String
    var content: String
    var source: String
    var createdAt: String
    var confirmed: Bool
}

/// Local cache of cloud memory so context assembly stays synchronous
/// and works offline. Refreshed on launch/foreground; writes go to
/// the Worker first, then into the cache.
enum CloudMemoryStore {
    private static let cacheKey = "assistant.memoryCache"

    static func cached() -> [MemoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let entries = try? JSONDecoder().decode([MemoryEntry].self, from: data)
        else { return [] }
        return entries
    }

    /// Confirmed cloud memories, most relevant to `topic` first (or
    /// newest first with no topic). Entries are ordered chronologically
    /// by createdAt before ranking, so recency tie-breaks are stable
    /// whatever order the Worker returned them in.
    static func confirmedContents(limit: Int = 20, topic: String? = nil) -> [String] {
        let chronological = cached().filter(\.confirmed)
            .enumerated()
            .sorted { a, b in
                if a.element.createdAt != b.element.createdAt {
                    return a.element.createdAt < b.element.createdAt
                }
                return a.offset < b.offset
            }
            .map(\.element)
        return MemoryRelevance.rank(contents: chronological.map(\.content), topic: topic, limit: limit)
    }

    /// Last memory refresh failed while a connection is configured:
    /// the cached memories may be stale, and the UI says so
    /// ("远端没连上") instead of pretending there is nothing to remember.
    @MainActor static var remoteUnreachable = false

    @MainActor
    static func refresh() async {
        guard ChatWorkerConfig.isConfigured else {
            remoteUnreachable = false
            return
        }
        do {
            let entries = try await ChatWorkerClient.stored().fetchMemory()
            save(entries)
            remoteUnreachable = false
        } catch {
            remoteUnreachable = true
        }
    }

    static func save(_ entries: [MemoryEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }
}
