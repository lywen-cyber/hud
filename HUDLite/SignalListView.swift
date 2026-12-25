import SwiftUI

/// One remote signal: full content, mark-read / clear actions.
/// Read and cleared ids live in HUDData (readSignalIDs /
/// dismissedSignalIDs), so the state survives relaunch.
struct RemoteSignalDetailView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let signal: RemoteSignal

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle(signal.title)
                Text(signal.content)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if !signal.type.isEmpty {
                    Text("类型：\(signal.type)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("收到：\(signal.createdAt)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ExpeditionFormCard {
                if NotificationManager.isRemoteSignalRead(signal, store: store) {
                    Text("已读").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Button("标为已读") {
                        _ = store.update { $0.readSignalIDs.insert(signal.id) }
                    }
                    .accessibilityIdentifier("remote-signal-mark-read")
                }
                Button("清除", role: .destructive) {
                    _ = store.update {
                        $0.dismissedSignalIDs.insert(signal.id)
                        $0.readSignalIDs.remove(signal.id)
                    }
                    dismiss()
                }
                .accessibilityIdentifier("remote-signal-dismiss")
            }
        }
        .navigationTitle("远端信号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
    }
}

/// “查看全部”：本地提醒 + 远端信号 + 全部资讯，一处可查、可读、可清除。
/// 资讯的正文与链接在这里展开；链接只接受 https。
struct AllSignalsView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSignal: RemoteSignal?
    @State private var selectedFeed: FeedItem?

    private var alerts: [HUDStore.Alert] { store.alerts(on: Date()) }
    private var remote: [RemoteSignal] {
        NotificationManager.visibleRemoteSignals(store: store)
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle("待处理信号")
                if alerts.isEmpty && remote.isEmpty {
                    Text(NotificationManager.remoteUnreachable ? "远端没连上。" : "暂无待处理信号")
                        .foregroundStyle(.secondary)
                } else {
                    ExpeditionRowGroup {
                        ForEach(alerts) { alert in
                            ExpeditionRow {
                                ExpeditionRowContent {
                                    ExpeditionRowTitle(alert.title)
                                    ExpeditionRowDescription(alert.detail)
                                }
                                ExpeditionRowActions {
                                    if store.data.readIDs.contains(alert.id) {
                                        Text("已读").font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        Button("标为已读") {
                                            _ = store.update { $0.readIDs.insert(alert.id) }
                                        }
                                        .font(.caption.bold())
                                    }
                                }
                            }
                        }
                        ForEach(remote) { signal in
                            Button { selectedSignal = signal } label: {
                                ExpeditionRow {
                                    ExpeditionRowIcon("waveform.path")
                                    ExpeditionRowContent {
                                        ExpeditionRowTitle(signal.title)
                                        ExpeditionRowDescription(signal.content)
                                    }
                                    if !NotificationManager.isRemoteSignalRead(signal, store: store) {
                                        Circle().fill(ExpeditionStyle.mint)
                                            .frame(width: 8, height: 8)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if NotificationManager.remoteUnreachable {
                        Text("远端没连上。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            ExpeditionFormCard {
                ExpeditionFormCardTitle("资讯")
                if store.data.feed.isEmpty {
                    Text("暂无资讯").foregroundStyle(.secondary)
                } else {
                    ExpeditionRowGroup {
                        ForEach(store.data.feed) { item in
                            Button { selectedFeed = item } label: {
                                ExpeditionRow {
                                    ExpeditionRowContent {
                                        ExpeditionRowTitle(item.title)
                                        ExpeditionRowDescription(
                                            [item.source.rawValue, item.time]
                                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                        if let body = item.body, !body.isEmpty {
                                            ExpeditionRowDescription(body)
                                        }
                                    }
                                    if item.unread {
                                        Circle().fill(ExpeditionStyle.mint)
                                            .frame(width: 8, height: 8)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .navigationTitle("全部信号与资讯")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
        .sheet(item: $selectedSignal) { signal in
            NavigationStack { RemoteSignalDetailView(signal: signal) }
        }
        .sheet(item: $selectedFeed) { item in
            NavigationStack { FeedDetailView(item: item) }
        }
    }
}

/// One feed item: full body, tappable https link, mark-read.
struct FeedDetailView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    let item: FeedItem

    /// Only https links with a host are tappable; anything else is shown
    /// as plain text, never opened.
    static func httpsLink(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: raw), url.scheme == "https", url.host != nil
        else { return nil }
        return url
    }

    var body: some View {
        ExpeditionFormPage {
            ExpeditionFormCard {
                ExpeditionFormCardTitle(item.title)
                Text([item.source.rawValue, item.time]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
                if let body = item.body, !body.isEmpty {
                    Text(body).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                if let link = Self.httpsLink(item.link) {
                    Link("打开链接", destination: link)
                } else if let link = item.link, !link.isEmpty {
                    Text(link).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if item.unread {
                ExpeditionFormCard {
                    Button("标为已读") {
                        _ = store.update { data in
                            if let index = data.feed.firstIndex(where: { $0.id == item.id }) {
                                data.feed[index].unread = false
                            }
                        }
                        dismiss()
                    }
                    .accessibilityIdentifier("feed-mark-read")
                }
            }
        }
        .navigationTitle("资讯")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
    }
}
