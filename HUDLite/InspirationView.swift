import SwiftUI

struct InspirationView: View {
    @Environment(\.colorScheme) private var scheme
    @State private var notes = SampleInspiration.notes

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                influenceCard
                notesList
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }

    // MARK: - Influence card (light purple pastel)
    private var influenceCard: some View {
        HUDCard(.influence, scheme: scheme) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("影响力")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.2)
                    Spacer()
                    Text("社交媒体 · 向外扩")
                        .font(.system(size: 11.5))
                        .foregroundColor(HUDTheme.influenceText.opacity(HUDTheme.cardSubtitleOpacity))
                }
                .foregroundColor(HUDTheme.influenceText)

                // X row
                HStack(spacing: 10) {
                    Text("𝕏")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.85))
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SampleInspiration.xHandle)
                            .font(.system(size: 13, weight: .semibold))
                        Text(SampleInspiration.xName)
                            .font(.system(size: 11.5))
                            .foregroundColor(HUDTheme.influenceText.opacity(HUDTheme.cardSubtitleOpacity))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(SampleInspiration.xFollowers)
                            .font(.system(size: 16, weight: .heavy, design: .monospaced))
                        Text("粉丝")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.influenceText.opacity(HUDTheme.cardSubtitleOpacity))
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(SampleInspiration.xFollowing)
                            .font(.system(size: 16, weight: .heavy, design: .monospaced))
                        Text("正在关注")
                            .font(.system(size: 10))
                            .foregroundColor(HUDTheme.influenceText.opacity(HUDTheme.cardSubtitleOpacity))
                    }
                }
                .foregroundColor(HUDTheme.influenceText)

                // 示例平台 row
                HStack {
                    Text("示例平台")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("\(SampleInspiration.exampleFollowers) 粉丝")
                        .font(.system(size: 12))
                        .foregroundColor(HUDTheme.influenceText.opacity(HUDTheme.cardSubtitleOpacity))
                    Text("+ 更新")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.85))
                        .clipShape(Capsule())
                }
                .foregroundColor(HUDTheme.influenceText)

                Text("\(SampleInspiration.totalFollowers) / 总粉丝")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HUDTheme.influenceText.opacity(HUDTheme.cardSubtitleOpacity))
            }
        }
    }

    // MARK: - Inspiration notes (14px cards, faint checkbox)
    private var notesList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("灵感记录")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(HUDTheme.textColor(scheme))
            ForEach($notes) { $note in
                HStack(alignment: .top, spacing: 10) {
                    Text(note.text)
                        .font(.system(size: 13.5))
                        .lineSpacing(2)
                        .foregroundColor(HUDTheme.textColor(scheme))
                        .opacity(note.done ? 0.55 : 1)
                    Spacer()
                    Button {
                        note.done.toggle()
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(note.done ? HUDTheme.checkDoneBorder(scheme) : HUDTheme.checkBorder(scheme), lineWidth: 1.5)
                                .frame(width: 20, height: 20)
                            if note.done {
                                Circle()
                                    .fill(HUDTheme.checkDoneBg(scheme))
                                    .frame(width: 20, height: 20)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                    }
                }
                .padding(14)
                .background(scheme == .dark ? HUDTheme.darkCard : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .shadow(color: Color.black.opacity(0.05), radius: 6, x: 0, y: 3)
            }
        }
    }
}
