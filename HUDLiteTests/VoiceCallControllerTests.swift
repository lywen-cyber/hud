import XCTest
@testable import HUDLite

/// VoiceCallController state machine + broadcast switch.
///
/// Coverage is deliberately bounded by what the controller exposes
/// without a live call: the audio engine, the AssemblyAI sockets and
/// the mic are all private, so the in-call paths (listening,
/// thinking, speaking, the speakOnce phase restore, TTS timeouts)
/// cannot be driven from a test without a real network call and a
/// real microphone — and this file never does either. What IS covered:
/// phase labels, initial state, the broadcast switch + its
/// persistence, channel selection, stop() from idle, the speakOnce
/// no-op guard, and the start()/probe failure path, which is forced
/// through the missing-config error by deleting the Worker token
/// (restored in tearDown) with the openrouter channel (no mic).
///
/// @MainActor because VoiceCallController is MainActor-isolated.
@MainActor
final class VoiceCallControllerTests: XCTestCase {

    private var previousBroadcast = false
    private var previousChannel = VoiceChannelId.assemblyai
    private var previousToken = ""

    override func setUp() {
        super.setUp()
        previousBroadcast = VoiceBroadcastPreference.enabled
        previousChannel = VoiceChannelPreference.selected
        previousToken = ChatWorkerCredential.read()
    }

    override func tearDown() {
        VoiceBroadcastPreference.enabled = previousBroadcast
        VoiceChannelPreference.selected = previousChannel
        _ = ChatWorkerCredential.save(previousToken)
        super.tearDown()
    }

    /// No Worker token, so ChatWorkerClient.stored() throws
    /// .missingConfig before any network happens. Call right before
    /// start()/probeSessionOnly(); the token is restored in tearDown.
    /// The test then asserts the exact .missingConfig message, so if
    /// a token ever shows up mid-test (e.g. launch-time
    /// auto-provisioning racing us) the test fails loudly instead of
    /// silently letting the call hit the network.
    private func removeWorkerToken() {
        XCTAssertTrue(ChatWorkerCredential.save(""))
        XCTAssertTrue(ChatWorkerCredential.read().isEmpty)
    }

    /// Poll the controller's phase until it matches, or the deadline.
    private func waitForPhase(
        _ controller: VoiceCallController,
        timeoutSeconds: Double = 5,
        _ check: (VoiceCallController.Phase) -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if check(controller.phase) { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return check(controller.phase)
    }

    private func failedMessage(_ controller: VoiceCallController) -> String? {
        if case .failed(let message) = controller.phase { return message }
        return nil
    }

    /// Let a task cancelled by stop() drain while the token is still
    /// deleted, so its runCall fails on .missingConfig instead of
    /// (after tearDown restores the token) hitting the network.
    private func drainCancelledRunCall() async {
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }

    // MARK: - Phase labels

    func testPhaseLabels() {
        XCTAssertEqual(VoiceCallController.Phase.idle.label, "未接通")
        XCTAssertEqual(VoiceCallController.Phase.connecting.label, "正在接通…")
        XCTAssertEqual(VoiceCallController.Phase.listening.label, "在听…")
        XCTAssertEqual(VoiceCallController.Phase.thinking.label, "在想…")
        XCTAssertEqual(VoiceCallController.Phase.speaking.label, "在说…")
        XCTAssertEqual(VoiceCallController.Phase.failed("出错了").label, "出错了")
    }

    // MARK: - Initial state

    func testInitialStateIsIdleWithEmptyTranscript() {
        VoiceBroadcastPreference.enabled = false
        VoiceChannelPreference.selected = .assemblyai
        let controller = VoiceCallController()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertEqual(controller.channel, .assemblyai)
        XCTAssertFalse(controller.broadcastEnabled)
        XCTAssertTrue(controller.turns.isEmpty)
        XCTAssertEqual(controller.liveTranscript, "")
        XCTAssertEqual(controller.lastReply, "")
        XCTAssertEqual(controller.sessionReadyNote, "")
        XCTAssertNil(controller.startedAt)
    }

    // MARK: - Broadcast switch

    func testBroadcastDefaultsOffWhenPreferenceAbsent() {
        UserDefaults.standard.removeObject(forKey: VoiceBroadcastPreference.key)
        XCTAssertFalse(VoiceCallController().broadcastEnabled)
    }

    func testToggleBroadcastFlipsAndPersists() {
        VoiceBroadcastPreference.enabled = false
        let controller = VoiceCallController()
        XCTAssertFalse(controller.broadcastEnabled)

        controller.toggleBroadcast()
        XCTAssertTrue(controller.broadcastEnabled)
        XCTAssertTrue(VoiceBroadcastPreference.enabled)
        // A new controller reads the persisted choice.
        XCTAssertTrue(VoiceCallController().broadcastEnabled)

        controller.toggleBroadcast()
        XCTAssertFalse(controller.broadcastEnabled)
        XCTAssertFalse(VoiceBroadcastPreference.enabled)
        XCTAssertFalse(VoiceCallController().broadcastEnabled)
    }

    func testToggleBroadcastStartingFromOn() {
        VoiceBroadcastPreference.enabled = true
        let controller = VoiceCallController()
        XCTAssertTrue(controller.broadcastEnabled)
        controller.toggleBroadcast()
        XCTAssertFalse(controller.broadcastEnabled)
        XCTAssertFalse(VoiceBroadcastPreference.enabled)
    }

    // MARK: - Channel selection

    func testSelectChannelPersists() {
        VoiceChannelPreference.selected = .assemblyai
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        XCTAssertEqual(controller.channel, .openrouter)
        XCTAssertEqual(VoiceChannelPreference.selected, .openrouter)
        XCTAssertEqual(VoiceCallController().channel, .openrouter)
    }

    // MARK: - stop() from idle

    func testStopFromIdleIsCleanNoop() {
        let controller = VoiceCallController()
        var ended: ([ChatMessage], Int)?
        controller.onCallEnded = { turns, seconds in ended = (turns, seconds) }
        controller.stop()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.startedAt)
        XCTAssertNil(ended, "stop() with no active call must not report a call")
    }

