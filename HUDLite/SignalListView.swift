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

/// “查看全部”：本地提醒 + 远端信号，一处可查、可读、可清除。
struct AllSignalsView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSignal: RemoteSignal?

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
        }
        .navigationTitle("全部信号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                TopBarCircleButton(systemName: "xmark", label: "关闭") { dismiss() }
            }
        }
        .sheet(item: $selectedSignal) { signal in
            NavigationStack { RemoteSignalDetailView(signal: signal) }
        }
    }
}
