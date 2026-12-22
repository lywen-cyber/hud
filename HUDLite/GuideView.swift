import SwiftUI

private struct ChapterDesign {
    let name: String
    let icon: String
    let color: Color

    static let all: [ChapterDesign] = [
        .init(name: "速通卡", icon: "bolt.fill", color: ExpeditionStyle.adaptive("88570C", "F3C878")),
        .init(name: "底层规则", icon: "globe.asia.australia.fill", color: ExpeditionStyle.adaptive("176B73", "75CFD4")),
        .init(name: "主线与红线", icon: "flag.fill", color: ExpeditionStyle.adaptive("88570C", "F3C878")),
        .init(name: "角色与背包", icon: "heart.fill", color: ExpeditionStyle.adaptive("A73B51", "F28A97")),
        .init(name: "地图与视野", icon: "map.fill", color: ExpeditionStyle.adaptive("08785F", "69E6BC")),
        .init(name: "开团五问", icon: "scope", color: ExpeditionStyle.adaptive("285EA8", "8BB5F5")),
        .init(name: "战斗判定", icon: "shield.lefthalf.filled", color: ExpeditionStyle.adaptive("923E77", "E7A2C9")),
        .init(name: "异常与循环", icon: "flame.fill", color: ExpeditionStyle.adaptive("994B18", "F4A779")),
        .init(name: "赛季结算", icon: "calendar", color: ExpeditionStyle.adaptive("6246AE", "B5A4F4")),
        .init(name: "AI 时代", icon: "sparkles", color: ExpeditionStyle.adaptive("26669B", "91C9F5")),
        .init(name: "Masa 工具箱", icon: "shippingbox.fill", color: ExpeditionStyle.adaptive("795B2B", "D4B98D"))
    ]
}

struct GuideView: View {
    private let chapters = SurvivalGuide.chapters

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ZStack(alignment: .topLeading) {
                        ExpeditionStyle.sceneTop
                        ExpeditionArt()
                        LinearGradient(colors: [ExpeditionStyle.sceneShade.opacity(0.95), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                        VStack(alignment: .leading, spacing: 7) {
                            Text("WORLD ATLAS  /  V6").font(.system(size: 10, weight: .bold, design: .monospaced))
                                .tracking(1.4).foregroundStyle(ExpeditionStyle.mint)
                            Text("生存地图").font(.system(size: 32, weight: .bold)).foregroundStyle(ExpeditionStyle.sceneInk)
                            Text("你上线是为了体验这个世界。")
                                .font(.subheadline).foregroundStyle(ExpeditionStyle.sceneMuted)
                        }.padding(20)
                    }
                    .frame(height: 175)
                    .clipShape(RoundedRectangle(cornerRadius: 24))

                    VStack(alignment: .leading, spacing: 13) {
                        HStack {
                            Label("速通卡", systemImage: "bolt.fill")
                                .font(.title3.bold()).foregroundStyle(ExpeditionStyle.gold)
                            Spacer()
                            Text("CORE RULES").font(.system(size: 9, weight: .bold, design: .monospaced))
                                .tracking(1).foregroundStyle(ExpeditionStyle.muted)
                        }
                        Text("一命模式  ·  资源有限  ·  战争迷雾")
                            .font(.headline).foregroundStyle(ExpeditionStyle.ink)
                        Text("看通关条件 → 算倒计时 → 锁定卡点 → 分工开团 → 战后复盘")
                            .font(.subheadline).lineSpacing(4).foregroundStyle(ExpeditionStyle.muted)
                        HStack(spacing: 18) {
                            NavigationLink {
                                StarterQuestView()
                            } label: {
                                Label("新手任务", systemImage: "flag.fill").font(.subheadline.bold())
                                    .foregroundStyle(ExpeditionStyle.mint)
                            }
                            Spacer()
                            NavigationLink {
                                GuideChapterView(chapter: chapters[0], design: ChapterDesign.all[0], index: 0)
                            } label: {
                                Label("阅读速通卡", systemImage: "arrow.right").font(.subheadline.bold())
                                    .foregroundStyle(ExpeditionStyle.gold)
                            }
                        }
                    }.padding(18).expeditionPanel()

                    Text("探索章节").font(.title2.bold()).foregroundStyle(ExpeditionStyle.ink)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                        ForEach(Array(chapters.indices.dropFirst()), id: \.self) { index in
                            let design = ChapterDesign.all[index]
                            NavigationLink {
                                GuideChapterView(chapter: chapters[index], design: design, index: index)
                            } label: {
                                ChapterTile(design: design, index: index)
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(18)
            }
            .background(ExpeditionStyle.background)
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct ChapterTile: View {
    let design: ChapterDesign
    let index: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [design.color.opacity(0.18), ExpeditionStyle.panel],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            Circle().stroke(design.color.opacity(0.18), lineWidth: 1)
                .frame(width: 82, height: 82)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: 16, y: -16)
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: design.icon)
                    .font(.system(size: 25, weight: .semibold)).foregroundStyle(design.color)
                Spacer(minLength: 3)
                Text(index == 1 ? "登录界面" : index == 10 ? "附录" : String(format: "CHAPTER %02d", index - 1))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1).foregroundStyle(design.color)
                Text(design.name).font(.headline).foregroundStyle(ExpeditionStyle.ink)
            }.padding(15)
        }
        .frame(height: 124)
        .clipShape(RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(design.color.opacity(0.25), lineWidth: 1))
    }
}

