import Security
import SwiftUI

/// 隐私三件套（学 wanman，见 Ou隐私方案-20261225.md）：
/// 首次发消息前征得同意、隐私页、“Ou 了解的我”。
/// 内容照方案写，不自己加新东西。
///
/// - 首次同意：只在 ChatView.send 里拦一次，同意状态只存本机。
/// - 隐私页：权限三列表 + 处理方表，入口在工具页。
/// - “Ou 了解的我”：读 Worker GET /v1/memory，逐条可删
///   （DELETE /v1/memory/{id}，Worker 已有这个接口）。

// MARK: - 同意状态（只存本机）

enum PrivacyConsent {
    static let defaultsKey = "privacy.consent.v1"
    /// UI 测试用的启动参数：带上它，App 启动时把同意状态清掉，
    /// 这样首次发送的测试每次重跑都一样。
    static let resetLaunchArgument = "-privacy-reset-consent"
    /// 测试用：启动即视为已同意，免得首次发送的测试被同意页拦住。
    static let grantLaunchArgument = "-privacy-consent-granted"

    static var isGranted: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    static func grant() {
        UserDefaults.standard.set(true, forKey: defaultsKey)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}

// MARK: - 处理方表（方案第二部分）

struct PrivacyProcessor: Identifiable {
    var id: String { name }
    let name: String
    let purpose: String
    let receives: String
    let location: String

    static let all: [PrivacyProcessor] = [
        .init(name: "DeepSeek（经 Cloudflare Worker / OpenRouter）",
              purpose: "写回复、推进任务、整理目标",
              receives: "消息、任务内容；允许时还有健康每日合计、日历忙闲时段",
              location: "中国（模型方）"),
        .init(name: "AssemblyAI",
              purpose: "语音转文字、语音通话",
              receives: "语音录音",
              location: "美国"),
        .init(name: "Cloudflare",
              purpose: "服务托管、数据库、文件存储",
              receives: "服务存储的所有信息",
              location: "全球网络"),
        .init(name: "Apple",
              purpose: "发送通知",
              receives: "推送令牌和通知内容",
              location: "美国"),
    ]
}

// MARK: - 权限三列表（方案第二部分）

struct PrivacyPermission: Identifiable {
    var id: String { title }
    let title: String
    /// 用到什么。
    let used: String
    /// 什么离开手机。
    let leavesPhone: String
    /// 用来干什么。
    let purpose: String

    static let all: [PrivacyPermission] = [
        .init(title: "健康（只读）",
              used: "每天的步数、锻炼分钟数、活动能量合计，最近一次体重，睡眠时长",
              leavesPhone: "只有这些每日合计会发给后端。不读单条记录，从不写入“健康”。",
              purpose: "规划健康目标、给做到的事打勾"),
        .init(title: "日历",
              used: "有安排的时间段的开始和结束时间",
              leavesPhone: "只发忙闲时段。标题、地点、备注、参与人不读不发。",
              purpose: "把事排在有空的时候；排好的事写进手机上一个叫“Ou”的日历"),
        .init(title: "麦克风",
              used: "说话或通话时的录音",
              leavesPhone: "录音发给语音服务，用完即走。",
              purpose: "语音转文字、实时语音通话"),
        .init(title: "照片",
              used: "现在不读",
              leavesPhone: "什么都不发。",
              purpose: "以后只在你要求时，把聊天里的照片存进相册"),
        .init(title: "通知",
              used: "推送令牌",
              leavesPhone: "推送令牌和通知内容发给 Apple。",
              purpose: "把通知送到你手机上"),
        .init(title: "定位",
              used: "现在不用",
              leavesPhone: "什么都不发。",
              purpose: "以后要用，必须先在对话里征求同意，只在使用期间用，约 100 米精度，从不在后台用"),
        .init(title: "记忆",
              used: "AI 记下的喜好和事实",
              leavesPhone: "记忆同步到云端（Worker），对话时才取回来用。",
              purpose: "让 AI 在对话里记得你；在“Ou 了解的我”里随时能看能删"),
        .init(title: "钱包",
              used: "你手填的金额",
              leavesPhone: "什么都不发，只存本机。",
              purpose: "记开支和计划"),
    ]
}

// MARK: - 共用的小组件

private struct PrivacyLine: View {
    let label: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.bold()).foregroundStyle(ExpeditionStyle.muted)
            Text(text).font(.subheadline).foregroundStyle(ExpeditionStyle.ink)
        }
    }
}

private struct PrivacyProcessorCard: View {
    let processor: PrivacyProcessor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(processor.name).font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.ink)
            Text("用来干什么：\(processor.purpose)")
                .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
            Text("收到什么：\(processor.receives)")
                .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
            Text("所在地：\(processor.location)")
                .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 首次发消息前的同意

