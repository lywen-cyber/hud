import Foundation
import Security
import SwiftUI

enum ChatWorkerCredential {
    private static let service = "com.hudlite.app.hud-worker"

    static func read() -> String {
        #if DEBUG
        if let override = ChatWorkerTestOverride.value(for: "-worker-token-override") {
            return override
        }
        #endif
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "token",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            let value = String(decoding: data, as: UTF8.self)
            if !value.isEmpty { return value }
        }
        // No built-in fallback: without a token saved in the Keychain
        // the Worker is unconfigured, and the chat shows where to
        // enter one. A token baked into the app would let anyone with
        // the binary call the Worker as the owner.
        return ""
    }

    static func save(_ value: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "token"]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// Test-only override: `-worker-address-override <url>` /
/// `-worker-token-override <token>` lets UI tests point the chat at a
/// mock server. DEBUG builds only; release builds never read launch
/// arguments here.
#if DEBUG
enum ChatWorkerTestOverride {
    static func value(for flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}
#endif

enum ChatWorkerConfig {
    static let addressKey = "hud.worker.address"

    /// True when the stored token came from auto-provisioning
    /// (POST /v1/auth/device) rather than being typed in by
    /// hand. A manual save clears it; deleting the connection
    /// clears it.
    static let autoProvisionedKey = "hud.worker.autoProvisioned"

    static var isAutoProvisioned: Bool {
        UserDefaults.standard.bool(forKey: autoProvisionedKey)
    }

    static func setAutoProvisioned(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: autoProvisionedKey)
    }

    static var address: String {
        #if DEBUG
        if let override = ChatWorkerTestOverride.value(for: "-worker-address-override") {
            return override
        }
        #endif
        let stored = UserDefaults.standard.string(forKey: addressKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? ChatWorkerDefault.address : stored
    }

    static var isConfigured: Bool {
        !address.isEmpty && !ChatWorkerCredential.read().isEmpty
    }

    static func save(address: String, token: String) throws {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try ChatWorkerClient(address: address, token: trimmedToken)
        guard ChatWorkerCredential.save(trimmedToken) else { throw ChatWorkerError.credential }
        setAutoProvisioned(false)
        UserDefaults.standard.set(address.trimmingCharacters(in: .whitespacesAndNewlines),
                                  forKey: addressKey)
    }
}

enum ChatWorkerError: LocalizedError {
    case missingConfig, configuration, credential, unauthorized, failed, organize, sendTimeout

    var errorDescription: String? {
        switch self {
        case .missingConfig:
            return "请先在消息页保存 Worker 地址和访问令牌。聊天和任务整理都走这个 Worker，不再使用手机里的 OpenRouter 密钥。"
        case .configuration:
            return "请填写有效的 HTTPS Worker 地址和访问令牌。"
        case .credential:
            return "无法将访问令牌保存到钥匙串。"
        case .unauthorized:
            return "Worker 拒绝了访问令牌，请检查地址和令牌是否与部署时一致。"
        case .failed:
            return "AI 暂时无法回复，请检查 Worker 是否已部署、网络是否可用。"
        case .organize:
            return "AI 暂时无法整理，请检查 Worker 连接、余额或网络。"
        case .sendTimeout:
            return "发送超时，请重试。"
        }
    }
}

struct ChatTurn: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var role: Role
    var content: String

    enum Role: String, Codable, Sendable {
        case user, assistant
    }
}

struct ChatMissionContext: Encodable, Sendable {
    var title: String
    var next: String
    var acceptance: String
    var assumption: String
    var obstacle: String
    var status: String

    init?(mission: Mission?) {
        guard let mission, mission.finishedAt == nil else { return nil }
        title = mission.title
        next = mission.next
        acceptance = mission.acceptance
        assumption = mission.assumption
        obstacle = mission.obstacle
        status = mission.status.rawValue
        if [title, next, acceptance, assumption, obstacle]
            .allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return nil
        }
    }
}

