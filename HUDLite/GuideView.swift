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
        .init(name: "工具箱", icon: "shippingbox.fill", color: ExpeditionStyle.adaptive("795B2B", "D4B98D"))
    ]
}

struct GuideView: View {
    @AppStorage("starter.complete") private var starterComplete = false
    private let chapters = SurvivalGuide.chapters
    @AppStorage("guide.readChapters") private var readRaw = ""
    @AppStorage("guide.lastChapter") private var lastChapter = -1
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var readSet: Set<Int> {
        Set(readRaw.split(separator: ",").compactMap { Int($0) })
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Chapter indices matching the search text in title, display name,
    /// or body. Empty query means "not searching".
    private var searchResults: [Int] {
        guard !trimmedQuery.isEmpty else { return [] }
        return chapters.indices.filter { index in
            let chapter = chapters[index]
            return chapter.title.localizedCaseInsensitiveContains(trimmedQuery)
                || ChapterDesign.all[index].name.localizedCaseInsensitiveContains(trimmedQuery)
                || chapter.paragraphs.contains {
                    $0.localizedCaseInsensitiveContains(trimmedQuery)
                }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ZStack(alignment: .topLeading) {
                        ExpeditionStyle.sceneTop
                        ExpeditionArt()
                        // Stronger, longer shade on the text side so
                        // title/subtitle never run over the art's
                        // ridge lines, even at accessibility sizes.
                        LinearGradient(stops: [
                            .init(color: ExpeditionStyle.sceneShade.opacity(0.97), location: 0),
                            .init(color: ExpeditionStyle.sceneShade.opacity(0.85), location: 0.55),
                            .init(color: .clear, location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                        VStack(alignment: .leading, spacing: 7) {
                            Text("WORLD ATLAS  /  V6").font(.caption2.bold().monospaced())
                                .tracking(1.4).foregroundStyle(ExpeditionStyle.mint)
                            Text("生存地图").font(.largeTitle.bold()).foregroundStyle(ExpeditionStyle.sceneInk)
                            Text("你上线是为了体验这个世界。")
                                .font(.subheadline).foregroundStyle(ExpeditionStyle.sceneMuted)
                        }.padding(16)
                            .frame(maxWidth: 320, alignment: .leading)
                    }
                    .frame(minHeight: 175)
                    .clipShape(RoundedRectangle(cornerRadius: 20))

                    searchField

                    if trimmedQuery.isEmpty {
                        quickCard
                        if chapters.indices.contains(lastChapter) {
                            resumeCard
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text("探索章节").font(.title2.bold()).foregroundStyle(ExpeditionStyle.ink)
                            Spacer()
                            Text("已读 \(readSet.intersection(chapters.indices).count)/\(chapters.count)")
                                .font(.footnote).foregroundStyle(ExpeditionStyle.muted)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                            ForEach(Array(chapters.indices.dropFirst()), id: \.self) { index in
                                let design = ChapterDesign.all[index]
                                NavigationLink {
                                    GuideChapterView(chapter: chapters[index], design: design, index: index)
                                } label: {
                                    ChapterTile(design: design, index: index,
                                                isRead: readSet.contains(index))
                                }.buttonStyle(.plain)
                            }
                        }
                    } else {
                        Text("搜索结果").font(.title2.bold()).foregroundStyle(ExpeditionStyle.ink)
                        if searchResults.isEmpty {
                            Text("没有找到含「\(trimmedQuery)」的章节。")
                                .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                        } else {
                            ForEach(searchResults, id: \.self) { index in
                                NavigationLink {
                                    GuideChapterView(chapter: chapters[index],
                                                     design: ChapterDesign.all[index], index: index)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: ChapterDesign.all[index].icon)
                                            .font(.title3.weight(.semibold))
                                            .foregroundStyle(ChapterDesign.all[index].color)
                                            .frame(width: 44, height: 44)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(ChapterDesign.all[index].name)
                                                .font(.headline).foregroundStyle(ExpeditionStyle.ink)
                                            Text(chapters[index].title)
                                                .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                                                .lineLimit(2)
                                        }
                                        Spacer()
                                        if readSet.contains(index) {
                                            Label("已读", systemImage: "checkmark.circle.fill")
                                                .font(.caption.bold())
                                                .foregroundStyle(ExpeditionStyle.mint)
                                        }
                                        Image(systemName: "chevron.right").font(.caption)
                                            .foregroundStyle(ExpeditionStyle.muted)
                                    }
                                    .padding(16).expeditionPanel()
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(ExpeditionStyle.background)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(ExpeditionStyle.muted)
            TextField("搜索章节标题或正文", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel("搜索指南章节")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(ExpeditionStyle.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .expeditionPanel()
        .contentShape(Rectangle())
        .onTapGesture { searchFocused = true }
    }

    private var quickCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("速通卡", systemImage: "bolt.fill")
                    .font(.title3.bold()).foregroundStyle(ExpeditionStyle.gold)
                Spacer()
                if readSet.contains(0) {
                    Label("已读", systemImage: "checkmark.circle.fill")
                        .font(.caption.bold()).foregroundStyle(ExpeditionStyle.mint)
                }
                Text("CORE RULES").font(.caption2.bold().monospaced())
                    .tracking(1).foregroundStyle(ExpeditionStyle.muted)
            }
            Text("一命模式  ·  资源有限  ·  战争迷雾")
                .font(.headline).foregroundStyle(ExpeditionStyle.ink)
            Text("看通关条件 → 算倒计时 → 锁定卡点 → 分工开团 → 战后复盘")
                .font(.subheadline).lineSpacing(4).foregroundStyle(ExpeditionStyle.muted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    starterLink
                    Spacer()
                    quickReadLink
                }
                VStack(alignment: .leading, spacing: 4) {
                    starterLink
                    quickReadLink
                }
            }
        }.padding(16).expeditionPanel()
    }

    private var starterLink: some View {
        NavigationLink {
            StarterQuestView()
        } label: {
            Label(starterComplete ? "新手任务 · 已完成" : "新手任务",
                  systemImage: starterComplete ? "checkmark.circle.fill" : "flag.fill")
                .font(.subheadline.bold())
                .foregroundStyle(ExpeditionStyle.mint)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private var quickReadLink: some View {
        NavigationLink {
            GuideChapterView(chapter: chapters[0], design: ChapterDesign.all[0], index: 0)
        } label: {
            Label("阅读速通卡", systemImage: "arrow.right").font(.subheadline.bold())
                .foregroundStyle(ExpeditionStyle.gold)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private var resumeCard: some View {
        NavigationLink {
            GuideChapterView(chapter: chapters[lastChapter],
                             design: ChapterDesign.all[lastChapter], index: lastChapter)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "book.fill").foregroundStyle(ExpeditionStyle.mint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("继续阅读").font(.headline).foregroundStyle(ExpeditionStyle.ink)
                    Text(ChapterDesign.all[lastChapter].name)
                        .font(.caption).foregroundStyle(ExpeditionStyle.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
                    .foregroundStyle(ExpeditionStyle.muted)
            }
            .padding(16).expeditionPanel()
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct ChapterTile: View {
    let design: ChapterDesign
    let index: Int
    var isRead = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [design.color.opacity(0.18), ExpeditionStyle.panel],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            Circle().stroke(design.color.opacity(0.18), lineWidth: 1)
                .frame(width: 82, height: 82)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: 16, y: -16)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Image(systemName: design.icon)
                        .font(.title2.weight(.semibold)).foregroundStyle(design.color)
                    Spacer()
                    if isRead {
                        Label("已读", systemImage: "checkmark.circle.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(ExpeditionStyle.mint)
                    }
                }
                Spacer(minLength: 3)
                Text(index == 1 ? "登录界面" : index == 10 ? "附录" : String(format: "CHAPTER %02d", index - 1))
                    .font(.caption2.bold().monospaced())
                    .tracking(1).foregroundStyle(design.color)
                Text(design.name).font(.headline).foregroundStyle(ExpeditionStyle.ink)
            }.padding(16)
        }
        .frame(minHeight: 124)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(design.color.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(design.name)，\(isRead ? "已读" : "未读")")
    }
}

private struct GuideChapterView: View {
    @AppStorage("starter.complete") private var starterComplete = false
    let chapter: GuideChapter
    let design: ChapterDesign
    let index: Int
    @AppStorage("guide.readChapters") private var readRaw = ""
    @AppStorage("guide.lastChapter") private var lastChapter = -1

    private var chapters: [GuideChapter] { SurvivalGuide.chapters }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: design.icon).font(.title.weight(.semibold))
                        .foregroundStyle(design.color)
                        .frame(width: 56, height: 56)
                        .background(design.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 17))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("EARTH ONLINE  /  ATLAS").font(.caption2.bold().monospaced())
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
                        Label(starterComplete ? "查看新手规划" : "开始新手任务", systemImage: "arrow.right")
                            .font(.headline).foregroundStyle(ExpeditionStyle.background)
                            .padding(16).frame(maxWidth: .infinity, minHeight: 44)
                            .background(ExpeditionStyle.mint, in: RoundedRectangle(cornerRadius: 15))
                    }
                }
                if index + 1 < chapters.count {
                    NavigationLink {
                        GuideChapterView(chapter: chapters[index + 1],
                                         design: ChapterDesign.all[index + 1], index: index + 1)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("下一章").font(.caption.bold())
                                    .foregroundStyle(ExpeditionStyle.muted)
                                Text(ChapterDesign.all[index + 1].name)
                                    .font(.headline).foregroundStyle(ExpeditionStyle.ink)
                            }
                            Spacer()
                            Image(systemName: "arrow.right").font(.headline)
                                .foregroundStyle(ExpeditionStyle.mint)
                        }
                        .padding(16).expeditionPanel()
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    Text("已是最后一章。回到指南页可以搜索或重读任意章节。")
                        .font(.subheadline).foregroundStyle(ExpeditionStyle.muted)
                }
            }.padding(20)
        }
        .background(ExpeditionStyle.background)
        .navigationTitle(design.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Opening a chapter counts it as read and makes it the
            // resume point on the guide home.
            lastChapter = index
            var set = Set(readRaw.split(separator: ",").compactMap { Int($0) })
            if set.insert(index).inserted {
                readRaw = set.sorted().map(String.init).joined(separator: ",")
            }
        }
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
    @AppStorage("starter.text") private var savedText = ""
    @AppStorage("starter.answers") private var legacyAnswers = ""
    @AppStorage("starter.complete") private var complete = false
    @State private var text = ""
    @State private var loaded = false

    private static let labels = ["我的目标", "目标", "今年", "本月", "本周",
                                 "截止日与时间余量", "不碰的红线",
                                 "今天能做的一步", "试探上限与停手条件"]

    var body: some View {
        Form {
            Section("一次写完") {
                Text("注意项：我的目标、今年 / 本月 / 本周、截止日与时间余量、不碰的红线、今天能做的一步、试探上限与停手条件。想到多少写多少，分行或一段都可以，第一行会作为主线标题。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .frame(minHeight: 180)
                    .accessibilityLabel("新手任务，一次写完")
                    .accessibilityHint("注意写清目标、本周、红线和今天能做的一步")
            }
            Section {
                Button(store.current == nil ? "保存并设为主线" : "保存规划") {
                    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if store.current == nil {
                        let fields = LabeledText.parse(body, labels: Self.labels)
                        // Goal first: the weekly step is not the mission title.
                        let title = LabeledText.firstLine(
                            fields["我的目标"] ?? fields["目标"] ?? fields["本周"]
                                ?? LabeledText.firstLine(body, labels: Self.labels))
                        let mission = Mission(title: title,
                                              next: fields["今天能做的一步"] ?? "",
                                              acceptance: "", assumption: "")
                        // Starter quest creates the first main line: select it.
                        guard store.save(mission, select: true) else { return }
                    }
                    complete = true
                    dismiss()
                }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .expeditionForm()
        .navigationTitle("新手任务")
        .toolbar { Button("完成") { dismiss() } }
        .onAppear {
            guard !loaded else { return }
            if !savedText.isEmpty {
                text = savedText
                legacyAnswers = ""
            } else if let data = legacyAnswers.data(using: .utf8),
                      let decoded = try? JSONDecoder().decode([String].self, from: data),
                      decoded.count == 8 {
                // Migrate the old eight-field answers into one text.
                let names = ["我的目标", "今年", "本月", "本周", "截止日与时间余量",
                             "不碰的红线", "今天能做的一步", "试探上限与停手条件"]
                text = LabeledText.compose(Array(zip(names, decoded)))
                // Migrated: clear the old format so clearing the text
                // later does not resurrect the old answers.
                legacyAnswers = ""
                savedText = text
            }
            loaded = true
        }
        .onChange(of: text) { _, value in
            if loaded { savedText = value }
        }
    }
}