struct PrivacyConsentSheet: View {
    var onAgree: () -> Void
    var onDecline: () -> Void

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("发消息之前，先看一眼")
                ExpeditionFormCardDescription(
                    "下面这些服务会收到你的消息。点了同意，这条消息才会发出去；不同意就不发。同意只存在这台手机上。")
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("谁会收到你的消息")
                ForEach(PrivacyProcessor.all) { processor in
                    PrivacyProcessorCard(processor: processor)
                }
            }
            Button("同意并发送") { onAgree() }
                .expeditionPrimaryButton()
                .accessibilityIdentifier("privacy-consent-agree")
            Button("以后再说") { onDecline() }
                .foregroundStyle(ExpeditionStyle.muted)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("privacy-consent-decline")
        }
        .navigationTitle("隐私与数据")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("privacy-consent-sheet")
    }
}

// MARK: - 隐私页

struct PrivacyView: View {
    @EnvironmentObject private var store: HUDStore
    @State private var showDeleteAllConfirm = false
    @State private var deleteAllResult: String?
    @State private var isDeletingAll = false

    var body: some View {
        ExpeditionFormPage {
            VStack(alignment: .leading, spacing: 16) {
                Text("每个权限写清三件事：用到什么、什么离开手机、用来干什么。")
                    .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                ForEach(PrivacyPermission.all) { permission in
                    ExpeditionFormCard {
                        ExpeditionFormCardTitle(permission.title)
                        PrivacyLine(label: "用到什么", text: permission.used)
                        PrivacyLine(label: "什么离开手机", text: permission.leavesPhone)
                        PrivacyLine(label: "用来干什么", text: permission.purpose)
                    }
                }
            }
            .accessibilityIdentifier("privacy-permissions")

            VStack(alignment: .leading, spacing: 16) {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("谁会收到你的信息")
                    ForEach(PrivacyProcessor.all) { processor in
                        PrivacyProcessorCard(processor: processor)
                    }
                }
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("内容怎么处理")
                    Text("内容不用于广告，不出售，不拿健康数据做营销和挖掘，不用内容训练 AI 模型（以各模型服务商的实际条款为准）。")
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                }
                NavigationLink {
                    MemoryView()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ou 了解的我")
                                .font(.headline).foregroundStyle(ExpeditionStyle.ink)
                            Text("AI 记下的喜好和事实，在这里能看能删")
                                .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(ExpeditionStyle.muted)
                    }
                    .padding(16)
                    .expeditionPanel()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("privacy-memory-link")
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("删除全部数据")
                    Text("删掉云端记忆和这台手机上的全部数据：主线、灵感、聊天记录、钱包、记忆和连接，删完找不回来。")
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                    Button("删除我的全部数据", role: .destructive) {
                        showDeleteAllConfirm = true
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(isDeletingAll)
                    .accessibilityIdentifier("privacy-delete-all")
                    if let deleteAllResult {
                        Text(deleteAllResult)
                            .font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("privacy-delete-all-result")
                    }
                }
            }
            .accessibilityIdentifier("privacy-processors")
        }
        .navigationTitle("隐私与数据")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("privacy-page")
        .alert("删除全部数据？", isPresented: $showDeleteAllConfirm) {
            Button("删除全部", role: .destructive) { Task { await deleteAll() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("云端记忆和这台手机上的主线、灵感、聊天记录、钱包、记忆、连接都会删掉，删完找不回来。")
        }
    }

    private func deleteAll() async {
        guard !isDeletingAll else { return }
        isDeletingAll = true
        defer { isDeletingAll = false }
        deleteAllResult = await DeleteAllData.perform(store: store)
    }
}

// MARK: - 删除全部数据

/// “删除我的全部数据”：云端记忆逐条删 + 本地三份 JSON
/// （state.json / chat.json / memory.json）+ 清 UserDefaults
/// + 删 Keychain。哪一步失败都不中断其余步骤；最后告诉用户
/// 哪些删了、哪些没删掉，让用户再试一次。
enum DeleteAllData {
    /// 聊天页收到后清掉内存里的消息（主聊和主线会话都一样）。
    static let didDeleteNotification = Notification.Name("hud.delete-all-data")

    @MainActor
    static func perform(store: HUDStore) async -> String {
        var failures: [String] = []
        // 1. 云端记忆：先取列表再逐条删（404 当已删）。没连上后端
        // 就跳过云端，只删本机。
        if ChatWorkerConfig.isConfigured {
            do {
                let entries = try await ChatWorkerClient.stored().fetchMemory()
                for entry in entries {
                    do {
                        try await MemoryDelete.perform(id: entry.id)
                    } catch {
                        failures.append("云端记忆")
                        break
                    }
                }
                CloudMemoryStore.save([])
            } catch {
                failures.append("云端记忆")
            }
        }
        // 2. 本地三份 JSON：主线/灵感/钱包、聊天记录、本地记忆。
        store.deleteLocalData()
        MemoryStore.shared.deleteLocalData()
        await ChatHistoryStore.deleteFile()
        // 3. UserDefaults 整域清掉：连接地址、同意状态、缓存全在内。
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        // 4. Keychain：Worker 令牌、Apple 账号；private-service 那条
        // 现在代码里没有对应入口，按名删，找不到也不报错。
        _ = ChatWorkerCredential.save("")
        AppleAccountStore.delete()
        deleteKeychainService("com.hudlite.app.private-service")
        // 5. 通知聊天页清掉内存里的消息。
        NotificationCenter.default.post(name: didDeleteNotification, object: nil)
        if failures.isEmpty {
            return "全部数据已删除。"
        }
        return "本地数据已删除，但\(failures.joined(separator: "、"))没删掉，请稍后再试一次。"
    }