/// The phone validates every proposed action before presenting it. The
/// Worker returns a `{reply, actions}` envelope; actions are proposals
/// only — the user confirms before anything executes, so the model gets
/// no write access.
struct AssistantAction: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case createMission, setNext, recordState, recordIdea, readSignals, setReminder
        case rememberFact, rememberLesson, rememberRule
    }
    var id = UUID()
    var kind: Kind
    var text: String
    var title: String?
    var date: Date?
    var steps: [StepProposal]?

    private enum CodingKeys: String, CodingKey { case kind, text, title, date, steps }

    init(kind: Kind, text: String, title: String? = nil, date: Date? = nil,
         steps: [StepProposal]? = nil) {
        self.kind = kind; self.text = text; self.title = title; self.date = date; self.steps = steps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        text = try c.decode(String.self, forKey: .text)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        steps = try c.decodeIfPresent([StepProposal].self, forKey: .steps)
        if let iso = try? c.decode(String.self, forKey: .date) {
            date = ISO8601DateFormatter().date(from: iso)
        } else {
            date = try c.decodeIfPresent(Date.self, forKey: .date)
        }
    }

    var isValid: Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .readSignals { return true }
        if kind == .createMission {
            return !(title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (title?.count ?? 0) <= 120 && clean.count <= 500
        }
        if clean.isEmpty || clean.count > 500 { return false }
        if kind == .setReminder { return date != nil && date! > Date() }
        return (title?.count ?? 0) <= 120
    }
}

struct ChatWorkerClient {
    let base: URL
    let token: String

    init(address: String, token: String) throws {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty,
              let components = URLComponents(string: trimmedAddress),
              let url = components.url, let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              !components.path.contains("..") else { throw ChatWorkerError.configuration }
        var permitted = components.scheme == "https"
        #if DEBUG
        if components.scheme == "http" && ["localhost", "127.0.0.1"].contains(host) {
            permitted = true
        }
        #endif
        guard permitted else { throw ChatWorkerError.configuration }
        base = url
        self.token = trimmedToken
    }

    static func stored() throws -> ChatWorkerClient {
        let address = ChatWorkerConfig.address
        let token = ChatWorkerCredential.read()
        guard !address.isEmpty, !token.isEmpty else { throw ChatWorkerError.missingConfig }
        return try ChatWorkerClient(address: address, token: token)
    }

