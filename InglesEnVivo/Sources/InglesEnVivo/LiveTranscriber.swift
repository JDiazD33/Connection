import Foundation

struct LiveEvent: Decodable, Sendable {
    struct Empty: Decodable, Sendable {}
    struct Content: Decodable, Sendable {
        struct Transcript: Decodable, Sendable { let text: String? }
        let inputTranscription: Transcript?
        let interimInputTranscription: Transcript?
        /// Who spoke, when the service can tell voices apart (Deepgram). The same number is the same person.
        var speaker: Int? = nil
    }
    let setupComplete: Empty?
    let serverContent: Content?
    let goAway: Empty?
}

enum TranscriptionProvider: String, Sendable {
    case deepgram, gemini

    var name: String { self == .deepgram ? "Deepgram" : "Google" }
}

/// One streaming connection to a transcription service.
protocol TranscriptionLink: AnyObject, Sendable {
    var provider: TranscriptionProvider { get }
    /// How often to prove the connection is alive while nobody speaks.
    var keepAliveInterval: Duration { get }
    func send(_ packet: AudioPacket, timeout: Duration) async throws
    func keepAlive() async throws
    func receive() async throws -> LiveEvent
    func close()
}

extension TranscriptionLink {
    func send(_ packet: AudioPacket) async throws { try await send(packet, timeout: .seconds(3)) }
}

/// One WebSocket to Gemini Live. Google ends each one after about ten minutes.
final class LiveConnection: TranscriptionLink {
    let provider = TranscriptionProvider.gemini
    let keepAliveInterval = Duration.seconds(
        Double(ProcessInfo.processInfo.environment["INGLES_EN_VIVO_PING_SECONDS"] ?? "") ?? 15
    )
    private let socket: URLSessionWebSocketTask

    private init(key: String) {
        // INGLES_EN_VIVO_LIVE_URL is only for local tests against a mock server.
        var endpoint = ProcessInfo.processInfo.environment["INGLES_EN_VIVO_LIVE_URL"].flatMap(URLComponents.init(string:))
            ?? URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
        endpoint.queryItems = [URLQueryItem(name: "key", value: key)]
        var request = URLRequest(url: endpoint.url!)
        // For a WebSocket this is an idle timeout: a short value would close the connection during a
        // silent stretch of the meeting. The handshake has its own 10-second limit in prepare().
        request.timeoutInterval = 900
        socket = URLSession.shared.webSocketTask(with: request)
    }

    /// `vocabulary` biases recognition toward names such as Trujillo or Sofia University. If the
    /// service rejects the list, the connection opens without it rather than not at all.
    static func open(key: String, vocabulary: [String] = []) async throws -> LiveConnection {
        do {
            return try await attempt(key: key, vocabulary: vocabulary)
        } catch where !vocabulary.isEmpty && !(error is CancellationError) {
            return try await attempt(key: key, vocabulary: [])
        }
    }

    private static func attempt(key: String, vocabulary: [String]) async throws -> LiveConnection {
        let connection = LiveConnection(key: key)
        do {
            try await connection.prepare(vocabulary: vocabulary)
            return connection
        } catch {
            connection.close()
            throw error
        }
    }

    private func prepare(vocabulary: [String]) async throws {
        socket.resume()
        let socket = self.socket
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        var transcription: [String: Any] = ["mode": "VERBATIM", "languageCodes": ["en-US"]]
        if !vocabulary.isEmpty { transcription["customVocabulary"] = vocabulary }
        try await send([
            "setup": [
                "model": "models/\(Gemini.liveModel)",
                "generationConfig": ["responseModalities": ["TEXT"]],
                "inputAudioTranscription": transcription,
                // Fallback only. The app sends audioStreamEnd as soon as its own detector hears silence,
                // which finalizes the transcript without waiting for this timer.
                "realtimeInputConfig": ["automaticActivityDetection": ["silenceDurationMs": 500]]
            ]
        ])
        guard try await receive().setupComplete != nil else { throw AssistantError.connection }
    }