    private static func deleteKeychainService(_ service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - “Ou 了解的我”：云端记忆，逐条可删

/// DELETE /v1/memory/{id} 的请求拼法，照 ChatWorkerClient.send 的
/// 做法（Bearer 令牌 + 60 秒超时）。ChatWorkerClient 不能改，
/// 所以删除走这里，不动它。
enum MemoryDelete {
    static func url(base: URL, id: String) -> URL {
        var url = base
        url.appendPathComponent("v1")
        url.appendPathComponent("memory")
        url.appendPathComponent(id)
        return url
    }

    static func perform(id: String) async throws {
        let client = try ChatWorkerClient.stored()
        var request = URLRequest(url: url(base: client.base, id: id), timeoutInterval: 60)
        request.httpMethod = "DELETE"
        request.setValue("Bearer " + client.token, forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatWorkerError.failed }
        switch http.statusCode {
        case 200..<300, 404: return // 404 当作已经删掉了。
        case 401, 403: throw ChatWorkerError.unauthorized
        default: throw ChatWorkerError.failed
        }
    }
}

enum MemoryKindLabel {
    static func label(for kind: String) -> String {
        switch kind {
        case "lesson": return "教训"
        case "rule": return "规矩"
        default: return "事实"
        }
    }
}

struct MemoryView: View {
    @State private var entries: [MemoryEntry] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var notConfigured = false
    @State private var deletingEntry: MemoryEntry?
    @State private var showDeleteConfirm = false

    var body: some View {
        ExpeditionFormPage {
            if notConfigured {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("还没有 Worker 地址或访问令牌")
                    ExpeditionFormCardDescription(
                        "连上后端后，这里会列出 AI 记下的东西，每条都能删。")
                }
                .accessibilityIdentifier("memory-not-configured")
            }
            if CloudMemoryStore.remoteUnreachable, error == nil, !notConfigured, !isLoading {
                ExpeditionFormCard {
                    Text("远端没连上。").foregroundStyle(.secondary)
                }
            }
            if let error {
                ExpeditionFormCard {
                    Text(error).foregroundStyle(.red)
                    Button("重试") { Task { await load() } }
                        .font(.subheadline.bold())
                }
            }
            if !isLoading, entries.isEmpty, !notConfigured, error == nil {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("AI 还没记下什么")
                    ExpeditionFormCardDescription(
                        "聊天里让 AI 记住的东西，确认后会出现在这里。")
                }
                .accessibilityIdentifier("memory-empty")
            }
            if isLoading, entries.isEmpty {
                ProgressView("正在读取…")
                    .frame(maxWidth: .infinity)
            }
            ForEach(entries) { entry in
                ExpeditionFormCard {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(MemoryKindLabel.label(for: entry.kind))
                                .font(.caption.bold()).foregroundStyle(ExpeditionStyle.mintText)
                            Text(entry.content)
                                .font(.subheadline).foregroundStyle(ExpeditionStyle.ink)
                            Text(Self.displayDate(entry.createdAt))
                                .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        }
                        Spacer(minLength: 0)
                        Button {
                            deletingEntry = entry
                            showDeleteConfirm = true
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityIdentifier("memory-delete")
                        .accessibilityLabel("删除这条记忆")
                    }
                }
            }
        }
        .navigationTitle("Ou 了解的我")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("memory-page")
        .task { await load() }
        .alert("删除这条记忆？", isPresented: $showDeleteConfirm, presenting: deletingEntry) { entry in
            Button("删除", role: .destructive) { Task { await delete(entry) } }
            Button("取消", role: .cancel) { deletingEntry = nil }
        } message: { entry in
            Text(entry.content)
        }
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard ChatWorkerConfig.isConfigured else {
            notConfigured = true
            entries = CloudMemoryStore.cached()
            return
        }
        do {
            let fetched = try await ChatWorkerClient.stored().fetchMemory()
            entries = fetched
            CloudMemoryStore.save(fetched)
            CloudMemoryStore.remoteUnreachable = false
            error = nil
        } catch {
            self.error = error.localizedDescription
            entries = CloudMemoryStore.cached()
        }
    }

    private func delete(_ entry: MemoryEntry) async {
        do {
            try await MemoryDelete.perform(id: entry.id)
            entries.removeAll { $0.id == entry.id }
            CloudMemoryStore.save(entries)
            deletingEntry = nil
        } catch {
            self.error = "删除失败，请稍后再试。"
            deletingEntry = nil
        }
    }

    static func displayDate(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: iso) {
            return DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
        }
        return iso
    }
}
