import SwiftUI

struct MessagesView: View {
    @EnvironmentObject private var store: HUDStore
    let openToday: () -> Void
    @State private var showConnection = false
    @State private var selectedFeed: FeedItem?
    @State private var crewMission: Mission?
    @State private var showNewMission = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let alerts = store.alerts(on: context.date)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("DISPATCH  /  LOG").font(.caption2.bold().monospaced())
                            .tracking(1.4).foregroundStyle(ExpeditionStyle.mint)
                        Text("消息").font(.largeTitle.bold()).foregroundStyle(ExpeditionStyle.ink)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Label("今日派遣", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.caption.bold()).foregroundStyle(ExpeditionStyle.gold)
                        Text(dispatchTitle).font(.title2.bold()).foregroundStyle(ExpeditionStyle.ink)
                        Text(dispatchDetail).font(.subheadline).lineSpacing(4).foregroundStyle(ExpeditionStyle.muted)
                        if store.current?.finishedAt != nil || store.current == nil {
                            Button { showNewMission = true } label: {
                                Label(store.current == nil ? "设定主线" : "设定下一条主线",
                                      systemImage: "flag.fill")
                                    .font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.background)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(ExpeditionStyle.mint, in: Capsule())
                                    .contentShape(Capsule())
                            }
                        }
                        // Secondary action: outline capsule, so the
                        // primary 设定主线 above stays the one filled
                        // mint button on this card.
                        Button(action: openToday) {
                            Label("返回今日", systemImage: "arrow.right")
                                .font(.subheadline.bold()).foregroundStyle(ExpeditionStyle.mint)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .overlay(Capsule().stroke(ExpeditionStyle.mint, lineWidth: 1))
                                .contentShape(Capsule())
                        }
                    }.padding(16).expeditionPanel()
                    // Restored HUD Lite feed: briefing / X / flash / CME (empty until synced)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("简报与动态").font(.title3.bold()).foregroundStyle(ExpeditionStyle.ink)
                        if store.data.feed.isEmpty {
                            Button { showConnection = true } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("暂无简报与动态")
                                        Text("同步源未接入，连接 AI 服务也不会显示简报")
                                            .font(.caption)
                                    }
                                    Spacer()
                                    Text("查看连接设置").fontWeight(.bold)
                                    Image(systemName: "chevron.right").font(.caption.bold())
                                }
                                .font(.subheadline)
                                .foregroundStyle(ExpeditionStyle.muted)
                                .padding(16)
                                .expeditionPanel()
                            }.buttonStyle(.plain)
                        } else {
                            ForEach(store.data.feed) { item in
                                Button {
                                    _ = store.update { data in
                                        if let i = data.feed.firstIndex(where: { $0.id == item.id }) {
                                            data.feed[i].unread = false
                                        }
                                    }
                                    var read = item
                                    read.unread = false
                                    selectedFeed = read
                                } label: {
                                    FeedRow(item: item)
                                        .padding(16)
                                        .expeditionPanel()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Text("待处理信号").font(.title3.bold()).foregroundStyle(ExpeditionStyle.ink)
                    if alerts.isEmpty {
                        Text("暂无待处理信号")
                            .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                            .padding(16).expeditionPanel()
                    } else {
                        ForEach(alerts) { alert in
                            Button {
                                let mission = store.data.missions.first { $0.id == alert.missionID }
                                guard store.update({
                                    $0.readIDs.insert(alert.id)
                                    $0.selectedMissionID = alert.missionID
                                }) else { return }
                                if alert.isCrewReview, let mission {
                                    // Straight to the crew list to accept,
                                    // not just back to Today.
                                    crewMission = mission
                                } else {
                                    openToday()
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "exclamationmark.bubble.fill").foregroundStyle(ExpeditionStyle.gold)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(alert.title).font(.headline).foregroundStyle(ExpeditionStyle.ink)
                                        Text(alert.detail).font(.caption).foregroundStyle(ExpeditionStyle.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(ExpeditionStyle.muted)
                                }.padding(16).expeditionPanel()
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(18)
            }
        }
        .sheet(isPresented: $showConnection) {
            NavigationStack { MuseView() }
        }
        .sheet(item: $selectedFeed) { item in
            NavigationStack { FeedDetailView(item: item) }
        }
        .sheet(item: $crewMission) { mission in
            NavigationStack { CrewList(mission: mission) }
        }
        .sheet(isPresented: $showNewMission) {
            NavigationStack { MissionEditor(draft: Mission(), isNew: true) }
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

// MARK: - Feed detail (title / source / time / body / link)
struct FeedDetailView: View {
    let item: FeedItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var link: URL? {
        guard let raw = item.link?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              url.scheme == "https" || url.scheme == "http",
              url.host != nil
        else { return nil }
        return url
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    feedSourceIcon(item.source, scheme: scheme)
                    Text(item.source.rawValue)
                        .font(.caption.bold()).foregroundStyle(ExpeditionStyle.mint)
                    Spacer()
                    if !item.time.isEmpty {
                        Text(item.time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(ExpeditionStyle.muted)
                    }
                }
                Text(item.title)
                    .font(.title3.bold()).foregroundStyle(ExpeditionStyle.ink)
                    .textSelection(.enabled)
                if let body = item.body?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !body.isEmpty {
                    Text(body)
                        .font(.body).lineSpacing(5)
                        .foregroundStyle(ExpeditionStyle.ink)
                        .textSelection(.enabled)
                } else {
                    Text("这条动态只有标题，没有正文。")
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                }
                if let link {
                    Link(destination: link) {
                        Label("打开原文链接", systemImage: "arrow.up.right.square")
                            .font(.subheadline.bold())
                            .foregroundStyle(ExpeditionStyle.mint)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    Text(link.absoluteString)
                        .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                        .textSelection(.enabled)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ExpeditionStyle.background)
        .navigationTitle("动态详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("关闭") { dismiss() } }
    }
}
