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
        .toolbar { Button("关闭") { dismiss() } }
    }
}
