import XCTest
@testable import HUDLite

/// Unit tests for the SSE chat stream (App side of POST /v1/chat with
/// `Accept: text/event-stream`). The Worker sends one JSON object per
/// `data:` line — `{"delta": "..."}` fragments while the model writes,
/// then `{"done": true, "reply": "...", "actions": [...]}` — and the
/// parser is the piece that turns those lines into events. Network
/// delivery itself is covered by the live UI test (ChatStreamTests in
/// HUDLiteUITests, gated on the /tmp/chat-live-stream-test marker).
final class ChatStreamTests: XCTestCase {

    // MARK: - Deltas

    func testDeltaLineDecodes() {
        var parser = ChatSSEParser()
        let event = parser.feed(#"data: {"delta": "先做最小的一步。"}"#)
        guard case .delta(let text) = event else {
            return XCTFail("Expected a delta event, got \(String(describing: event))")
        }
        XCTAssertEqual(text, "先做最小的一步。")
    }

    func testDeltaLineToleratesSpaceAfterColon() {
        var parser = ChatSSEParser()
        let event = parser.feed(#"data:{"delta":"紧凑"}"#)
        guard case .delta(let text) = event else {
            return XCTFail("Expected a delta event, got \(String(describing: event))")
        }
        XCTAssertEqual(text, "紧凑")
    }

    func testSequentialDeltasEachReturnAnEvent() {
        var parser = ChatSSEParser()
        let first = parser.feed(#"data: {"delta": "先做"}"#)
        let second = parser.feed(#"data: {"delta": "最小的一步。"}"#)
        guard case .delta(let a) = first, case .delta(let b) = second else {
            return XCTFail("Expected two delta events")
        }
        XCTAssertEqual(a + b, "先做最小的一步。")
    }

    func testDeltaWithEscapesDecodes() {
        var parser = ChatSSEParser()
        let event = parser.feed(#"data: {"delta": "第一行\n第二行"}"#)
        guard case .delta(let text) = event else {
            return XCTFail("Expected a delta event, got \(String(describing: event))")
        }
        XCTAssertEqual(text, "第一行\n第二行")
    }

    // MARK: - Done

    func testDoneEventCarriesReplyAndActions() {
        var parser = ChatSSEParser()
        let line = #"data: {"done": true, "reply": "先做最小的一步。", "actions": [{"type": "create_mission", "title": "完成原型", "next": "列出接口", "acceptance": null, "obstacle": null, "text": null, "owner": null, "health": null, "energy": null, "focus": null, "training": null}]}"#
        let event = parser.feed(line)
        guard case .done(let reply, let actions) = event else {
            return XCTFail("Expected a done event, got \(String(describing: event))")
        }
        XCTAssertEqual(reply, "先做最小的一步。")
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].type, "create_mission")
        XCTAssertEqual(actions[0].title, "完成原型")
        XCTAssertEqual(actions[0].next, "列出接口")
    }

    func testDoneWithoutActionsDefaultsToEmpty() {
        var parser = ChatSSEParser()
        let event = parser.feed(#"data: {"done": true, "reply": "在。"}"#)
        guard case .done(let reply, let actions) = event else {
            return XCTFail("Expected a done event, got \(String(describing: event))")
        }
        XCTAssertEqual(reply, "在。")
        XCTAssertTrue(actions.isEmpty)
    }

    // MARK: - Errors and noise

    func testErrorEventDecodes() {
        var parser = ChatSSEParser()
        let event = parser.feed(#"data: {"error": "provider_network"}"#)
        guard case .error(let code) = event else {
            return XCTFail("Expected an error event, got \(String(describing: event))")
        }
        XCTAssertEqual(code, "provider_network")
    }

    func testBlankAndNonDataLinesAreIgnored() {
        var parser = ChatSSEParser()
        XCTAssertNil(parser.feed(""))
        XCTAssertNil(parser.feed(": ping"))
        XCTAssertNil(parser.feed("event: message"))
        XCTAssertNil(parser.feed("not a data line"))
    }

    func testDoneMarkerLineIsIgnored() {
        var parser = ChatSSEParser()
        XCTAssertNil(parser.feed("data: [DONE]"))
    }

    func testMalformedDataLineIsSkippedNotFatal() {
        var parser = ChatSSEParser()
        XCTAssertNil(parser.feed(#"data: {"delta": unclosed"#))
        XCTAssertNil(parser.feed("data: "))
        // The stream survives a broken line: the next good one still parses.
        let event = parser.feed(#"data: {"delta": "还能继续"}"#)
        guard case .delta(let text) = event else {
            return XCTFail("Expected a delta event after malformed lines")
        }
        XCTAssertEqual(text, "还能继续")
    }

    func testUnknownFieldsDoNotBreakDecoding() {
        var parser = ChatSSEParser()
        let event = parser.feed(#"data: {"delta": "好", "id": "evt_1", "created": 123}"#)
        guard case .delta(let text) = event else {
            return XCTFail("Expected a delta event, got \(String(describing: event))")
        }
        XCTAssertEqual(text, "好")
    }
}