    /// Sends a packet. A send that stalls closes the socket, so the transcriber reconnects instead of waiting.
    func send(_ packet: AudioPacket, timeout: Duration) async throws {
        let socket = self.socket
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }
        switch packet {
        case let .samples(data):
            try await send(["realtimeInput": ["audio": ["data": data.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]]])
        case .endOfSpeech:
            try await send(["realtimeInput": ["audioStreamEnd": true]])
        case .pause, .speechStarted:
            return
        }
    }

    /// Confirms the connection still answers while nobody speaks and no audio is being sent.
    func keepAlive() async throws {
        let timeout = Duration.seconds(5)
        let socket = self.socket
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            socket.sendPing { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func receive() async throws -> LiveEvent {
        let data: Data
        switch try await socket.receive() {
        case let .data(value): data = value
        case let .string(value): data = Data(value.utf8)
        @unknown default: throw AssistantError.connection
        }
        return try JSONDecoder().decode(LiveEvent.self, from: data)
    }

    func close() {
        socket.cancel(with: .goingAway, reason: nil)
    }

    private func send(_ message: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: message)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }
}

/// Where the audio comes from. `AudioCapture` in the app; a scripted source in tests.
@MainActor
protocol PacketSource: AnyObject {
    var packets: AudioCapture.Packets { get }
    func start(bundleID: String) async throws
    func stop() async
}

extension AudioCapture: PacketSource {}

/// Keys for the transcription services, in order of preference.
struct TranscriptionKeys: Sendable {
    /// Main transcriber when present.
    var deepgram: String?
    /// Google: backup transcriber, and always used for the answers.
    var gemini: String
}

/// Keeps one audio capture running for the whole meeting and moves it between connections.
/// Deepgram is the main transcriber and Google Gemini Live the backup: if Deepgram cannot connect,
/// Google takes over on its own. When a connection is about to end, the next one opens first and
/// the audio switches over without a gap. If a connection drops, recent audio waits in a buffer.
@MainActor
final class LiveTranscriber {
    enum Event {
        case content(LiveEvent.Content)
        /// The other person is heard again after a pause.
        case speechStarted
        case paused(ContinuousClock.Instant)
        case speechEnded(ContinuousClock.Instant)
        case reconnecting
        case reconnected
        /// Which service transcribes now.
        case provider(TranscriptionProvider)
        /// Something the user should know that does not stop the session.
        case notice(String)
        case failed(Error)
    }

    private let keys: TranscriptionKeys
    private let vocabulary: [String]
    private let onEvent: (Event) -> Void
    private let capture: PacketSource
    private var active: (any TranscriptionLink)?
    private var standby: (any TranscriptionLink)?
    private var backlog: [AudioPacket] = []
    private var renewing = false
    private var stopped = false
    /// Set when Deepgram rejects the key or has no credit; the rest of the session uses Google.
    private var deepgramRejected = false
    private var tasks: [Task<Void, Never>] = []

    init(keys: TranscriptionKeys, capture: PacketSource, vocabulary: [String] = [],
         onEvent: @escaping (Event) -> Void) {
        self.keys = keys
        self.vocabulary = vocabulary
        self.capture = capture
        self.onEvent = onEvent
    }

    /// Opens the first connection and the capture at the same time.
    func start(bundleID: String) async throws {
        let opening = Task { try await openLink() }
        do {
            try await capture.start(bundleID: bundleID)
            let first = try await opening.value
            guard !stopped else {
                first.close()
                throw CancellationError()
            }
            active = first
            onEvent(.provider(first.provider))
            listen(to: first)
        } catch {
            opening.cancel()
            Task { (try? await opening.value)?.close() }
            await capture.stop()
            throw error
        }
    }