    func testConnection() async throws {
        let (data, status) = try await send(method: "GET", path: ["v1", "health"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        struct Health: Decodable { let ok: Bool }
        guard (200..<300).contains(status),
              (try? JSONDecoder().decode(Health.self, from: data))?.ok == true
        else { throw ChatWorkerError.failed }
    }

    func chat(messages: [ChatTurn], context: AssistantContext?, webSearch: Bool = true) async throws -> AssistantReply {
        struct Body: Encodable {
            let messages: [Payload]
            let mission: ChatMissionContext?
            let context: AssistantContext?
            let webSearch: Bool

            enum CodingKeys: String, CodingKey {
                case messages, mission, context
                case webSearch = "web_search"
            }
            struct Payload: Encodable {
                let role: String
                let content: String
            }
        }
        struct Reply: Decodable {
            let reply: String
            let actions: [ProposedAction]?
        }
        let body = Body(
            messages: messages.map { .init(role: $0.role.rawValue, content: $0.content) },
            mission: context?.mission,
            context: context,
            webSearch: webSearch
        )
        let (data, status) = try await send(method: "POST", path: ["v1", "chat"],
                                            body: try JSONEncoder().encode(body))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 65_536,
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        let reply = decoded.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { throw ChatWorkerError.failed }
        return AssistantReply(reply: reply, actions: decoded.actions ?? [])
    }

    /// Streaming chat: POST /v1/chat with `Accept: text/event-stream`.
    /// The Worker answers with SSE events (`data: {"delta": "..."}` per
    /// fragment, ending with `data: {"done": true, "reply": "...",
    /// "actions": [...]}`). Each delta is appended to the reply in
    /// order; `onDelta` is called as fragments arrive so the UI can
    /// grow the bubble instead of waiting for the whole reply. The
    /// returned reply is the `done` event's full text (trimmed), which
    /// wins over the accumulated deltas. `onDelta` is always invoked on
    /// the main actor: the stream loop runs on the global executor, and
    /// SwiftUI state must only be mutated on the main thread.
    /// - If the Worker answers plain JSON instead of SSE (an older
    ///   deployment), the buffered body decodes as a normal reply.
    /// - A mid-stream error, disconnect, or missing `done` returns
    ///   nonempty accumulated deltas with no actions. Without deltas,
    ///   the original error is thrown so the caller can retry.
    func chatStream(messages: [ChatTurn], context: AssistantContext?, webSearch: Bool = true,
                    onDelta: @escaping @MainActor (String) -> Void) async throws -> AssistantReply {
        struct Body: Encodable {
            let messages: [Payload]
            let mission: ChatMissionContext?
            let context: AssistantContext?
            let webSearch: Bool

            enum CodingKeys: String, CodingKey {
                case messages, mission, context
                case webSearch = "web_search"
            }
            struct Payload: Encodable {
                let role: String
                let content: String
            }
        }
        struct Reply: Decodable {
            let reply: String
            let actions: [ProposedAction]?
        }
        let body = Body(
            messages: messages.map { .init(role: $0.role.rawValue, content: $0.content) },
            mission: context?.mission,
            context: context,
            webSearch: webSearch
        )
        var url = base
        url.appendPathComponent("v1")
        url.appendPathComponent("chat")
        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatWorkerError.failed }
        if http.statusCode == 401 || http.statusCode == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw ChatWorkerError.failed }
        let isSSE = (http.value(forHTTPHeaderField: "Content-Type") ?? "")
            .contains("text/event-stream")
        if !isSSE {
            // Older Worker without streaming: whole JSON body, same
            // shape as chat().
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            guard data.count < 65_536,
                  let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
                throw ChatWorkerError.failed
            }
            let reply = decoded.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reply.isEmpty else { throw ChatWorkerError.failed }
            return AssistantReply(reply: reply, actions: decoded.actions ?? [])
        }
        var parser = ChatSSEParser()
        var finished: AssistantReply?
        var streamedText = ""
        func partialReply() -> AssistantReply? {
            guard !streamedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return AssistantReply(reply: streamedText, actions: [])
        }
        do {
            streamLoop: for try await line in bytes.lines {
                guard let event = parser.feed(line) else { continue }
                switch event {
                case .delta(let fragment):
                    if finished == nil {
                        streamedText += fragment
                        await onDelta(fragment)
                    }
                case .done(let reply, let actions):
                    let doneReply = AssistantReply(
                        reply: reply.trimmingCharacters(in: .whitespacesAndNewlines),
                        actions: actions)
                    finished = doneReply
                    // The done event IS the end of the reply: return
                    // now instead of waiting for the server to close
                    // the stream. A slow close used to leave isSending
                    // stuck and the next send silently dropped by its
                    // !isSending guard — the build-33 second-send
                    // freeze. (Proven: mock SSE held the close 20s
                    // after done and chatStream took 20.0s to return.)
                    if !doneReply.reply.isEmpty {
                        return doneReply
                    }
                    break streamLoop
                case .error:
                    if let partial = partialReply() { return partial }
                    throw ChatWorkerError.failed
                }
            }
        } catch {
            if let partial = partialReply() { return partial }
            throw error
        }
        guard let finished, !finished.reply.isEmpty else {
            if let partial = partialReply() { return partial }
            throw ChatWorkerError.failed
        }
        return finished
    }

    /// Signals written by masa to the Worker (GET /v1/signals).
    /// The app only reads; expired signals are filtered server-side.
    func fetchSignals() async throws -> [RemoteSignal] {
        struct Reply: Decodable { let signals: [RemoteSignal] }
        let (data, status) = try await send(method: "GET", path: ["v1", "signals"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 262_144,
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.signals
    }

    func fetchMemory() async throws -> [MemoryEntry] {
        struct Reply: Decodable { let entries: [MemoryEntry] }
        let (data, status) = try await send(method: "GET", path: ["v1", "memory"])
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 1_048_576,
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.entries
    }

    /// Appends one confirmed memory entry; returns the stored entry.
    func appendMemory(content: String, kind: String = "fact") async throws -> MemoryEntry {
        struct Body: Encodable {
            let kind: String
            let content: String
            let source: String
            let confirmed: Bool
        }
        struct Reply: Decodable { let entry: MemoryEntry }
        let body = Body(kind: kind, content: content, source: "chat", confirmed: true)
        let (data, status) = try await send(method: "POST", path: ["v1", "memory"],
                                            body: try JSONEncoder().encode(body))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status),
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.entry
    }

    func fetchBrief(context: AssistantContext) async throws -> String {
        struct Body: Encodable { let context: AssistantContext }
        struct Reply: Decodable { let brief: String }
        let (data, status) = try await send(method: "POST", path: ["v1", "brief"],
                                            body: try JSONEncoder().encode(Body(context: context)))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status),
              let decoded = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw ChatWorkerError.failed
        }
        return decoded.brief.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func organize(_ text: String) async throws -> RouterDraft {
        struct Body: Encodable { let text: String }
        let (data, status) = try await send(method: "POST", path: ["v1", "organize"],
                                            body: try JSONEncoder().encode(Body(text: text)))
        if status == 401 || status == 403 { throw ChatWorkerError.unauthorized }
        guard (200..<300).contains(status), data.count < 65_536,
              let draft = try? JSONDecoder().decode(RouterDraft.self, from: data),
              !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.title.count <= 500, draft.next.count <= 2000,
              draft.acceptance.count <= 2000, draft.assumption.count <= 2000 else {
            throw ChatWorkerError.organize
        }
        return draft
    }

    func send(method: String, path: [String], body: Data? = nil) async throws -> (Data, Int) {
        var url = base
        for component in path { url.appendPathComponent(component) }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatWorkerError.failed }
        return (data, http.statusCode)
    }
}

