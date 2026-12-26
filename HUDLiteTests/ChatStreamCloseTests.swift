import XCTest
@testable import HUDLite

/// Proof for the build-33 second-send freeze (2026-12-26 20:11):
/// the App's `chatStream` loop keeps reading `bytes.lines` after the
/// `done` event until the SERVER closes the stream. When the close is
/// slow (proxy / mobile network), `isSending` stays true, the next
/// `send()` is silently dropped by its `!isSending` guard, and the app
/// looks frozen. Run against the mock SSE server on the mini
/// (mock_sse_server.py, port 18081): it sends delta + done at once,
/// then holds the connection open for MOCK_CLOSE_DELAY seconds.
/// The test fails while the loop waits for close (~20s) and passes
/// once `chatStream` returns on `done` (~0s).
final class ChatStreamCloseTests: XCTestCase {
    func testChatStreamReturnsOnDoneWithoutWaitingForClose() async throws {
        let client = try ChatWorkerClient(address: "http://localhost:18081", token: "test-token")
        let start = Date()
        let reply = try await client.chatStream(
            messages: [ChatTurn(role: .user, content: "hi")],
            context: nil, webSearch: false
        ) { _ in }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(reply.reply, "在。")
        XCTAssertLessThan(elapsed, 5,
                          "chatStream waited for the server to close the stream instead of returning on done (took \(elapsed)s)")
    }
}