    /// Deepgram first; Google if there is no Deepgram key or Deepgram cannot connect.
    private func openLink() async throws -> any TranscriptionLink {
        if let deepgram = keys.deepgram, !deepgramRejected {
            do {
                return try await DeepgramConnection.open(key: deepgram, keyterms: vocabulary)
            } catch let AssistantError.deepgramRejected(status) where [401, 402, 403].contains(status) {
                deepgramRejected = true
                onEvent(.notice(AssistantError.deepgramRejected(status).localizedDescription))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A network problem with Deepgram right now: Google covers this connection.
            }
        }
        return try await LiveConnection.open(key: keys.gemini, vocabulary: vocabulary)
    }

    /// Forwards audio until the capture ends. Throws when macOS stops the capture.
    func run() async throws {
        for try await packet in capture.packets {
            if case let .pause(instant) = packet {
                onEvent(.paused(instant))
                continue
            }
            if case .speechStarted = packet {
                onEvent(.speechStarted)
                continue
            }
            if case let .endOfSpeech(instant) = packet { onEvent(.speechEnded(instant)) }
            if let next = standby { await promote(next) }
            guard let live = active else {
                keep(packet)
                continue
            }
            do {
                try await live.send(packet)
            } catch {
                keep(packet)
                lost(live)
            }
        }
    }

    func stop() async {
        stopped = true
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        active?.close()
        standby?.close()
        active = nil
        standby = nil
        backlog.removeAll()
        await capture.stop()
    }

    private func listen(to live: any TranscriptionLink) {
        // A dead connection shows up within seconds even during long silences, and Deepgram needs
        // a sign of life every few seconds while no audio is sent.
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: live.keepAliveInterval)
                guard let self, !Task.isCancelled, live === active || live === standby else { return }
                do {
                    try await live.keepAlive()
                } catch {
                    guard !Task.isCancelled else { return }
                    lost(live)
                    return
                }
            }
        })
        tasks.append(Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let event = try await live.receive()
                    guard let self else { return }
                    if let content = event.serverContent { onEvent(.content(content)) }
                    if event.goAway != nil, live === active { renew() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.lost(live)
            }
        })
    }

    private func promote(_ next: any TranscriptionLink) async {
        standby = nil
        if let previous = active {
            // Let the old connection finalize what it already heard, then close it.
            try? await previous.send(.endOfSpeech(.now))
            Task {
                try? await Task.sleep(for: .seconds(4))
                previous.close()
            }
        }
        active = next
        onEvent(.provider(next.provider))
        let pending = backlog
        backlog.removeAll()
        for packet in pending {
            do {
                try await next.send(packet)
            } catch {
                lost(next)
                return
            }
        }
    }

    private func lost(_ live: any TranscriptionLink) {
        live.close()
        guard !stopped else { return }
        if live === active {
            active = nil
            if standby == nil { onEvent(.reconnecting) }
            renew()
        } else if live === standby {
            standby = nil
            renew()
        }
    }

    private func renew() {
        guard !renewing, standby == nil, !stopped else { return }
        renewing = true
        tasks.append(Task { [weak self] in
            var delay = Duration.milliseconds(300)
            for attempt in 1...6 {
                do {
                    guard let self else { return }
                    let fresh = try await openLink()
                    guard !stopped, !Task.isCancelled else {
                        fresh.close()
                        return
                    }
                    renewing = false
                    standby = fresh
                    listen(to: fresh)
                    if active == nil { onEvent(.reconnected) }
                    return
                } catch {
                    guard !Task.isCancelled, let self, !stopped else { return }
                    if attempt == 6 {
                        renewing = false
                        onEvent(.failed(error))
                        return
                    }
                    try? await Task.sleep(for: delay)
                    delay = min(delay * 2, .seconds(4))
                }
            }
        })
    }

    /// Keeps the last eight seconds of audio while no connection is ready.
    private func keep(_ packet: AudioPacket) {
        backlog.append(packet)
        if backlog.count > 80 { backlog.removeFirst(backlog.count - 80) }
    }
}
