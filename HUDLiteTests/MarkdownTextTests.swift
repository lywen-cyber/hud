import XCTest
@testable import HUDLite

/// Chat bubbles render Markdown through MarkdownText (AttributedString
/// markdown parsing). These tests pin the parsing: markers must be
/// consumed, not shown raw, and unparseable text must fall back to plain.
final class MarkdownTextTests: XCTestCase {
    func testBoldConsumesMarkers() {
        let parsed = MarkdownText.attributedString(from: "这是 **QQ** 重点")
        XCTAssertEqual(String(parsed.characters), "这是 QQ 重点")
        XCTAssertTrue(parsed.runs.contains { run in
            run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        }, "Bold run is missing stronglyEmphasized")
    }

    func testItalicConsumesMarkers() {
        let parsed = MarkdownText.attributedString(from: "这是 *斜体* 文字")
        XCTAssertEqual(String(parsed.characters), "这是 斜体 文字")
        XCTAssertTrue(parsed.runs.contains { run in
            run.inlinePresentationIntent?.contains(.emphasized) == true
        }, "Italic run is missing emphasized")
    }

    func testHeadingConsumesMarker() {
        let parsed = MarkdownText.attributedString(from: "# 今日重点")
        XCTAssertEqual(String(parsed.characters), "今日重点")
        XCTAssertTrue(parsed.runs.contains { run in
            run.presentationIntent?.components.contains { component in
                if case .header = component.kind { return true }
                return false
            } == true
        }, "Heading run is missing a header presentation intent")
    }

    func testListConsumesMarkers() {
        let parsed = MarkdownText.attributedString(from: "- 苹果\n- 香蕉")
        XCTAssertEqual(String(parsed.characters), "苹果香蕉")
        XCTAssertTrue(parsed.runs.contains { run in
            run.presentationIntent?.components.contains { component in
                if case .listItem = component.kind { return true }
                return false
            } == true
        }, "List runs are missing a listItem presentation intent")
    }

    func testCodeConsumesMarkers() {
        let parsed = MarkdownText.attributedString(from: "运行 `print(1)` 看看")
        XCTAssertEqual(String(parsed.characters), "运行 print(1) 看看")
        XCTAssertTrue(parsed.runs.contains { run in
            run.inlinePresentationIntent?.contains(.code) == true
        }, "Code run is missing code intent")
    }

    func testParseBlocksSplitsHeadingParagraphAndList() {
        let blocks = MarkdownText.parseBlocks("# 今日重点\n\n这是 **QQ** 总结。\n\n- 苹果\n- 香蕉\n\n运行 `print(1)` 看看。")
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "今日重点"),
            .paragraph("这是 **QQ** 总结。"),
            .list(items: [.init(marker: "•", text: "苹果"), .init(marker: "•", text: "香蕉")]),
            .paragraph("运行 `print(1)` 看看。"),
        ])
    }

    func testParseBlocksOrderedListAndCodeFence() {
        let blocks = MarkdownText.parseBlocks("步骤：\n1. 打开 App\n2. 点对话\n\n```\nprint(1)\n```")
        XCTAssertEqual(blocks, [
            .paragraph("步骤："),
            .list(items: [.init(marker: "1.", text: "打开 App"), .init(marker: "2.", text: "点对话")]),
            .code("print(1)"),
        ])
    }

    func testParseBlocksQuoteAndPlainHashTag() {
        let blocks = MarkdownText.parseBlocks("> 引用一句\n\n#tag 不是标题")
        XCTAssertEqual(blocks, [
            .quote("引用一句"),
            .paragraph("#tag 不是标题"),
        ])
    }

    func testParseBlocksSingleLineIsOneParagraph() {
        XCTAssertEqual(MarkdownText.parseBlocks("你好，今天怎么样"), [.paragraph("你好，今天怎么样")])
    }

    func testPlainTextPassesThrough() {
        XCTAssertEqual(String(MarkdownText.attributedString(from: "你好，今天怎么样").characters),
                       "你好，今天怎么样")
    }

    func testUnparseableMarkdownFallsBackToPlainText() {
        // Unterminated link: parsing throws, so the raw text must survive.
        let raw = "[点这里]("
        XCTAssertEqual(String(MarkdownText.attributedString(from: raw).characters), raw)
    }
}
