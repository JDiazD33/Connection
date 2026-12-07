import Foundation
import os

/// Live transcription with Deepgram Nova-3 over a WebSocket.
///
/// Deepgram returns provisional results while someone speaks and final pieces as it settles them.
/// This connection joins the pieces of one utterance and reports the whole utterance as final when
/// Deepgram detects the end of speech, or when the app sends `Finalize` after hearing silence.
/// Each word carries a speaker number, so two interviewers can be told apart.
final class DeepgramConnection: TranscriptionLink {
    let provider = TranscriptionProvider.deepgram
    /// Deepgram closes a connection that receives nothing for about ten seconds.
    let keepAliveInterval = Duration.seconds(4)
    /// Only for local tests against a mock server.
    static let endpoint = ProcessInfo.processInfo.environment["INGLES_EN_VIVO_DEEPGRAM_URL"]
        ?? "wss://api.deepgram.com/v1/listen"

    private let socket: URLSessionWebSocketTask
    private let utterance = OSAllocatedUnfairLock(initialState: Utterance())

    private struct Utterance: Sendable {
        var pieces: [String] = []
        var words: [Int: Int] = [:]

        var text: String { pieces.joined(separator: " ") }
        var speaker: Int? { words.max { $0.value < $1.value }?.key }
    }

    private init(key: String, keyterms: [String]) {
        var components = URLComponents(string: Self.endpoint)!
        var items = [
            URLQueryItem(name: "model", value: "nova-3"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "channels", value: "1"),
            URLQueryItem(name: "interim_results", value: "true"),
            // Deepgram's own end of speech after 300 ms of silence. The app also sends Finalize after
            // 450 ms, whichever comes first settles the utterance.
            URLQueryItem(name: "endpointing", value: "300"),
            URLQueryItem(name: "utterance_end_ms", value: "1000"),
            URLQueryItem(name: "vad_events", value: "true"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "diarize", value: "true")
        ]
        items += keyterms.map { URLQueryItem(name: "keyterm", value: $0) }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 900
        socket = URLSession.shared.webSocketTask(with: request)
    }

    /// Opens the connection. Keyterms help with names such as Trujillo or Sofia University; if
    /// Deepgram rejects them, the connection opens without them.
    static func open(key: String, keyterms: [String] = []) async throws -> DeepgramConnection {
        let terms = Self.limit(keyterms)
        do {
            return try await attempt(key: key, keyterms: terms)
        } catch AssistantError.deepgramRejected(400) where !terms.isEmpty {
            return try await attempt(key: key, keyterms: [])
        }
    }

    private static func attempt(key: String, keyterms: [String]) async throws -> DeepgramConnection {
        let connection = DeepgramConnection(key: key, keyterms: keyterms)
        connection.socket.resume()
        do {
            // The first message only goes through once the handshake succeeded.
            try await connection.keepAlive()
            return connection
        } catch {
            let status = (connection.socket.response as? HTTPURLResponse)?.statusCode
            connection.close()
            if let status, status >= 400 { throw AssistantError.deepgramRejected(status) }
            throw error
        }
    }

    /// Deepgram allows about 500 tokens of keyterms; this stays well below that.
    private static func limit(_ terms: [String]) -> [String] {
        var kept: [String] = []
        var characters = 0
        for term in terms where kept.count < 50 {
            characters += term.count
            guard characters <= 700 else { break }
            kept.append(term)
        }
        return kept
    }

    func send(_ packet: AudioPacket, timeout: Duration) async throws {
        let socket = self.socket
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }
        switch packet {
        case let .samples(data):
            try await socket.send(.data(data))
        case .endOfSpeech:
            // Settles whatever Deepgram still holds, without waiting for its own silence timer.
            try await socket.send(.string(#"{"type":"Finalize"}"#))
        case .pause, .speechStarted:
            return
        }
    }

    func keepAlive() async throws {
        let socket = self.socket
        let watchdog = Task {
            try await Task.sleep(for: .seconds(5))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }
        try await socket.send(.string(#"{"type":"KeepAlive"}"#))
    }

    func receive() async throws -> LiveEvent {
        while true {
            let data: Data
            switch try await socket.receive() {
            case let .data(value): data = value
            case let .string(value): data = Data(value.utf8)
            @unknown default: throw AssistantError.connection
            }
            guard let kind = try? JSONDecoder().decode(Kind.self, from: data) else { continue }
            switch kind.type {
            case "Results":
                guard let result = try? JSONDecoder().decode(Result.self, from: data),
                      let event = absorb(result) else { continue }
                return event
            case "UtteranceEnd":
                if let event = finishUtterance() { return event }
            default:
                continue
            }
        }
    }

    func close() {
        socket.send(.string(#"{"type":"CloseStream"}"#)) { _ in }
        socket.cancel(with: .goingAway, reason: nil)
    }

    private func absorb(_ result: Result) -> LiveEvent? {
        let alternative = result.channel.alternatives.first
        let transcript = alternative?.transcript.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let speakers = alternative?.words?.compactMap(\.speaker) ?? []
        if result.isFinal == true {
            utterance.withLock { current in
                if !transcript.isEmpty { current.pieces.append(transcript) }
                for speaker in speakers { current.words[speaker, default: 0] += 1 }
            }
            if result.speechFinal == true || result.fromFinalize == true { return finishUtterance() }
            let current = utterance.withLock { $0 }
            return current.pieces.isEmpty ? nil : Self.event(interim: current.text, speaker: current.speaker)
        }
        guard !transcript.isEmpty else { return nil }
        let current = utterance.withLock { $0 }
        let running = (current.pieces + [transcript]).joined(separator: " ")
        let speaker = current.speaker ?? speakers.first
        return Self.event(interim: running, speaker: speaker)
    }

    private func finishUtterance() -> LiveEvent? {
        let finished = utterance.withLock { current -> Utterance in
            defer { current = Utterance() }
            return current
        }
        guard !finished.pieces.isEmpty else { return nil }
        return LiveEvent(setupComplete: nil, serverContent: .init(
            inputTranscription: .init(text: finished.text), interimInputTranscription: nil, speaker: finished.speaker
        ), goAway: nil)
    }

    private static func event(interim: String, speaker: Int?) -> LiveEvent {
        LiveEvent(setupComplete: nil, serverContent: .init(
            inputTranscription: nil, interimInputTranscription: .init(text: interim), speaker: speaker
        ), goAway: nil)
    }

    private struct Kind: Decodable { let type: String }

    private struct Result: Decodable {
        struct Channel: Decodable {
            struct Alternative: Decodable {
                struct Word: Decodable { let speaker: Int? }
                let transcript: String
                let words: [Word]?
            }
            let alternatives: [Alternative]
        }
        let channel: Channel
        let isFinal: Bool?
        let speechFinal: Bool?
        let fromFinalize: Bool?

        enum CodingKeys: String, CodingKey {
            case channel
            case isFinal = "is_final"
            case speechFinal = "speech_final"
            case fromFinalize = "from_finalize"
        }
    }
}
