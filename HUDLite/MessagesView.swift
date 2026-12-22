import SwiftUI

struct MessagesView: View {
    @EnvironmentObject private var store: HUDStore
    let openToday: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let alerts = store.alerts(on: context.date)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("消息").font(.largeTitle.bold())
                    if alerts.isEmpty {
                        ContentUnavailableView("暂无待处理消息", systemImage: "tray")
                    }
                    ForEach(alerts) { alert in
                        Button {
                            if store.update({
                                $0.readIDs.insert(alert.id)
                                $0.selectedMissionID = alert.missionID
                            }) { openToday() }
                        } label: {
                            HStack {
                                if !store.data.readIDs.contains(alert.id) {
                                    Circle().fill(HUDTheme.unreadRed).frame(width: 7, height: 7)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(alert.title).font(.headline)
                                    Text(alert.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
        }
    }
}
