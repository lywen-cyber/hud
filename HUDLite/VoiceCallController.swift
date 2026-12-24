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
    private var sttSampleRate: Double = 16_000
    private var ttsSampleRate: Double = 24_000

    func selectChannel(_ id: VoiceChannelId) {
        channel = id
        VoiceChannelPreference.selected = id
    }

    func start(history: [ChatMessage], context: AssistantContext?) {
        guard phase == .idle || isFailed else { return }
        self.history = history
        self.context = context
        liveTranscript = ""
        lastReply = ""
        sessionReadyNote = ""
        phase = .connecting
        callActive = true
        Task { await runCall() }
    }

    func stop() {
        callActive = false
        processingTurn = false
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
            callActive = false
            tearDownAudio()
            phase = .failed(error.localizedDescription)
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
        history.append(ChatMessage(role: .user, content: transcript))
        liveTranscript = transcript
        do {
            // Voice keeps to spoken replies for now; proposed actions
            // surface in text chat where they can be confirmed.
            let reply = try await OpenRouterClient.chat(messages: history, context: context).reply
            guard callActive else { return }
            history.append(ChatMessage(role: .assistant, content: reply))
            lastReply = reply
            phase = .speaking
            // Re-mint TTS token if needed by opening a fresh session for TTS only.
            let session = try await ChatWorkerClient.stored().createAssemblyAIVoiceSession()
            guard callActive else { return }
            try await speak(reply, endpoint: session.tts)
            guard callActive else { return }
            phase = .listening
        } catch {
            if callActive {
                phase = .failed(error.localizedDescription)
                stop()
            }
        }
    }

    private func speak(_ text: String, endpoint: VoiceEndpointInfo) async throws {
        guard var components = URLComponents(string: endpoint.websocket_url) else {
            throw VoiceSessionError.failed
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "sample_rate", value: "\(endpoint.sample_rate ?? 24_000)"))
        items.append(URLQueryItem(name: "encoding", value: endpoint.encoding ?? "pcm_s16le"))
        if let voice = endpoint.voice_id, !voice.isEmpty {
            items.append(URLQueryItem(name: "voice_id", value: voice))
        }
        items.append(URLQueryItem(name: "token", value: endpoint.token))
        components.queryItems = items
        guard let url = components.url else { throw VoiceSessionError.failed }

        let session = URLSession(configuration: .default)
        ttsSession = session
        let task = session.webSocketTask(with: url)
        ttsTask = task
        task.resume()

        try await waitForTTSBegin(task)
        let chunks = chunkText(text, limit: 400)
        for chunk in chunks {
            let payloadObj: [String: Any] = ["type": "Generate", "text": chunk]
            let payload = try JSONSerialization.data(withJSONObject: payloadObj)
            try await task.send(.string(String(decoding: payload, as: UTF8.self)))
        }
        let flush = try JSONSerialization.data(withJSONObject: ["type": "Flush"] as [String: Any])
        try await task.send(.string(String(decoding: flush, as: UTF8.self)))

        try await preparePlayback(sampleRate: ttsSampleRate)
        try await receiveTTSAudio(task)
        let terminate = try JSONSerialization.data(withJSONObject: ["type": "Terminate"] as [String: Any])
        try? await task.send(.string(String(decoding: terminate, as: UTF8.self)))
        task.cancel(with: .goingAway, reason: nil)
        ttsTask = nil
        ttsSession?.invalidateAndCancel()
        ttsSession = nil
    }

    private func waitForTTSBegin(_ task: URLSessionWebSocketTask) async throws {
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
    }

    private func receiveTTSAudio(_ task: URLSessionWebSocketTask) async throws {
        while callActive {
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
            if type == "Audio", let b64 = json["audio"] as? String,
               let pcm = Data(base64Encoded: b64) {
                enqueuePCM(pcm, sampleRate: ttsSampleRate)
            } else if type == "FlushDone" || type == "Termination" {
                // Let buffered audio finish roughly.
                try await Task.sleep(nanoseconds: 400_000_000)
                return
            } else if type == "Error" {
                throw VoiceSessionError.failed
            }
        }
    }

    private func chunkText(_ text: String, limit: Int) -> [String] {
        guard text.count > limit else { return [text] }
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[start..<end]))
            start = end
        }
        return result
    }

    private func startMicCapture() throws {
        let audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                       sampleRate: inputFormat.sampleRate,
                                       channels: 1,
                                       interleaved: false) else {
            throw VoiceSessionError.failed
        }

        input.installTap(onBus: 0, bufferSize: 2048, format: mono) { [weak self] buffer, _ in
            guard let self else { return }
            Task { @MainActor in
                guard self.callActive, self.phase == .listening, !self.processingTurn else { return }
                if let data = self.pcm16Data(from: buffer, targetRate: self.sttSampleRate) {
                    self.sttTask?.send(.data(data)) { _ in }
                }
            }
        }
        audioEngine.prepare()
        try audioEngine.start()
        engine = audioEngine
    }

    private func pcm16Data(from buffer: AVAudioPCMBuffer, targetRate: Double) -> Data? {
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        let sourceRate = buffer.format.sampleRate
        let frameCount = Int(buffer.frameLength)
        if frameCount == 0 { return nil }

        let ratio = sourceRate / targetRate
        let outCount = max(1, Int(Double(frameCount) / ratio))
        var out = Data(count: outCount * 2)
        out.withUnsafeMutableBytes { raw in
            let dst = raw.bindMemory(to: Int16.self)
            for i in 0..<outCount {
                let srcIndex = min(frameCount - 1, Int(Double(i) * ratio))
                let sample = channel[srcIndex]
                let clipped = max(-1.0, min(1.0, sample))
                dst[i] = Int16(clipped * Float(Int16.max))
            }
        }
        return out
    }

    private func preparePlayback(sampleRate: Double) throws {
        if playerEngine == nil {
            let eng = AVAudioEngine()
            let node = AVAudioPlayerNode()
            eng.attach(node)
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                       sampleRate: sampleRate,
                                       channels: 1,
                                       interleaved: false)!
            eng.connect(node, to: eng.mainMixerNode, format: format)
            try eng.start()
            playerEngine = eng
            player = node
            node.play()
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
        player.scheduleBuffer(buffer, completionHandler: nil)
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
