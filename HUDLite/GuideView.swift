import SwiftUI

struct GuideView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("生存指南").font(.largeTitle.bold())
                    Text("Be cool, Be proud").font(.subheadline.weight(.semibold))
                    Text("别忘了，你上线是为了体验这个世界，攻略只是帮助你玩得更好。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(Array(SurvivalGuide.chapters.enumerated()), id: \.element.id) { index, chapter in
                        NavigationLink {
                            GuideChapterView(chapter: chapter)
                        } label: {
                            HUDCard(index == 0 ? .mission : .cognition, scheme: scheme) {
                                HStack {
                                    Image(systemName: index == 0 ? "bolt.fill" : "book.closed")
                                    Text(chapter.title).font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption)
                                }
                                .foregroundStyle(index == 0 ? HUDTheme.missionText : HUDTheme.cognitionText)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { _ in EmptyView() }
        }
    }
}

private struct GuideChapterView: View {
    let chapter: GuideChapter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(chapter.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(paragraph.count < 24 ? .headline : .body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Divider()
                }
            }.padding(18)
        }
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
