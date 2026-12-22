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
    let error: String?
}

private enum ServiceError: LocalizedError {
    case configuration, response, credential, rejected, missing
    var errorDescription: String? {
        switch self {
        case .configuration: return "请填写有效的 HTTPS 服务地址和访问令牌。"
        case .response: return "服务没有返回有效结果，请检查地址、令牌和服务状态。"
        case .credential: return "无法将令牌保存到钥匙串。"
        case .rejected: return "服务拒绝了请求，请检查地址、令牌和任务内容。"
        case .missing: return "服务中找不到这项任务。"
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
              components.path.isEmpty || components.path == "/",
              token.count >= 32 else { throw ServiceError.configuration }
        var permitted = components.scheme == "https"
        #if DEBUG
        if components.scheme == "http" && ["localhost", "127.0.0.1"].contains(host) { permitted = true }
        #endif
        guard permitted else { throw ServiceError.configuration }
        base = url
        self.token = token
    }

    func call(method: String, id: UUID? = nil, body: JobSubmission? = nil) async throws -> ServiceJob {
        var url = base.appendingPathComponent("v1").appendingPathComponent("jobs")
        if let id { url.appendPathComponent(id.uuidString.lowercased()) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.response }
        if http.statusCode == 404 { throw ServiceError.missing }
        if (400..<500).contains(http.statusCode), http.statusCode != 408, http.statusCode != 429 {
            throw ServiceError.rejected
        }
        guard (200..<300).contains(http.statusCode), data.count < 32768 else { throw ServiceError.response }
        return try JSONDecoder().decode(ServiceJob.self, from: data)
    }
}

struct BackendView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("service.address") private var address = ""
    @State private var draftAddress = ""
    @State private var token = ""
    @State private var note = ""
    @State private var recurring = false
    @State private var intervalHours = 24
    @State private var job: ServiceJob?
    @State private var message = ""
    @State private var busy = false

    private var active: Bool {
        guard let request = store.data.backendRequest else { return false }
        if let job, job.id == request.requestID { return job.enabled || job.state == "running" || job.state == "queued" }
        return true
    }

    var body: some View {
        Form {
            Section("私人 AI 服务") {
                Text("连接你运行的 Ouchef 服务。服务端调用模型并保存任务，访问令牌保存在本机钥匙串。")
                    .font(.footnote)
                TextField("HTTPS 服务地址", text: $draftAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL).disabled(active)
                SecureField("服务访问令牌", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(active)
                Button("保存连接") { saveConnection() }.disabled(active || busy)
            }
            Section("提交主线") {
                if let mission = store.current, mission.finishedAt == nil {
                    LabeledContent("主线", value: mission.title)
                    TextField("希望 AI 分析什么", text: $note, axis: .vertical)
                    Toggle("定期生成汇报", isOn: $recurring).disabled(active)
                    if recurring {
                        Stepper("每 \(intervalHours) 小时", value: $intervalHours, in: 1...168)
                            .disabled(active)
                        Text("服务将定期调用模型，可能产生费用。每次使用提交时的主线快照。")
                            .font(.footnote)
                    }
                    Button("发送并生成汇报") { Task { await submit(mission) } }
                        .disabled(active || busy || address.isEmpty || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.count > 3000)
                    Text("提交会将主线、进展和协战链接发送给已配置的服务及模型。")
                        .font(.footnote)
                } else {
                    Text("先在今日面板设定主线。")
                }
            }
            if let request = store.data.backendRequest {
                Section("服务任务") {
                    if let job {
                        LabeledContent("状态", value: stateLabel(job.state))
                        if job.enabled, let next = job.nextRunAt {
                            LabeledContent("下次运行", value: Date(timeIntervalSince1970: next).formatted())
                        }
                        if let error = job.error { Text(error).foregroundStyle(.red) }
                        if let result = job.result {
                            Text(result.summary).textSelection(.enabled)
                            if let next = result.next { LabeledContent("建议下一步", value: next) }
                            if let obstacle = result.obstacle { LabeledContent("卡点", value: obstacle) }
                            if store.data.museAppliedIDs?.contains(result.responseID) != true,
                               result.next != nil || result.obstacle != nil {
                                Button("采纳到主线") { apply(result, request: request) }
                            }
                        }
                    }
                    if job?.enabled == true, let mission = store.current,
                       mission.id == request.missionID, mission.finishedAt == nil {
                        Button("同步当前主线到下次运行") {
                            Task { await sync(mission, request: request) }
                        }.disabled(busy || job?.state == "running")
                        Text("同步会替换服务端快照，下次定时运行使用新内容。").font(.footnote)
                    }
                    Button("刷新汇报") { Task { await refresh() } }.disabled(busy)
                    if active {
                        Button("停止服务任务", role: .destructive) { Task { await stop() } }.disabled(busy)
                    } else {
                        Button("清除本机任务入口") {
                            if store.update({ $0.backendRequest = nil }) { job = nil }
                        }
                    }
                }
            }
            if !message.isEmpty { Section { Text(message).font(.footnote) } }
        }
        .navigationTitle("AI 服务").navigationBarTitleDisplayMode(.inline)
        .onAppear { draftAddress = address; token = ServiceCredential.read() }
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
            _ = try ServiceClient(address: draftAddress, token: token)
            guard ServiceCredential.save(token) else { throw ServiceError.credential }
            address = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            message = "连接已保存。"
        } catch { message = error.localizedDescription }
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
        let updated = MuseRequest(mission: mission, note: request.note,
                                  sources: Array(links.prefix(15)), requestID: request.requestID)
        do {
            let response = try await client().call(method: "PUT", id: request.requestID,
                                                   body: .init(request: updated, intervalSeconds: 0))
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