/// One event from the Worker's SSE chat stream (`data: {...}` lines).
enum ChatStreamEvent {
    case delta(String)
    case done(reply: String, actions: [ProposedAction])
    case error(String)
}

/// Incremental parser for the Worker's SSE chat stream. Feed it one
/// line at a time (blank lines and non-`data:` lines are ignored); it
/// returns an event when a complete `data:` line decodes, nil
/// otherwise. A malformed line is skipped, never fatal: one broken
/// delta must not kill the rest of the stream. The upstream `[DONE]`
/// marker never reaches the app (the Worker swallows it), but it is
/// tolerated here all the same.
struct ChatSSEParser {
    private struct Event: Decodable {
        let delta: String?
        let done: Bool?
        let reply: String?
        let actions: [ProposedAction]?
        let error: String?
    }

    mutating func feed(_ line: String) -> ChatStreamEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, payload != "[DONE]",
              let data = payload.data(using: .utf8),
              let event = try? JSONDecoder().decode(Event.self, from: data) else { return nil }
        if let error = event.error { return .error(error) }
        if event.done == true, let reply = event.reply {
            return .done(reply: reply, actions: event.actions ?? [])
        }
        if let delta = event.delta { return .delta(delta) }
        return nil
    }
}

/// What loading the chat history found. The third case is the point:
/// a file that exists but cannot be decoded must never be mistaken
/// for an empty history, because the next save would overwrite it.
enum ChatHistoryLoadResult: Equatable {
    case empty
    case loaded([ChatMessage])
    case failed
}

enum ChatHistoryStore {
    /// Test hook: when set, load/save use this directory instead of
    /// Application Support. Production code never sets it.
    static var directoryOverride: URL?

    static var fileURL: URL {
        let root = directoryOverride
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appending(path: "HUDLite/chat.json")
    }

    /// Serial background queue for chat-history disk I/O. History is
    /// never read or written synchronously on the main thread: a slow
    /// disk would stall typing and scrolling.
    private static let ioQueue = DispatchQueue(label: "com.hudlite.app.chat-history-io", qos: .utility)

    private static let stateLock = NSLock()
    private static var _writeLocked = false
    /// True after a failed load, until the user backs the file up and
    /// resets. While true, save() refuses to write.
    static var writeLocked: Bool { stateLock.withLock { _writeLocked } }
    private static func setWriteLocked(_ value: Bool) { stateLock.withLock { _writeLocked = value } }

