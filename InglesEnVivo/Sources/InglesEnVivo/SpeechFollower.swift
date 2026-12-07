import AVFoundation
import Speech

/// Follows the user's voice while they read the answer aloud, like Textream's word tracking.
/// Apple's speech recognizer runs on this Mac when it can; the microphone audio never goes to Google.
@MainActor
final class SpeechFollower: ObservableObject {
    @Published private(set) var words: [String] = []
    /// How many words of the answer have been read.
    @Published private(set) var position = 0
    @Published private(set) var listening = false
    @Published private(set) var problem: String?
    /// Microphone to listen to, by CoreAudio UID. Empty means the system default.
    var deviceUID = "" {
        didSet {
            guard deviceUID != oldValue, listening else { return }
            restartEngine()
        }
    }

    private var keys: [String] = []
    private var wanted = false
    private var starting = false
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private let sink = RequestSink()
    private var taskStart = 0
    private var generation = 0
    private var failures: [ContinuousClock.Instant] = []
    private var configObserver: NSObjectProtocol?

    /// Sets the text to follow. A new answer starts again from its first word.
    func load(_ text: String, isNew: Bool) {
        let next = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if isNew {
            words = next
            keys = next.map(Self.key)
            position = 0
            if listening { restartTask() }
        } else if next != words {
            words = next
            keys = next.map(Self.key)
            position = min(position, words.count)
        }
    }

    /// Moves forward by hand, for when recognition misses a phrase.
    func jump(to index: Int) {
        position = min(max(index, 0), words.count)
        if listening { restartTask() }
    }

    /// After a problem (for example a denied permission) it waits until voice mode is switched off and on.
    func start() {
        wanted = true
        guard !listening, !starting, problem == nil else { return }
        starting = true
        Task { await begin() }
    }

    func stop() {
        guard wanted || listening || starting || problem != nil else { return }
        wanted = false
        problem = nil
        teardown()
    }

    private func begin() async {
        defer { starting = false }
        guard await authorize(), wanted else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            problem = "El reconocimiento de voz en inglés no está disponible ahora en este Mac."
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if !deviceUID.isEmpty {
            guard let device = AudioDevices.deviceID(forUID: deviceUID), let unit = input.audioUnit,
                  AudioDevices.use(device, for: unit) else {
                problem = "El micrófono elegido no está conectado. Elige otro en Configuración → Audio."
                return
            }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "No se encontró un micrófono."
            return
        }
        let sink = self.sink
        // The tap runs on an audio thread. @Sendable keeps the closure off the main actor; without it,
        // Swift 6 would treat it as main-actor code and stop the app on the first buffer.
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { @Sendable buffer, _ in sink.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            problem = "No se pudo abrir el micrófono."
            return
        }
        guard wanted else {
            engine.stop()
            input.removeTap(onBus: 0)
            return
        }
        self.recognizer = recognizer
        self.engine = engine
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartEngine() }
        }
        problem = nil
        listening = true
        restartTask()
    }

    private func authorize() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            let status = SFSpeechRecognizer.authorizationStatus()
            guard status == .notDetermined else {
                continuation.resume(returning: status)
                return
            }
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status) }
        }
        guard speech == .authorized else {
            problem = "Permite el reconocimiento de voz en Ajustes del Sistema → Privacidad y seguridad."
            return false
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return true }
        default:
            break
        }
        problem = "Permite el micrófono en Ajustes del Sistema → Privacidad y seguridad → Micrófono."
        return false
    }

    /// Starts a fresh recognition task that aligns from the current word. Tasks also end on their own
    /// after a silence, so this runs again whenever one finishes.
    private func restartTask() {
        guard let recognizer else { return }
        task?.cancel()
        generation += 1
        let current = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = false
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        // The answer's own words make the recognizer expect them, which helps with an accent.
        request.contextualStrings = Array(Set(keys.dropFirst(position).filter { $0.count >= 3 }).prefix(100))
        sink.set(request)
        taskStart = position
        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let spoken = result?.bestTranscription.segments.map(\.substring) ?? []
            let finished = (result?.isFinal ?? false) || error != nil
            Task { @MainActor in self?.receive(spoken, finished: finished, failed: error != nil, generation: current) }
        }
    }

    private func receive(_ spoken: [String], finished: Bool, failed: Bool, generation: Int) {
        guard generation == self.generation, listening else { return }
        if !spoken.isEmpty {
            let reached = Self.align(spoken.map(Self.key), to: keys, from: taskStart)
            if reached > position { position = reached }
        }
        guard finished else { return }
        if failed {
            let now = ContinuousClock.now
            failures = failures.filter { $0.duration(to: now) < .seconds(4) } + [now]
            if failures.count >= 5 {
                problem = "El reconocimiento de voz se detuvo. Desactiva y vuelve a activar el micrófono."
                teardown()
                return
            }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(failed ? 300 : 50))
            guard generation == self.generation, self.listening else { return }
            self.restartTask()
        }
    }

    private func restartEngine() {
        guard wanted else { return }
        teardown()
        start()
    }

    private func teardown() {
        generation += 1
        task?.cancel()
        task = nil
        sink.set(nil)
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        recognizer = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        listening = false
    }

    // MARK: - Alignment

    static func key(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" }
    }

    /// Walks the recognized words through the script from `start` and returns how far the reader got.
    /// Short words only match the next couple of script words; longer ones may skip a few that the
    /// recognizer missed or the reader left out.
    static func align(_ spoken: [String], to script: [String], from start: Int) -> Int {
        var position = start
        for word in spoken where !word.isEmpty {
            guard position < script.count else { break }
            let reach = word.count <= 3 ? 2 : 5
            let end = min(position + reach, script.count)
            if let hit = (position..<end).first(where: { similar(script[$0], word) }) {
                position = hit + 1
            }
        }
        return position
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count >= 4, b.count >= 4 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return true }
        return distance(a, b) <= (max(a.count, b.count) >= 7 ? 2 : 1)
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// Splits the answer into short phrases that fit on one line, breaking after punctuation when possible.
    static func phrases(_ words: [String], maxCharacters: Int) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        var length = 0
        for (index, word) in words.enumerated() {
            let added = (length == 0 ? 0 : 1) + word.count
            if length > 0, length + added > maxCharacters {
                ranges.append(start..<index)
                start = index
                length = word.count
            } else {
                length += added
            }
            if let last = word.last, ".!?;:".contains(last), index - start >= 1 {
                ranges.append(start..<(index + 1))
                start = index + 1
                length = 0
            }
        }
        if start < words.count { ranges.append(start..<words.count) }
        return ranges
    }
}

/// Hands microphone buffers to whichever recognition request is current. The audio tap runs on its
/// own thread, so the request sits behind a lock.
private final class RequestSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ next: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        let previous = request
        request = next
        lock.unlock()
        previous?.endAudio()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = request
        lock.unlock()
        current?.append(buffer)
    }
}