private struct GuideChapterView: View {
    let chapter: GuideChapter
    let design: ChapterDesign
    let index: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: design.icon).font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(design.color)
                        .frame(width: 56, height: 56)
                        .background(design.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 17))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("EARTH ONLINE  /  ATLAS").font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(design.color)
                        Text(design.name).font(.title.bold()).foregroundStyle(ExpeditionStyle.ink)
                    }
                }
                Rectangle().fill(design.color.opacity(0.5)).frame(height: 2)
                ForEach(Array(chapter.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    passage(paragraph)
                }
                if index == 0 {
                    NavigationLink {
                        StarterQuestView()
                    } label: {
                        Label("开始新手任务", systemImage: "arrow.right")
                            .font(.headline).foregroundStyle(ExpeditionStyle.background)
                            .padding(15).frame(maxWidth: .infinity)
                            .background(ExpeditionStyle.mint, in: RoundedRectangle(cornerRadius: 15))
                    }
                }
            }.padding(20)
        }
        .background(ExpeditionStyle.background)
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func passage(_ paragraph: String) -> some View {
        if paragraph.hasPrefix("【"), let end = paragraph.firstIndex(of: "】") {
            let heading = String(paragraph[paragraph.index(after: paragraph.startIndex)..<end])
            let body = String(paragraph[paragraph.index(after: end)...])
                .trimmingCharacters(in: CharacterSet(charactersIn: "：: "))
            VStack(alignment: .leading, spacing: 8) {
                Text(heading).font(.title3.bold()).foregroundStyle(design.color)
                if !body.isEmpty { prose(body) }
            }.padding(.top, 5)
        } else if paragraph.count < 28 {
            Text(paragraph).font(.headline).foregroundStyle(design.color)
        } else {
            prose(paragraph)
        }
    }

    private func prose(_ text: String) -> some View {
        Text(text).font(.body).lineSpacing(6)
            .foregroundStyle(ExpeditionStyle.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

struct StarterQuestView: View {
    @EnvironmentObject private var store: HUDStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("starter.answers") private var saved = ""
    @AppStorage("starter.complete") private var complete = false
    @State private var answers = Array(repeating: "", count: 8)
    @State private var details = false
    @State private var loaded = false

    var body: some View {
        Form {
            Section("从一句话开始") {
                Text("你最想实现什么？写下来就可以开始，其他规划都可以以后补。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("我的目标", text: $answers[0], axis: .vertical)
                TextField("今天能做的一步（选填）", text: $answers[6], axis: .vertical)
            }
            Section {
                DisclosureGroup("更多规划（选填）", isExpanded: $details) {
                    TextField("今年", text: $answers[1], axis: .vertical)
                    TextField("本月", text: $answers[2], axis: .vertical)
                    TextField("本周", text: $answers[3], axis: .vertical)
                    TextField("截止日与时间余量", text: $answers[4], axis: .vertical)
                    TextField("不碰的红线", text: $answers[5], axis: .vertical)
                    TextField("试探上限与停手条件", text: $answers[7], axis: .vertical)
                }
            }
            Section {
                Button(store.current == nil ? "保存并设为主线" : "保存规划") {
                    if store.current == nil {
                        let title = answers[3].isEmpty ? answers[0] : answers[3]
                        let mission = Mission(title: title, next: answers[6],
                                              acceptance: "", assumption: "")
                        guard store.save(mission) else { return }
                    }
                    complete = true
                    dismiss()
                }.disabled(answers[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .navigationTitle("新手任务")
        .toolbar { Button("关闭") { dismiss() } }
        .onAppear {
            guard !loaded else { return }
            if let data = saved.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String].self, from: data), decoded.count == 8 {
                answers = decoded
            }
            loaded = true
        }
        .onChange(of: answers) { _, value in
            guard loaded, let data = try? JSONEncoder().encode(value) else { return }
            saved = String(decoding: data, as: UTF8.self)
        }
    }
}