    func testStopDoesNotReportCallWhenNotActiveEvenWithTurns() {
        // Turns can only grow during a real call; a stale transcript
        // on an idle controller must never be reported as a call.
        let controller = VoiceCallController()
        controller.turns = [ChatMessage(role: .user, content: "你好")]
        var ended: ([ChatMessage], Int)?
        controller.onCallEnded = { turns, seconds in ended = (turns, seconds) }
        controller.stop()
        XCTAssertNil(ended)
        XCTAssertEqual(controller.phase, .idle)
    }

    // MARK: - speakOnce guard

    func testSpeakOnceWithoutActiveCallDoesNothing() {
        let controller = VoiceCallController()
        controller.speakOnce("你好，在吗")
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertEqual(controller.lastReply, "")
        XCTAssertTrue(controller.turns.isEmpty)
    }

    // MARK: - start(): connecting, guard, failure, restart

    func testStartGoesConnectingThenFailsWithoutWorkerToken() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        controller.start(history: [], context: nil)

        // Synchronous contract: connecting + timer started.
        XCTAssertEqual(controller.phase, .connecting)
        XCTAssertNotNil(controller.startedAt)

        // runCall fails fast on .missingConfig (no network, no mic).
        let failed = await waitForPhase(controller) { phase in
            if case .failed = phase { return true }
            return false
        }
        XCTAssertTrue(failed, "call did not fail visibly; phase is \(controller.phase)")
        XCTAssertEqual(failedMessage(controller), ChatWorkerError.missingConfig.localizedDescription)
        XCTAssertNil(controller.startedAt, "failed call clears the timer")
    }

    func testSecondStartWhileConnectingIsNoop() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        controller.start(history: [], context: nil)
        let firstStart = controller.startedAt
        XCTAssertNotNil(firstStart)

        // Still connecting: the guard must refuse a second start.
        controller.start(history: [], context: nil)
        XCTAssertEqual(controller.phase, .connecting)
        XCTAssertEqual(controller.startedAt, firstStart)

        let failed = await waitForPhase(controller) { phase in
            if case .failed = phase { return true }
            return false
        }
        XCTAssertTrue(failed)
    }

    func testStartAgainAfterFailureIsAllowed() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        controller.start(history: [], context: nil)
        let firstFailed = await waitForPhase(controller) { phase in
            if case .failed = phase { return true }
            return false
        }
        XCTAssertTrue(firstFailed)

        controller.start(history: [], context: nil)
        XCTAssertEqual(controller.phase, .connecting)
        let failedAgain = await waitForPhase(controller) { phase in
            if case .failed = phase { return true }
            return false
        }
        XCTAssertTrue(failedAgain, "restart from failed did not fail again")
        XCTAssertEqual(failedMessage(controller), ChatWorkerError.missingConfig.localizedDescription)
    }

    func testStopFromFailedKeepsErrorVisible() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        controller.start(history: [], context: nil)
        let failed = await waitForPhase(controller) { phase in
            if case .failed = phase { return true }
            return false
        }
        XCTAssertTrue(failed)
        let message = failedMessage(controller)

        controller.stop()
        XCTAssertEqual(failedMessage(controller), message, "stop() keeps the error until next start")
        XCTAssertNil(controller.startedAt)
    }

    func testStopFromConnectingReturnsToIdle() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        controller.start(history: [], context: nil)
        XCTAssertEqual(controller.phase, .connecting)

        controller.stop()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.startedAt)

        // Drain the cancelled runCall while the token is still
        // deleted (see drainCancelledRunCall).
        await drainCancelledRunCall()
        XCTAssertEqual(controller.phase, .idle)
    }

    func testStopReportsCallEndedWhenActiveWithTurns() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        let turns = [
            ChatMessage(role: .user, content: "你好"),
            ChatMessage(role: .assistant, content: "在呢"),
        ]
        var ended: ([ChatMessage], Int)?
        controller.onCallEnded = { recorded, seconds in ended = (recorded, seconds) }

        controller.start(history: [], context: nil)
        controller.turns = turns
        controller.stop()

        XCTAssertEqual(ended?.0, turns)
        XCTAssertNotNil(ended?.1)
        XCTAssertTrue((ended?.1 ?? 0) >= 1, "call length is at least 1 second")
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.startedAt)

        await drainCancelledRunCall()
    }

    func testStopWithNoTurnsDoesNotReportCallEnded() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        var ended: ([ChatMessage], Int)?
        controller.onCallEnded = { recorded, seconds in ended = (recorded, seconds) }

        controller.start(history: [], context: nil)
        controller.stop()

        XCTAssertNil(ended, "a call with no turns reports nothing")
        XCTAssertEqual(controller.phase, .idle)

        await drainCancelledRunCall()
    }

    // MARK: - probeSessionOnly(): failure path without mic or network

    func testProbeSessionOnlyFailsWithoutWorkerToken() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.openrouter)
        await controller.probeSessionOnly()
        XCTAssertEqual(failedMessage(controller), ChatWorkerError.missingConfig.localizedDescription)
        XCTAssertEqual(controller.sessionReadyNote, "")
    }

    func testProbeSessionOnlyFailsForAssemblyAIChannelToo() async {
        removeWorkerToken()
        let controller = VoiceCallController()
        controller.selectChannel(.assemblyai)
        await controller.probeSessionOnly()
        XCTAssertEqual(failedMessage(controller), ChatWorkerError.missingConfig.localizedDescription)
    }

    // MARK: - Voice session errors

    func testVoiceSessionErrorDescriptions() {
        XCTAssertEqual(VoiceSessionError.microphoneDenied.localizedDescription,
                       "需要麦克风权限才能语音通话。请到系统设置里打开 Ou 的麦克风权限。")
        XCTAssertEqual(VoiceSessionError.failed.localizedDescription, "语音通道暂时不可用，请稍后重试。")
        XCTAssertEqual(VoiceSessionError.timeout.localizedDescription, "语音播报等太久没回应，请再试一次。")
        XCTAssertEqual(VoiceSessionError.unavailable("通道维护中").localizedDescription, "通道维护中")
        XCTAssertEqual(VoiceSessionError.insufficientCredits("余额不足").localizedDescription, "余额不足")
    }

    // MARK: - Channel metadata

    func testVoiceChannelTitles() {
        XCTAssertEqual(VoiceChannelId.assemblyai.title, "AssemblyAI")
        XCTAssertEqual(VoiceChannelId.openrouter.title, "OpenRouter Realtime")
    }
}
