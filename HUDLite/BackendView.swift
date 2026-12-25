import SwiftUI
import Security

private enum ServiceCredential {
    static let service = "com.hudlite.app.private-service"

    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "token",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ value: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "token"]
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

private struct JobSubmission: Encodable {
    let request: MuseRequest
    let intervalSeconds: Int
}

private struct ServiceJob: Decodable {
    let id: UUID
    let state: String
    let enabled: Bool
    let intervalSeconds: Int
    let nextRunAt: Double?
    let result: MuseReply?
    /// True when the snapshot was synced after this result was produced:
    /// the result describes the previous snapshot, not the current one.
    let resultStale: Bool?
    let error: String?
    let errorCategory: String?
}

private enum ServiceError: LocalizedError {
    case configuration, weakToken, response, credential, rejected, missing, unauthorized, conflict
    var errorDescription: String? {
        switch self {
        case .configuration: return "请填写有效的 HTTPS 服务地址和访问令牌。"
        case .weakToken: return "访问令牌不符合服务要求，请检查后重试。"
        case .response: return "服务没有返回有效结果，请检查地址、令牌和服务状态。"
        case .credential: return "无法将令牌保存到钥匙串。"
        case .rejected: return "服务拒绝了请求，请检查地址、令牌和任务内容。"
        case .missing: return "服务中找不到这项任务。"
        case .unauthorized: return "服务拒绝了令牌，请检查访问令牌是否正确。"
        case .conflict: return "任务当前状态不允许这个操作（可能正在运行），请稍后刷新再试。"
        }
    }
}

private struct ServiceClient {
    let base: URL
    let token: String

    init(address: String, token: String) throws {
        guard let components = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let url = components.url, let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              !components.path.contains("..") else { throw ServiceError.configuration }
        // Mirror the server's token_is_strong check so a weak token is
        // rejected here with a clear message instead of at deploy time.
        guard Self.tokenIsStrong(token.trimmingCharacters(in: .whitespacesAndNewlines))
        else { throw ServiceError.weakToken }
        var permitted = components.scheme == "https"
        #if DEBUG
        if components.scheme == "http" && ["localhost", "127.0.0.1"].contains(host) { permitted = true }
        #endif
        guard permitted else { throw ServiceError.configuration }
        base = url
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Same floor as backend/server.py token_is_strong: 32+ characters,
    /// at least 12 distinct, Shannon entropy x length >= 128 bits.
    static func tokenIsStrong(_ token: String) -> Bool {
        guard token.count >= 32 else { return false }
        var counts: [Character: Int] = [:]
        for char in token { counts[char, default: 0] += 1 }
        guard counts.count >= 12 else { return false }
        let length = Double(token.count)
        let entropy = counts.values.reduce(0.0) { sum, count in
            let p = Double(count) / length
            return sum - p * log2(p)
        }
        return entropy * length >= 128
    }

    private func send(method: String, path: [String], query: [URLQueryItem] = [],
                      body: JobSubmission? = nil) async throws -> (Data, Int) {
        // base may carry a subpath (https://example.com/hud/); appending
        // components keeps the prefix: …/hud/v1/jobs.
        var url = base
        for component in path { url.appendPathComponent(component) }
        if !query.isEmpty {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.queryItems = query
            if let withQuery = parts?.url { url = withQuery }
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.response }
        return (data, http.statusCode)
    }

    /// Proves the address reaches the service and the token is accepted,
    /// without creating a job. Older servers without /v1/health fall
    /// back to looking up a random job ID: 404 after auth means OK.
    func testConnection() async throws {
        let (healthData, health) = try await send(method: "GET", path: ["v1", "health"])
        if (200..<300).contains(health) {
            struct Health: Decodable { let ok: Bool }
            guard (try? JSONDecoder().decode(Health.self, from: healthData))?.ok == true
            else { throw ServiceError.response }
            return
        }
        if health == 401 || health == 403 { throw ServiceError.unauthorized }
        guard health == 404 else { throw ServiceError.response }
        let (_, probe) = try await send(method: "GET",
                                        path: ["v1", "jobs", UUID().uuidString.lowercased()])
        if probe == 404 { return }
        if probe == 401 || probe == 403 { throw ServiceError.unauthorized }
        throw ServiceError.response
    }

    func call(method: String, id: UUID? = nil, action: String? = nil,
              body: JobSubmission? = nil) async throws -> ServiceJob {
        var path = ["v1", "jobs"]
        if let id { path.append(id.uuidString.lowercased()) }
        if let action { path.append(action) }
        let (data, status) = try await send(method: method, path: path, body: body)
        if status == 404 { throw ServiceError.missing }
        if status == 401 || status == 403 { throw ServiceError.unauthorized }
        if status == 409 { throw ServiceError.conflict }
        if (400..<500).contains(status), status != 408, status != 429 {
            throw ServiceError.rejected
        }
        guard (200..<300).contains(status), data.count < 32768 else { throw ServiceError.response }
        return try JSONDecoder().decode(ServiceJob.self, from: data)
    }

    /// Real server-side delete (?purge=1): removes snapshot + result.
    /// Distinct from stop (DELETE without purge, keeps data) and from
    /// abandoning local tracking (server untouched).
    func deleteJob(id: UUID) async throws {
        let (_, status) = try await send(method: "DELETE",
                                         path: ["v1", "jobs", id.uuidString.lowercased()],
                                         query: [URLQueryItem(name: "purge", value: "1")])
        if status == 404 { throw ServiceError.missing }
        if status == 401 || status == 403 { throw ServiceError.unauthorized }
        if status == 409 { throw ServiceError.conflict }
        guard (200..<300).contains(status) else { throw ServiceError.response }
    }
}

struct BackendView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @AppStorage("service.address") private var address = ""
    @State private var draftAddress = ""
    @State private var token = ""
    @State private var note = ""
    @State private var recurring = false
    @State private var intervalHours = 24
    @State private var job: ServiceJob?
    @State private var message = ""
    @State private var busy = false
    @State private var confirmAbandon = false
    @State private var showNewMission = false
    @State private var confirmDelete = false
    @State private var confirmStop = false
    @State private var configuredJobID: UUID?
    @State private var loadedConnection = false

