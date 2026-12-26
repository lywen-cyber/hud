import AVFoundation
import Foundation
import SwiftUI

@MainActor
final class VoiceCallController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case listening
        case thinking
        case speaking
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "未接通"
            case .connecting: return "正在接通…"
            case .listening: return "在听…"
            case .thinking: return "在想…"
            case .speaking: return "在说…"
            case .failed(let message): return message
            }
        }
    }

    @Published var phase: Phase = .idle
    @Published var channel: VoiceChannelId = VoiceChannelPreference.selected
    @Published var liveTranscript = ""
    @Published var lastReply = ""
    @Published var sessionReadyNote = ""
    /// This call's turns only, in order, for the inline transcript.
    @Published var turns: [ChatMessage] = []
    @Published var startedAt: Date?
    /// Spoken replies in this call. Default off (see
    /// VoiceBroadcastPreference): replies show as text in the
    /// transcript; the user taps the speaker to hear them.
    @Published var broadcastEnabled = VoiceBroadcastPreference.enabled

    /// Flip spoken replies for this call (and remember the choice).
    func toggleBroadcast() {
        broadcastEnabled.toggle()
        VoiceBroadcastPreference.enabled = broadcastEnabled
    }

    /// Speak one reply on demand (tap an AI turn in the transcript).
    /// Fire-and-forget: it never blocks the turn loop or the mic, and
    /// a failure here must not kill the call.
    func speakOnce(_ text: String) {
        guard callActive, ttsTask != nil else { return }
        Task { [weak self] in
            guard let self else { return }
            let wasListening = self.phase == .listening
            if wasListening { self.phase = .speaking }
            do { try await self.speak(text) } catch { }
            if self.callActive, wasListening, self.phase == .speaking { self.phase = .listening }
        }
    }
    /// Fired once when a call with turns ends: transcript + seconds.
    var onCallEnded: (([ChatMessage], Int) -> Void)?

    private var sttTask: URLSessionWebSocketTask?
    private var ttsTask: URLSessionWebSocketTask?
    private var sttSession: URLSession?
    private var ttsSession: URLSession?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var playerEngine: AVAudioEngine?
    private var callActive = false
    private var history: [ChatMessage] = []
    private var context: AssistantContext?
    private var processingTurn = false
    private var ttsEndpoint: VoiceEndpointInfo?
    /// Throwing continuations: a timeout resumes them with
    /// `VoiceSessionError.timeout` so a stalled turn fails visibly
    /// instead of hanging; teardown resumes them with success so the
    /// awaiting turn unwinds and exits on the `callActive` check.
    private var flushWaiter: CheckedContinuation<Void, Error>?
    private var scheduledBuffers = 0
    private var finishedBuffers = 0
    private var bufferedFrames = 0
    private var playbackStarted = false
    private var playbackWaiter: CheckedContinuation<Void, Error>?
    private var flushDone = false
    /// The run-call task, so stop/fail can cancel it instead of
    /// leaving a hung socket receive behind.
    private var callTask: Task<Void, Never>?
    /// Seconds the TTS socket may take to confirm a flush / finish
    /// playback / send Begin before the turn fails visibly.
    private let ttsFlushTimeoutSeconds: UInt64 = 30
    private let ttsPlaybackTimeoutSeconds: UInt64 = 60
    private let ttsBeginTimeoutSeconds: UInt64 = 15
    private var micConverter: AVAudioConverter?
    private var micOutputFormat: AVAudioFormat?
    private var sttSampleRate: Double = 16_000
    private var ttsSampleRate: Double = 24_000
    /// Bumps on every start so a stale connect watchdog cannot kill a
    /// later call.
    private var callGeneration = 0
    /// Seconds a call may sit at "connecting" before it fails visibly.
    private let connectionTimeoutSeconds: UInt64 = 15
    /// TTS playback speed. The user reads the text faster than the
    /// voice speaks, so 1.5x closes the gap. AVAudioUnitTimePitch
    /// preserves pitch, so the voice stays natural (no chipmunk).
    private static let ttsPlaybackRate: Float = 1.5

    func selectChannel(_ id: VoiceChannelId) {
        channel = id
        VoiceChannelPreference.selected = id
    }

    func start(history: [ChatMessage], context: AssistantContext?) {
        guard phase == .idle || isFailed else { return }
        self.history = history
        var spoken = context
        spoken?.profile += "现在是语音通话：用口语短句回复，最多两三句，不用列表、标题和 markdown，数字和时间说完整。"
        self.context = spoken
        turns = []
        startedAt = Date()
        liveTranscript = ""
        lastReply = ""
        sessionReadyNote = ""
        phase = .connecting
        callActive = true
        callGeneration += 1
        let generation = callGeneration
        callTask = Task { await runCall() }
        Task { await watchConnection(generation: generation) }
    }

    /// If the call is still stuck at "connecting" after the timeout, fail
    /// visibly instead of hanging forever with a ticking timer.
    private func watchConnection(generation: Int) async {
        try? await Task.sleep(nanoseconds: connectionTimeoutSeconds * 1_000_000_000)
        guard callActive, phase == .connecting, generation == callGeneration else { return }
        failConnection("语音连不上，检查一下网络再试。")
    }

    /// Shared failure path: tear everything down, stop the timer, and show
    /// the reason. Used by the run-call catch and the connect watchdog.
    private func failConnection(_ message: String) {
        callActive = false
        callTask?.cancel()
        callTask = nil
        resumeTTSWaiters()
        tearDownAudio()
        sttTask?.cancel(with: .goingAway, reason: nil)
        ttsTask?.cancel(with: .goingAway, reason: nil)
        sttTask = nil
        ttsTask = nil
        sttSession?.invalidateAndCancel()
        ttsSession?.invalidateAndCancel()
        sttSession = nil
        ttsSession = nil
        startedAt = nil
        phase = .failed(message)
    }

    func stop() {
        if callActive, !turns.isEmpty, let startedAt {
            onCallEnded?(turns, max(1, Int(Date().timeIntervalSince(startedAt))))
        }
        startedAt = nil
        callActive = false
        processingTurn = false
        callTask?.cancel()
        callTask = nil
        resumeTTSWaiters()
        tearDownAudio()
        sttTask?.cancel(with: .goingAway, reason: nil)
        ttsTask?.cancel(with: .goingAway, reason: nil)
        sttTask = nil
        ttsTask = nil
        sttSession?.invalidateAndCancel()
        ttsSession?.invalidateAndCancel()
        sttSession = nil
        ttsSession = nil
        if case .failed = phase {
            // keep error visible until next start
        } else {
            phase = .idle
        }
    }

    /// Resume a pending waiter exactly once. A nil error resumes with
    /// success (teardown path: the awaiting turn unwinds and exits on
    /// its `callActive` check); a non-nil error fails the waiting turn.
    private func resumeFlushWaiter(throwing error: Error? = nil) {
        guard let waiter = flushWaiter else { return }
        flushWaiter = nil
        if let error { waiter.resume(throwing: error) } else { waiter.resume() }
    }

    private func resumePlaybackWaiter(throwing error: Error? = nil) {
        guard let waiter = playbackWaiter else { return }
        playbackWaiter = nil
        if let error { waiter.resume(throwing: error) } else { waiter.resume() }
    }

    /// Wake every waiter so no turn stays suspended after the call
    /// ends. Called from stop/fail and from the socket failure paths.
    private func resumeTTSWaiters() {
        resumeFlushWaiter()
        resumePlaybackWaiter()
    }

    /// Sleep, then run `action` unless cancelled first. Same pattern
    /// as the connect watchdog: the caller cancels the task when the
    /// wait it guards completes in time.
    private func startTTSWatchdog(seconds: UInt64, action: @escaping () -> Void) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            action()
        }
    }

    /// Simulator / UI check: mint session only, no microphone.
    func probeSessionOnly() async {
        phase = .connecting
        sessionReadyNote = ""
        do {
            switch channel {
            case .assemblyai:
                let session = try await ChatWorkerClient.stored().createAssemblyAIVoiceSession()
                sessionReadyNote =
                    "AssemblyAI 会话已签发（STT+TTS），约 \(session.expires_in_seconds ?? 60) 秒内有效。"
                phase = .idle
            case .openrouter:
                try await ChatWorkerClient.stored().probeOpenRouterVoiceSession()
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private func runCall() async {
        do {
            switch channel {
            case .openrouter:
                try await ChatWorkerClient.stored().probeOpenRouterVoiceSession()
            case .assemblyai:
                try await startAssemblyAICall()
            }
        } catch {
            // The watchdog may already have failed this call; do not
            // overwrite its message with a cancellation error.
            if callActive { failConnection(error.localizedDescription) }
        }
    }

    private func startAssemblyAICall() async throws {
        let permitted = await requestMicrophone()
        guard permitted else { throw VoiceSessionError.microphoneDenied }

        let session = try await ChatWorkerClient.stored().createAssemblyAIVoiceSession()
        guard callActive else { return }

        sttSampleRate = Double(session.stt.sample_rate ?? 16_000)
        ttsSampleRate = Double(session.tts.sample_rate ?? 24_000)

        try connectSTT(session.stt)
        try await connectTTS(session.tts)
        try await startMicCapture()
        guard callActive else { return }
        phase = .listening
        listenSTT()
    }

    private func requestMicrophone() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            return false
        }
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { cont in
                AVAudioApplication.requestRecordPermission { ok in
                    cont.resume(returning: ok)
                }
            }
        @unknown default:
            return false
        }
    }

    private func connectSTT(_ endpoint: VoiceEndpointInfo) throws {
        guard var components = URLComponents(string: endpoint.websocket_url) else {
            throw VoiceSessionError.failed
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "sample_rate", value: "\(endpoint.sample_rate ?? 16_000)"))
        items.append(URLQueryItem(name: "encoding", value: endpoint.encoding ?? "pcm_s16le"))
        // Pin the language: without it the model guesses, and
        // resampling distortion makes it guess English.
        items.append(URLQueryItem(name: "language_codes", value: "[\"zh\"]"))
        items.append(URLQueryItem(name: "token", value: endpoint.token))
        components.queryItems = items
        guard let url = components.url else { throw VoiceSessionError.failed }

        let session = URLSession(configuration: .default)
        sttSession = session
        let task = session.webSocketTask(with: url)
        sttTask = task
        task.resume()
    }

    private func listenSTT() {
        sttTask?.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.callActive else { return }
                switch result {
                case .failure(let error):
                    if self.callActive {
                        self.phase = .failed(error.localizedDescription)
                        self.stop()
                    }
                case .success(let message):
                    self.handleSTTMessage(message)
                    if self.callActive { self.listenSTT() }
                }
            }
        }
    }

    private func handleSTTMessage(_ message: URLSessionWebSocketTask.Message) {
        let text: String
        switch message {
        case .string(let value): text = value
        case .data(let data): text = String(decoding: data, as: UTF8.self)
        @unknown default: return
        }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        if type == "Turn" {
            let transcript = (json["transcript"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let end = json["end_of_turn"] as? Bool ?? false
            if !transcript.isEmpty { liveTranscript = transcript }
            if end, !transcript.isEmpty, !processingTurn {
                processingTurn = true
                Task { await self.handleFinalTranscript(transcript) }
            }
        }
    }

    private func handleFinalTranscript(_ transcript: String) async {
        defer { processingTurn = false }
        guard callActive else { return }
        phase = .thinking
        let userTurn = ChatMessage(role: .user, content: transcript)
        history.append(userTurn)
        turns.append(userTurn)
        // Confirmed: the turn is now in the transcript, so the gray
        // live line must go — otherwise it repeats the same sentence
        // below the confirmed turn once the AI has replied.
        liveTranscript = ""
        do {
            // Voice keeps to spoken replies for now; proposed actions
            // surface in text chat where they can be confirmed.
            let reply = try await WorkerChatClient.chat(messages: history, context: context).reply
            guard callActive else { return }
            let aiTurn = ChatMessage(role: .assistant, content: reply)
            history.append(aiTurn)
            turns.append(aiTurn)
            lastReply = reply
            if broadcastEnabled {
                phase = .speaking
                try await speak(reply)
                guard callActive else { return }
            }
            phase = .listening
        } catch {
            if callActive {
                phase = .failed(error.localizedDescription)
                stop()
            }
        }
    }

    /// One TTS socket for the whole call, opened at call start.
    private func connectTTS(_ endpoint: VoiceEndpointInfo) async throws {
        guard var components = URLComponents(string: endpoint.websocket_url) else {
            throw VoiceSessionError.failed
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "sample_rate", value: "\(endpoint.sample_rate ?? 24_000)"))
        items.append(URLQueryItem(name: "encoding", value: endpoint.encoding ?? "pcm_s16le"))
        if let voice = endpoint.voice_id, !voice.isEmpty {
            items.append(URLQueryItem(name: "voice_id", value: voice))
        }
        items.append(URLQueryItem(name: "language", value: "chinese"))
        items.append(URLQueryItem(name: "token", value: endpoint.token))
        components.queryItems = items
        guard let url = components.url else { throw VoiceSessionError.failed }
        ttsSampleRate = Double(endpoint.sample_rate ?? 24_000)
        ttsEndpoint = endpoint
        let session = URLSession(configuration: .default)
        ttsSession = session
        let task = session.webSocketTask(with: url)
        ttsTask = task
        task.resume()
        try await waitForTTSBegin(task)
        try preparePlayback(sampleRate: ttsSampleRate)
        receiveTTSLoop(task)
    }

    /// One speaker at a time: a tap-to-listen must not talk over a
    /// reply being broadcast, and vice versa.
    private var speakingNow = false

    /// Feed the reply sentence by sentence so the first sentence
    /// starts speaking while later ones are still synthesizing.
    private func speak(_ text: String) async throws {
        guard !speakingNow else { return }
        speakingNow = true
        defer { speakingNow = false }
        guard let task = ttsTask else { throw VoiceSessionError.failed }
        scheduledBuffers = 0
        finishedBuffers = 0
        bufferedFrames = 0
        playbackStarted = false
        flushDone = false
        // The node stays in playing state across turns; pause it so
        // this turn re-buffers instead of blurting the first chunk.
        player?.pause()
        for sentence in sentences(of: text) {
            let payload = try JSONSerialization.data(
                withJSONObject: ["type": "Generate", "text": sentence])
            try await task.send(.string(String(decoding: payload, as: UTF8.self)))
        }
        let flush = try JSONSerialization.data(withJSONObject: ["type": "Flush"] as [String: Any])
        try await task.send(.string(String(decoding: flush, as: UTF8.self)))
        // The flush wait used to hang forever when the socket died:
        // a timeout now fails the turn visibly, and teardown resumes
        // the waiter so the turn unwinds instead of suspending again.
        let flushTimeout = startTTSWatchdog(seconds: ttsFlushTimeoutSeconds) { [weak self] in
            self?.resumeFlushWaiter(throwing: VoiceSessionError.timeout)
        }
        try await withCheckedThrowingContinuation { flushWaiter = $0 }
        flushTimeout.cancel()
        guard callActive else { return }
        try await waitForPlaybackDone()
    }

    private func sentences(of text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if "。！？.!?\n".contains(ch), current.count >= 2 {
                result.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { result.append(current) }
        return result.isEmpty ? [text] : result
    }

    private func receiveTTSLoop(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.callActive else { return }
                switch result {
                case .success(let message):
                    self.handleTTSMessage(message)
                    self.receiveTTSLoop(task)
                case .failure(let error):
                    // The socket died: wake any suspended turn and fail
                    // visibly instead of silently dropping the loop and
                    // leaving `speak` hung on its waiters.
                    self.phase = .failed(error.localizedDescription)
                    self.stop()
                }
            }
        }
    }

    private func handleTTSMessage(_ message: URLSessionWebSocketTask.Message) {
        let text: String
        switch message {
        case .string(let value): text = value
        case .data(let data): text = String(decoding: data, as: UTF8.self)
        @unknown default: return
        }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }
        if type == "Audio", let b64 = json["audio"] as? String,
           let pcm = Data(base64Encoded: b64) {
            enqueuePCM(pcm, sampleRate: ttsSampleRate)
        } else if type == "Error" {
            // Server-side TTS failure: wake the suspended turn and fail
            // visibly instead of waiting on a flush that never comes.
            phase = .failed("语音播报出错，请再试一次。")
            stop()
        } else if type == "FlushDone" || type == "Termination" {
            flushDone = true
            if !playbackStarted, scheduledBuffers > 0 {
                playbackStarted = true
                player?.play()
            }
            flushWaiter?.resume()
            flushWaiter = nil
        }
    }

    private func waitForPlaybackDone() async throws {
        if scheduledBuffers == finishedBuffers, playbackStarted || scheduledBuffers == 0 { return }
        guard callActive else { return }
        let playbackTimeout = startTTSWatchdog(seconds: ttsPlaybackTimeoutSeconds) { [weak self] in
            self?.resumePlaybackWaiter(throwing: VoiceSessionError.timeout)
        }
        try await withCheckedThrowingContinuation { playbackWaiter = $0 }
        playbackTimeout.cancel()
    }

    private func waitForTTSBegin(_ task: URLSessionWebSocketTask) async throws {
        // Frames are capped at 20, but a single receive() has no time
        // bound: race the loop against a timeout so a dead socket fails
        // the connect step instead of hanging it.
        let timeoutNanos = ttsBeginTimeoutSeconds * 1_000_000_000
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await self.waitForTTSBeginFrames(task) }
            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNanos)
                throw VoiceSessionError.timeout
            }
            _ = try await group.next()
            group.cancelAll()
        }
    }

    private func waitForTTSBeginFrames(_ task: URLSessionWebSocketTask) async throws {
        for _ in 0..<20 {
            let message = try await task.receive()
            let text: String
            switch message {
            case .string(let value): text = value
            case .data(let data): text = String(decoding: data, as: UTF8.self)
            @unknown default: continue
            }
            guard let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String else { continue }
            if type == "Begin" { return }
            if type == "Error" { throw VoiceSessionError.failed }
        }
        // Twenty frames and no Begin means the TTS socket is dead;
        // fail instead of drifting into "listening" with no voice.
        throw VoiceSessionError.failed
    }

    private func startMicCapture() throws {
        let audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        // No usable mic input (e.g. Simulator): installTap would raise
        // an NSException and crash the app. Skip mic capture; the call
        // is still live for TTS playback and the sockets stay up.
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            return
        }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                       sampleRate: inputFormat.sampleRate,
                                       channels: 1,
                                       interleaved: false),
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                         sampleRate: sttSampleRate,
                                         channels: 1,
                                         interleaved: true),
              let converter = AVAudioConverter(from: mono, to: output) else {
            throw VoiceSessionError.failed
        }
        micConverter = converter
        micOutputFormat = output

        input.installTap(onBus: 0, bufferSize: 2048, format: mono) { [weak self] buffer, _ in
            guard let self else { return }
            // Convert on the tap thread: proper anti-aliased
            // resampling, no main-actor hop per buffer.
            guard let data = self.convertedPCM16(from: buffer) else { return }
            Task { @MainActor in
                guard self.callActive, self.phase == .listening, !self.processingTurn else { return }
                self.sttTask?.send(.data(data)) { _ in }
            }
        }
        audioEngine.prepare()
        try audioEngine.start()
        engine = audioEngine
    }

    private func convertedPCM16(from buffer: AVAudioPCMBuffer) -> Data? {
        guard let converter = micConverter, let output = micOutputFormat else { return nil }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity)
        else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, converted.frameLength > 0,
              let channel = converted.int16ChannelData?[0] else { return nil }
        return Data(bytes: channel, count: Int(converted.frameLength) * 2)
    }

    private func preparePlayback(sampleRate: Double) throws {
        if playerEngine == nil {
            let eng = AVAudioEngine()
            let node = AVAudioPlayerNode()
            // Time-pitch unit between player and mixer: speeds playback
            // to ttsPlaybackRate while keeping the pitch natural.
            let timePitch = AVAudioUnitTimePitch()
            timePitch.rate = Self.ttsPlaybackRate
            timePitch.pitch = 1.0
            eng.attach(node)
            eng.attach(timePitch)
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                       sampleRate: sampleRate,
                                       channels: 1,
                                       interleaved: false)!
            eng.connect(node, to: timePitch, format: format)
            eng.connect(timePitch, to: eng.mainMixerNode, format: format)
            try eng.start()
            playerEngine = eng
            player = node
        }
    }

    private func enqueuePCM(_ data: Data, sampleRate: Double) {
        guard let player else { return }
        let frameCount = data.count / 2
        guard frameCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: sampleRate,
                                         channels: 1,
                                         interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount))
        else { return }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        data.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Int16.self)
            let dst = buffer.floatChannelData![0]
            for i in 0..<frameCount {
                dst[i] = Float(src[i]) / Float(Int16.max)
            }
        }
        scheduledBuffers += 1
        bufferedFrames += frameCount
        player.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.finishedBuffers += 1
                if self.finishedBuffers >= self.scheduledBuffers {
                    if self.flushDone {
                        self.playbackWaiter?.resume()
                        self.playbackWaiter = nil
                    } else if self.playbackStarted {
                        // Queue drained mid-reply: pause and
                        // re-buffer instead of chopping.
                        self.player?.pause()
                        self.playbackStarted = false
                        self.bufferedFrames = 0
                    }
                }
            }
        }
        // Prebuffer ~0.5s before starting so network jitter
        // doesn't chop the first sentence.
        if !playbackStarted, Double(bufferedFrames) >= ttsSampleRate * 0.75 {
            playbackStarted = true
            player.play()
        }
    }

    private func tearDownAudio() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        player?.stop()
        playerEngine?.stop()
        player = nil
        playerEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
