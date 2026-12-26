import SwiftUI

struct MessagesView: View {
    @EnvironmentObject private var store: HUDStore
    let openToday: () -> Void
    @State private var showInbox = false
    @State private var crewMission: Mission?
    @State private var showNewMission = false
    @StateObject private var router = NotificationManager.router
    @State private var selectedSignal: RemoteSignal?
    @State private var selectedFeed: FeedItem?
    @State private var showAllSignals = false

    var body: some View {
        NavigationStack {
            ChatView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        TopBarCircleButton(systemName: inboxHasUnread ? "tray.full.fill" : "tray",
                                           label: inboxHasUnread ? "信号，有未读" : "信号") { showInbox = true }
                    }
                }
        }
        .sheet(isPresented: $showInbox) {
            // Sheets triggered from inside the inbox live here, not on
            // the root: two sheets on one view race, and the second
            // sometimes never presents.
            NavigationStack { inboxSheet }
                .sheet(item: $selectedSignal) { signal in
                    NavigationStack { RemoteSignalDetailView(signal: signal) }
                }
                .sheet(item: $selectedFeed) { item in
                    NavigationStack { FeedDetailView(item: item) }
                }
                .sheet(isPresented: $showAllSignals) {
                    NavigationStack { AllSignalsView() }
                }
        }
        .sheet(item: $crewMission) { mission in
            NavigationStack { CrewList(mission: mission) }
        }
        .sheet(isPresented: $showNewMission) {
            NavigationStack { MissionEditor(draft: Mission(), isNew: true) }
        }
        .onChange(of: router.pendingSignalID) { _, signalID in
            // Remote-signal notification tap: open the inbox on that signal.
            guard let signalID else { return }
            showInbox = true
            selectedSignal = NotificationManager.visibleRemoteSignals(store: store)
                .first { $0.id == signalID }
            router.pendingSignalID = nil
        }
        .onChange(of: showInbox) { _, open in
            // Refresh the remote list when the inbox opens, so a signal
            // fetched since launch is already there.
            guard open else { return }
            Task { await NotificationManager.refreshRemoteSignals(store: store) }
        }
    }

    private var inboxHasUnread: Bool {
        store.alerts(on: Date()).contains(where: { !store.data.readIDs.contains($0.id) })
            || NotificationManager.hasUnreadRemoteSignals(store: store)
    }

    private var inboxSheet: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let alerts = store.alerts(on: context.date)
            let remote = NotificationManager.visibleRemoteSignals(store: store)
            // Same single brief as Today: Worker text when cached for
            // today, else the local four lines ("本机版").
            let brief = MorningBrief.lines(store: store, on: context.date)
            ExpeditionFormPage {
                ExpeditionFormCard {
                    ExpeditionFormCardTitle(brief.source == .local ? "晨间简报 · 本机版" : "晨间简报")
                    Text(brief.lines.joined(separator: "\n"))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if brief.source == .local && MorningBrief.remoteUnreachable {
                        Text("远端没连上。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("今日派遣")
                    Text(dispatchTitle).font(.headline)
                    Text(dispatchDetail).font(.subheadline).foregroundStyle(.secondary)
                    if store.current?.finishedAt != nil || store.current == nil {
                        Button(store.current == nil ? "设定主线" : "设定下一条主线") {
                            showInbox = false
                            showNewMission = true
                        }
                    }
                    Button("返回今日") {
                        showInbox = false
                        openToday()
                    }
                }
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("待处理信号")
                    if alerts.isEmpty {
                        Text("暂无待处理信号").foregroundStyle(.secondary)
                    } else {
                        ExpeditionRowGroup {
                            ForEach(alerts) { alert in
                                Button {
                                    let mission = store.data.missions.first { $0.id == alert.missionID }
                                    guard store.update({
                                        $0.readIDs.insert(alert.id)
                                        $0.selectedMissionID = alert.missionID
                                    }) else { return }
                                    showInbox = false
                                    if alert.isCrewReview, let mission {
                                        crewMission = mission
                                    } else {
                                        openToday()
                                    }
                                } label: {
                                    ExpeditionRow {
                                        ExpeditionRowContent {
                                            ExpeditionRowTitle(alert.title)
                                            ExpeditionRowDescription(alert.detail)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                ExpeditionFormCard {
                    ExpeditionFormCardTitle("远端信号")
                    if remote.isEmpty {
                        Text(NotificationManager.remoteUnreachable ? "远端没连上。" : "暂无远端信号")
                            .foregroundStyle(.secondary)
                    } else {
                        ExpeditionRowGroup {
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
                            ForEach(Array(store.data.feed.prefix(3))) { item in
                                Button { selectedFeed = item } label: {
                                    ExpeditionRow {
                                        ExpeditionRowContent {
                                            ExpeditionRowTitle(item.title)
                                            ExpeditionRowDescription(
                                                [item.source.rawValue, item.time]
                                                    .filter { !$0.isEmpty }.joined(separator: " · "))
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
                    Button("查看全部信号与资讯") { showAllSignals = true }
                        .font(.subheadline.bold())
                        .foregroundStyle(ExpeditionStyle.mintTextBright)
                        .frame(minHeight: 44)
                }
            }
            .navigationTitle("信号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    TopBarCircleButton(systemName: "xmark", label: "关闭") { showInbox = false }
                }
            }
        }
    }

    private var dispatchTitle: String {
        guard let mission = store.current, mission.finishedAt == nil else {
            return store.current == nil ? "领取第一条主线" : "设定下一条主线"
        }
        if !mission.assumption.isEmpty && !mission.verified { return "验证共同前提" }
        if mission.status == .blocked { return "处理当前卡点" }
        return "推进 · " + mission.title
    }

    private var dispatchDetail: String {
        guard let mission = store.current, mission.finishedAt == nil else {
            return store.current == nil
                ? "先写下通关条件和验收方。若还没有方向，打开新手任务，试着从十年后的结局倒推。"
                : "上一条主线已收尾。写下下一条的目标、今天的下一步和怎样算通过。"
        }
        if !mission.assumption.isEmpty && !mission.verified {
            return "找任务 NPC 或独立来源核实这一前提：\(mission.assumption)"
        }
        if mission.status == .blocked { return "当前卡点：\(mission.obstacle)。先选一个能验证它的小动作。" }
        return mission.next.isEmpty ? "选一个今天能完成的最小行动。" : mission.next
    }
}