    /// The first load, memoized: every save awaits it, so a save can
    /// never race ahead of a corrupt-file verdict and overwrite the
    /// original. Refreshed by every successful save; cleared by
    /// backupAndReset() and resetForTests().
    private static var loadTask: Task<ChatHistoryLoadResult, Never>?
    private static func currentLoadTask() -> Task<ChatHistoryLoadResult, Never>? {
        stateLock.withLock { loadTask }
    }
    private static func setLoadTask(_ task: Task<ChatHistoryLoadResult, Never>?) {
        stateLock.withLock { loadTask = task }
    }

    private static func loadOnce() async -> ChatHistoryLoadResult {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let url = fileURL
                guard FileManager.default.fileExists(atPath: url.path) else {
                    continuation.resume(returning: .empty)
                    return
                }
                do {
                    let data = try Data(contentsOf: url)
                    let turns = try JSONDecoder().decode([ChatMessage].self, from: data)
                    continuation.resume(returning: .loaded(turns.filter { $0.role != .system }))
                } catch {
                    setWriteLocked(true)
                    continuation.resume(returning: .failed)
                }
            }
        }
    }

    static func load() async -> ChatHistoryLoadResult {
        if let task = currentLoadTask() { return await task.value }
        let task = Task.detached { await loadOnce() }
        setLoadTask(task)
        return await task.value
    }

    /// Returns false when the history could not be written, so the
    /// chat can surface the failure instead of staying silent (P2-5).
    /// A failed write never blocks sending the next message. Returns
    /// false without touching the file while the write lock is set.
    @discardableResult
    static func save(_ turns: [ChatMessage]) async -> Bool {
        guard await load() != .failed else { return false }
        let stored = turns.filter { $0.role != .system }
        let ok = await withCheckedContinuation { continuation in
            ioQueue.async {
                guard !writeLocked else {
                    continuation.resume(returning: false)
                    return
                }
                do {
                    try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try JSONEncoder().encode(stored).write(to: fileURL, options: .atomic)
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
        if ok { setLoadTask(Task { .loaded(stored) }) }
        return ok
    }

    /// The still-present original file, for the export button. Only
    /// meaningful while the write lock is set.
    static var corruptFileURL: URL? { writeLocked ? fileURL : nil }

    /// Moves the corrupt file aside (the original bytes are kept) and
    /// unlocks writes. Returns the backup URL, or nil when there is
    /// nothing to back up.
    static func backupAndReset() async -> URL? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let backupURL = fileURL.deletingLastPathComponent()
                    .appending(path: "chat-corrupt-\(Int(Date().timeIntervalSince1970)).json")
                do {
                    if FileManager.default.fileExists(atPath: fileURL.path) {
                        try FileManager.default.moveItem(at: fileURL, to: backupURL)
                    }
                    setWriteLocked(false)
                    setLoadTask(nil)
                    continuation.resume(returning: backupURL)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// "Delete all my data": remove chat.json outright (no backup),
    /// unlock writes and clear the memoized load so a later load
    /// reads the fresh (empty) state. The io queue is drained first
    /// so a queued save cannot land after the delete and resurrect
    /// the history.
    static func deleteFile() async {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                try? FileManager.default.removeItem(at: fileURL)
                setWriteLocked(false)
                setLoadTask(nil)
                continuation.resume()
            }
        }
    }

    /// Tests only: clears the memoized load, the write lock and the
    /// directory override so each test starts clean.
    static func resetForTests() {
        setLoadTask(nil)
        setWriteLocked(false)
        directoryOverride = nil
    }
}

struct ChatWorkerSettings: View {
    /// Pushed from MuseView (not a sheet root): round back button in
    /// the leading slot, 完成 as a trailing capsule.
    var showBackButton = false
    @Environment(\.dismiss) private var dismiss
    @State private var address = ChatWorkerConfig.address
    @State private var token = ""
    @State private var configured = ChatWorkerConfig.isConfigured
    @AppStorage("chat.webSearchEnabled") private var webSearchEnabled = true
    @State private var message = ""
    @State private var busy = false
    @State private var confirmDelete = false

    /// Settings status line: an auto-provisioned token says so
    /// explicitly, so a fresh install never looks "not saved"
    /// once provisioning lands.
    private var statusLabel: String {
        if !configured { return "尚未保存 Worker 连接" }
        return ChatWorkerConfig.isAutoProvisioned ? "已自动配置 Worker 连接" : "已保存 Worker 连接"
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("HUD AI Worker")
                Label(statusLabel,
                      systemImage: configured ? "checkmark.circle.fill" : "link.badge.plus")
                    .foregroundStyle(configured ? ExpeditionStyle.mintText : .secondary)
                ExpeditionField("Worker 地址",
                                description: "聊天和任务整理都发到你自己的 Cloudflare Worker。手机只保存 Worker 地址和访问令牌；OpenRouter 密钥只放在 Worker secret 里，不要填到 App。") {
                    TextField("HTTPS Worker 地址", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .expeditionInput()
                }
                ExpeditionField("访问令牌",
                                description: "访问令牌对应 Worker 的 HUD_ACCESS_TOKEN，不是 OpenRouter 密钥。令牌保存在本机钥匙串。") {
                    SecureField(configured ? "输入新令牌以更换" : "Worker 访问令牌", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .expeditionInput()
                }
                Button("测试连接") { Task { await testConnection() } }
                    .expeditionPrimaryButton()
                    .disabled(busy)
                Button("保存连接") { save() }
                    .expeditionPrimaryButton()
                    .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if configured {
                    Button("删除连接", role: .destructive) { confirmDelete = true }
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("聊天")
                Toggle("联网搜索", isOn: $webSearchEnabled)
                    .tint(ExpeditionStyle.mint)
                    .accessibilityIdentifier("web-search-toggle")
                ExpeditionFormCardDescription("开着：聊天时先上网查实时信息（价格、新闻）再回答；关掉：只按模型已有的知识回答，省一点费用。")
            }
            if !message.isEmpty {
                Text(message).font(.footnote).foregroundStyle(ExpeditionStyle.muted)
            }
        }
        .navigationTitle("AI 连接")
        .navigationBarTitleDisplayMode(.inline)
        .topBarBackButton(showBackButton, dismiss: dismiss)
        .toolbar {
            if showBackButton {
                ToolbarItem(placement: .topBarTrailing) {
                    TopBarCapsuleButton(title: "完成") { dismiss() }
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    TopBarCircleButton(systemName: "xmark", label: "完成") { dismiss() }
                }
            }
        }
        .confirmationDialog("删除 Worker 连接？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除连接", role: .destructive) {
                if ChatWorkerCredential.save("") {
                    UserDefaults.standard.removeObject(forKey: ChatWorkerConfig.addressKey)
                    ChatWorkerConfig.setAutoProvisioned(false)
                    configured = false
                    address = ""
                    token = ""
                    message = "已删除。聊天和任务整理将不可用，直到重新保存 Worker 连接。"
                } else {
                    message = "删除失败，请重试。"
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会清除本机保存的 Worker 地址和访问令牌，不会改动 Cloudflare 上的 Worker。")
        }
        .onAppear {
            address = ChatWorkerConfig.address
            configured = ChatWorkerConfig.isConfigured
            // 钥匙框预填已有钥匙：只改地址不用重输一遍。
            token = ChatWorkerCredential.read()
        }
        .task {
            // Fresh install: obtain a token for this phone instead
            // of asking the user to type one in. Already
            // configured (or already provisioning elsewhere)
            // is a no-op.
            if !ChatWorkerConfig.isConfigured,
               await DeviceProvisioning.ensureProvisioned() {
                configured = true
                message = "已自动配置，无需手动输入。"
            }
            address = ChatWorkerConfig.address
            configured = ChatWorkerConfig.isConfigured
        }
    }

    private func save() {
        do {
            try ChatWorkerConfig.save(address: address, token: token)
            configured = true
            // 保存后仍预填刚存好的钥匙，接着改地址不用重输。
            token = ChatWorkerCredential.read()
            message = "已保存。"
        } catch {
            message = error.localizedDescription
        }
    }

    @MainActor private func testConnection() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let draftToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
            let client = try ChatWorkerClient(
                address: address,
                token: draftToken.isEmpty ? ChatWorkerCredential.read() : draftToken
            )
            try await client.testConnection()
            message = "连接正常，地址可达且令牌被接受。记得点保存连接。"
        } catch {
            message = error.localizedDescription
        }
    }
}
