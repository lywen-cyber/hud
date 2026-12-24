import SwiftUI

/// Renders a chat string as Markdown with SwiftUI's built-in inline
/// parsing (bold, italic, code, links) — no new dependency.
///
/// Note: a plain `Text(AttributedString)` only honors *inline* markdown.
/// Block structure (headings, lists, fenced code, quotes, paragraph
/// breaks) comes out flat — verified on-simulator 2026-12-24 — so this
/// view splits the message into blocks first and lays each one out
/// explicitly. Unparseable text falls back to plain text, so a stray
/// "*" never breaks the bubble.
struct MarkdownText: View {
    let text: String
    var font: Font = .body

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(Self.parseBlocks(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    // MARK: - Blocks

    enum Block: Equatable {
        case paragraph(String)
        case heading(level: Int, text: String)
        case list(items: [ListItem])
        case code(String)
        case quote(String)
    }

    struct ListItem: Equatable {
        let marker: String
        let text: String
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(Self.attributedString(from: text)).font(font)
        case .heading(let level, let text):
            Text(Self.attributedString(from: text))
                .font(headingFont(level))
                .bold()
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text(item.marker).font(font)
                        Text(Self.attributedString(from: item.text)).font(font)
                    }
                }
            }
        case .code(let code):
            Text(code)
                .font(.system(.footnote, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                Capsule()
                    .fill(Color.gray.opacity(0.4))
                    .frame(width: 3)
                Text(Self.attributedString(from: text)).font(font)
            }
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3
        case 2: return .headline
        default: return .subheadline
        }
    }

    /// Parsed AttributedString, or the plain string when parsing fails.
    static func attributedString(from text: String) -> AttributedString {
        if let parsed = try? AttributedString(markdown: text) {
            return parsed
        }
        return AttributedString(text)
    }

    // MARK: - Line-based block parsing

    static func parseBlocks(_ text: String) -> [Block] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraph: [String] = []
        var listItems: [ListItem] = []
        var quoteLines: [String] = []
        var codeLines: [String]? = nil

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }
        func flushList() {
            guard !listItems.isEmpty else { return }
            blocks.append(.list(items: listItems))
            listItems = []
        }
        func flushQuote() {
            guard !quoteLines.isEmpty else { return }
            blocks.append(.quote(quoteLines.joined(separator: "\n")))
            quoteLines = []
        }

        for line in lines {
            if codeLines != nil {
                if line.trimmingCharacters(in: .whitespaces) == "```" {
                    blocks.append(.code(codeLines!.joined(separator: "\n")))
                    codeLines = nil
                } else {
                    codeLines!.append(line)
                }
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushParagraph(); flushList(); flushQuote()
                codeLines = []
                continue
            }
            if trimmed.isEmpty {
                flushParagraph(); flushList(); flushQuote()
                continue
            }
            if let heading = parseHeading(line) {
                flushParagraph(); flushList(); flushQuote()
                blocks.append(.heading(level: heading.level, text: heading.text))
                continue
            }
            if let item = parseUnorderedItem(line) {
                flushParagraph(); flushQuote()
                listItems.append(item)
                continue
            }
            if let item = parseOrderedItem(line) {
                flushParagraph(); flushQuote()
                listItems.append(item)
                continue
            }
            if line.hasPrefix("> ") {
                flushParagraph(); flushList()
                quoteLines.append(String(line.dropFirst(2)))
                continue
            }
            flushList(); flushQuote()
            paragraph.append(line)
        }
        flushParagraph(); flushList(); flushQuote()
        if let code = codeLines {
            blocks.append(.code(code.joined(separator: "\n")))
        }
        if blocks.isEmpty {
            blocks = [.paragraph(text)]
        }
        return blocks
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for char in line {
            guard char == "#" else { break }
            level += 1
        }
        guard level >= 1, level <= 6,
              line.dropFirst(level).hasPrefix(" ") else { return nil }
        let text = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (level, text)
    }

    private static func parseUnorderedItem(_ line: String) -> ListItem? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, "-*+".contains(first),
              trimmed.dropFirst().hasPrefix(" ") else { return nil }
        let text = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return ListItem(marker: "•", text: text)
    }

    private static func parseOrderedItem(_ line: String) -> ListItem? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var digits = ""
        for char in trimmed {
            guard char.isNumber else { break }
            digits.append(char)
        }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        let text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return ListItem(marker: "\(digits).", text: text)
    }
}