    // System red/orange are too pale on light grouped backgrounds at
    // footnote size; use darker adaptive variants in light mode.
    private var errorColor: Color {
        scheme == .dark ? .red : Color(hex: "B42318")
    }
    private var warningColor: Color {
        scheme == .dark ? .orange : Color(hex: "9A5B00")
    }

    /// Long values wrap under their label instead of truncating in a
    /// LabeledContent row.
    private func longValue(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var submitDisabledReason: String? {
        if busy { return nil }
        if active { return "已有任务在跟踪中，先停止或放弃跟踪再提交。" }
        if address.isEmpty { return "先在上方保存服务连接。" }
        if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "先写一句希望 AI 分析什么。"
        }
        if note.count > 3000 { return "分析说明超过 3000 字，请删减。" }
        return nil
    }

    private var active: Bool {
        guard let request = store.data.backendRequest else { return false }
        if let job, job.id == request.requestID { return job.enabled || job.state == "running" || job.state == "queued" }
        return true
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("私人 AI 服务")
                ExpeditionFormCardDescription("连接服务后，提交主线并生成汇报。需要持续跟进时，可开启定期汇报。")
                ExpeditionFormCardDescription("提交后可在此查看结果、同步主线、立即运行或停止任务。")
                ExpeditionField("HTTPS 服务地址") {
                    TextField("HTTPS 服务地址", text: $draftAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .accessibilityLabel("HTTPS 服务地址")
                        .expeditionInput()
                }
                ExpeditionField("服务访问令牌") {
                    SecureField("服务访问令牌", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textContentType(.password)
                        .accessibilityLabel("服务访问令牌")
                        .expeditionInput()
                }
                HStack {
                    Button("测试连接") { Task { await testConnection() } }
                        .expeditionPrimaryButton()
                        .disabled(busy)
                    Button("保存连接") { saveConnection() }
                        .expeditionPrimaryButton()
                        .disabled(busy || active)
                }
                if active {
                    Text("有任务在跟踪中：可以先改地址/令牌并测试连接，但保存新连接前要先在下方放弃本机跟踪，避免跟踪被新服务误清。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            // Feedback sits right under the connection controls that
            // produce it, not at the bottom of the form.
            if !message.isEmpty {
                ExpeditionFormCard {
                    Text(message).font(.footnote)
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("提交主线")
                if let mission = store.current, mission.finishedAt == nil {
                    longValue("主线", mission.title)
                    ExpeditionField("希望 AI 分析什么") {
                        TextField("希望 AI 分析什么", text: $note, axis: .vertical)
                            .lineLimit(1...6)
                            .expeditionInput()
                    }
                    Text("\(note.count)/3000")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(note.count > 3000 ? errorColor : .secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel("已输入 \(note.count) 字，上限 3000 字")
                    Toggle("定期生成汇报", isOn: $recurring)
                    if recurring {
                        HStack {
                            Text("每")
                            Spacer()
                            ScrubCapsule(value: $intervalHours, range: 1...168, label: "汇报间隔小时数", unit: "小时")
                        }
                        Text("服务将定期调用模型，可能产生费用。每次使用提交时的主线快照。")
                            .font(.footnote)
                        if store.data.backendRequest != nil {
                            Text("改动在点「同步当前主线到下次运行」后生效。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button("发送并生成汇报") { Task { await submit(mission) } }
                        .expeditionPrimaryButton()
                        .disabled(active || busy || address.isEmpty || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.count > 3000)
                    if let submitDisabledReason {
                        Text(submitDisabledReason)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ExpeditionFormCardDescription("提交会将主线、进展和协战链接发送给已配置的服务及模型。")
                } else {
                    Text(store.current == nil
                         ? "还没有主线，先设定一条再提交。"
                         : "当前主线已收尾，设定下一条再提交。")
                    Button(store.current == nil ? "设定主线" : "设定下一条主线") {
                        showNewMission = true
                    }
                    .expeditionPrimaryButton()
                }
            }
            if let request = store.data.backendRequest {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("服务任务")
                    if let job {
                        LabeledContent("状态", value: stateLabel(job.state))
                        if job.enabled, let next = job.nextRunAt {
                            LabeledContent("下次运行", value: Date(timeIntervalSince1970: next).formatted())
                        }
                        if let error = job.error {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(errorColor)
                        }
                        if let result = job.result {
                            if job.resultStale == true || job.state == "failed" {
                                Label(oldSnapshotLabel(result), systemImage: "clock.arrow.circlepath")
                                    .font(.footnote).foregroundStyle(warningColor)
                            } else if let done = result.completedAt {
                                Text("汇报时间 " + Date(timeIntervalSince1970: done).formatted())
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Text(result.summary).textSelection(.enabled)
                            if let next = result.next,
                               !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                longValue("建议下一步", next)
                            }
                            if let obstacle = result.obstacle,
                               !obstacle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                longValue("卡点", obstacle)
                            }
                            if store.data.museAppliedIDs?.contains(result.responseID) != true,
                               result.hasAdoptableSuggestion {
                                Button("采纳到主线") { apply(result, request: request) }
                                    .expeditionPrimaryButton()
                            }
                        }
                    }
                    if job?.enabled == true, let mission = store.current,
                       mission.id == request.missionID, mission.finishedAt == nil {
                        Button("同步当前主线到下次运行") {
                            Task { await sync(mission, request: request) }
                        }.disabled(busy || job?.state == "running")
                        Text("同步会替换服务端快照（含上方分析说明与定期设置），下次运行使用新内容；旧汇报会保留并标注为旧快照。").font(.footnote)
                    }
                    if let job, ["failed", "stopped", "completed"].contains(job.state) {
                        Button(job.intervalSeconds > 0 ? "立即运行" : "立即重试") {
                            Task { await retry() }
                        }
                        .expeditionPrimaryButton()
                        .disabled(busy)
                        if job.state == "stopped", job.intervalSeconds > 0 {
                            Text("立即运行会恢复定期汇报并马上跑一次。").font(.footnote)
                        }
                    }
                    Button("刷新汇报") { Task { await refresh() } }.disabled(busy)
                    if active {
                        Button("停止服务任务", role: .destructive) { confirmStop = true }.disabled(busy)
                    }
                    Button("删除服务端数据", role: .destructive) { confirmDelete = true }
                        .disabled(busy || job?.state == "running")
                    Text("删除会真正移除服务端保存的快照与汇报，不可恢复；停止任务和放弃本机跟踪都不会删除服务端数据。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("放弃本机跟踪", role: .destructive) { confirmAbandon = true }
                        .disabled(busy)
                    Text("地址或令牌填错、服务已迁移时用这个：只清除本机入口，服务端任务可能仍在运行。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showNewMission) {
            NavigationStack { MissionEditor(draft: Mission(), isNew: true) }
        }
        .navigationTitle("AI 服务").navigationBarTitleDisplayMode(.inline)
        .topBarBackButton(true, dismiss: dismiss)
        .confirmationDialog("放弃本机跟踪？", isPresented: $confirmAbandon, titleVisibility: .visible) {
            Button("放弃跟踪", role: .destructive) { abandonTracking() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机将不再跟踪这项任务，可以修改连接后重新提交。服务端任务不会被删除，可能仍在运行并产生费用。")
        }
        .confirmationDialog("删除服务端数据？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除服务端数据", role: .destructive) { Task { await deleteServerData() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("服务端保存的主线快照与汇报将被真正删除，不可恢复。本机主线不受影响。")
        }
        .confirmationDialog("停止服务任务？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止任务", role: .destructive) { Task { await stop() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("后续定期运行会停止，服务端已保存的快照与汇报保留，之后可以立即运行恢复。")
        }
        .onAppear {
            // Fill once: reappearing (e.g. back from the new-mission
            // sheet) must not discard unsaved address/token edits.
            guard !loadedConnection else { return }
            loadedConnection = true
            draftAddress = address; token = ServiceCredential.read()
            if note.isEmpty, let request = store.data.backendRequest { note = request.note }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                if store.data.backendRequest != nil && !address.isEmpty && !token.isEmpty { await refresh() }
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
            }
        }
    }

    private func saveConnection() {
        do {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try ServiceClient(address: draftAddress, token: trimmed)
            guard ServiceCredential.save(trimmed) else { throw ServiceError.credential }
            token = trimmed
            address = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            message = "连接已保存。"
        } catch { message = error.localizedDescription }
    }

    @MainActor private func testConnection() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await ServiceClient(address: draftAddress, token: token).testConnection()
            message = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines) == address && token == ServiceCredential.read()
                ? "连接正常，地址可达且令牌被接受。"
                : "连接正常，地址可达且令牌被接受。记得点保存连接。"
        } catch { message = error.localizedDescription }
    }

    private func abandonTracking() {
        if store.update({ $0.backendRequest = nil }) {
            job = nil
            message = "已放弃本机跟踪。可以修改连接，测试通过后重新提交。"
        } else {
            message = "本机保存失败，跟踪入口未清除。"
        }
    }

    private func client() throws -> ServiceClient {
        try ServiceClient(address: address, token: ServiceCredential.read())
    }

    @MainActor private func submit(_ mission: Mission) async {
        guard !busy, !active else { return }
        busy = true
        defer { busy = false }
        let links = store.data.crew.filter { $0.missionID == mission.id }.map(\.reference)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let request = MuseRequest(mission: mission, note: note, sources: Array(links.prefix(15)))
        do {
            let service = try client()
            guard store.update({ $0.backendRequest = request }) else {
                message = "本机保存失败，尚未发送。"
                return
            }
            let response = try await service.call(method: "POST", body: .init(
                request: request, intervalSeconds: recurring ? intervalHours * 3600 : 0))
            job = response
            message = "已提交到服务。"
        } catch ServiceError.rejected {
            _ = store.update { $0.backendRequest = nil }
            message = ServiceError.rejected.localizedDescription
        } catch {
            message = "发送结果尚未确认，请刷新汇报。"
        }
    }

    @MainActor private func refresh() async {
        guard !busy, let request = store.data.backendRequest else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await client().call(method: "GET", id: request.requestID)
            if let report = result.result { try report.validate(for: request) }
            job = result
            if configuredJobID != result.id {
                configuredJobID = result.id
                recurring = result.intervalSeconds > 0
                if result.intervalSeconds > 0 {
                    intervalHours = min(168, max(1, result.intervalSeconds / 3600))
                }
            }
        } catch ServiceError.missing {
            _ = store.update { $0.backendRequest = nil }
            job = nil
            message = "服务中没有这项任务，可以重新提交。"
        } catch { message = error.localizedDescription }
    }

    @MainActor private func sync(_ mission: Mission, request: MuseRequest) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let links = store.data.crew.filter { $0.missionID == mission.id }.map(\.reference)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let currentNote = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? request.note : note
        let updated = MuseRequest(mission: mission, note: currentNote,
                                  sources: Array(links.prefix(15)), requestID: request.requestID)
        do {
            let response = try await client().call(method: "PUT", id: request.requestID,
                                                   body: .init(request: updated,
                                                               intervalSeconds: recurring ? intervalHours * 3600 : 0))
            guard store.update({ $0.backendRequest = updated }) else {
                message = "服务已同步，本机保存失败。请停止任务后重新提交。"
                return
            }
            job = response
            message = "已同步，下次运行使用当前主线。"
        } catch { message = error.localizedDescription }
    }

    @MainActor private func stop() async {
        guard !busy, let request = store.data.backendRequest else { return }
        busy = true
        defer { busy = false }
        do {
            job = try await client().call(method: "DELETE", id: request.requestID)
            message = "已停止后续运行。已发出的模型请求可能仍会完成。"
        } catch { message = error.localizedDescription }
    }

    @MainActor private func retry() async {
        guard !busy, let request = store.data.backendRequest else { return }
        busy = true
        defer { busy = false }
        do {
            job = try await client().call(method: "POST", id: request.requestID, action: "retry")
            message = "已排队，马上重新运行。旧汇报会保留到新结果出来。"
        } catch { message = error.localizedDescription }
    }

    @MainActor private func deleteServerData() async {
        guard !busy, let request = store.data.backendRequest else { return }
        busy = true
        defer { busy = false }
        do {
            try await client().deleteJob(id: request.requestID)
            _ = store.update { $0.backendRequest = nil }
            job = nil
            configuredJobID = nil
            message = "服务端数据已删除。"
        } catch ServiceError.missing {
            _ = store.update { $0.backendRequest = nil }
            job = nil
            message = "服务中已没有这项任务，本机跟踪已清除。"
        } catch { message = error.localizedDescription }
    }

    private func oldSnapshotLabel(_ result: MuseReply) -> String {
        if let done = result.completedAt {
            return "上次汇报（旧快照，" + Date(timeIntervalSince1970: done).formatted() + "）"
        }
        return "上次汇报（旧快照）"
    }

    private func apply(_ result: MuseReply, request: MuseRequest) {
        guard let index = store.data.missions.firstIndex(where: { $0.id == request.missionID }),
              store.data.museAppliedIDs?.contains(result.responseID) != true else { return }
        var mission = store.data.missions[index]
        do {
            try result.apply(to: &mission, request: request)
            if store.update({
                $0.missions[index] = mission
                var ids = $0.museAppliedIDs ?? []
                ids.insert(result.responseID)
                $0.museAppliedIDs = ids
            }) { message = "已采纳到主线。" }
        } catch { message = error.localizedDescription }
    }

    private func stateLabel(_ state: String) -> String {
        switch state {
        case "queued": return "等待执行"
        case "running": return "分析中"
        case "completed": return "汇报完成"
        case "failed": return "执行失败"
        case "stopped": return "已停止"
        default: return state
        }
    }
}
