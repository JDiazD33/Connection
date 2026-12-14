import AppKit
import Combine
import ScreenCaptureKit
import Security

struct AudioSource: Identifiable, Hashable {
    /// Everything the Mac plays, for calls in a browser or an app that is not listed.
    static let systemID = "system-audio"
    static let system = AudioSource(id: systemID, name: "Todo el audio del Mac")
    let id: String
    let name: String

    static func runningApps() -> [AudioSource] {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> AudioSource? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, let name = app.localizedName else { return nil }
            return AudioSource(id: id, name: name)
        }
        let unique = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return unique.values.sorted {
            let firstIsZoom = $0.id == "us.zoom.xos"
            let secondIsZoom = $1.id == "us.zoom.xos"
            if firstIsZoom != secondIsZoom { return firstIsZoom }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

/// API keys in the Keychain: Google (answers and backup transcription) and Deepgram (main transcription).
@MainActor
enum StoredKey: String {
    case gemini, deepgram

    private var identity: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.connection.inglesenvivo",
            kSecAttrAccount as String: rawValue
        ]
    }

    /// Checks for the key without reading it, so opening the app never triggers a Keychain prompt.
    func exists() throws -> Bool {
        var query = identity
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnAttributes as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw AssistantError.keychain(status) }
        return true
    }

    func read() throws -> String? {
        var query = identity
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw AssistantError.keychain(status) }
        return (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    func save(_ key: String) throws {
        let data = Data(key.utf8)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(identity as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = identity
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AssistantError.keychain(status) }
    }

    func remove() throws {
        let status = SecItemDelete(identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AssistantError.keychain(status)
        }
    }
}

/// How long the last answer took, measured from the end of the question when the app heard it end.
struct Timing: Equatable {
    var fromSpeech: Bool
    var transcript: Duration?
    var firstWords: Duration?
    var complete: Duration?
    /// The silence the app waited for in case the question went on. Part of `firstWords`.
    var waited: Duration? = nil
    var local = false
    var contextCharacters = 0
}

@MainActor
final class AssistantModel: ObservableObject {
    enum Phase { case idle, connecting, listening, stopping }
    static let sampleQuestion = "Tell me about a software project you worked on and what you learned."
    static let sampleSuggestion = Suggestion(
        question: sampleQuestion,
        translation: "Cuéntame sobre un proyecto de software en el que trabajaste y qué aprendiste.",
        answer: "I worked on a small web app with my classmates. I helped build the login page and test the app. I learned how to explain my ideas clearly and ask for help when I needed it."
    )

    @Published var phase = Phase.idle
    @Published var status = "En espera"
    @Published var error: String?
    @Published var sources: [AudioSource] = []
    @Published var sourceID: String {
        didSet { UserDefaults.standard.set(sourceID, forKey: "audio-source") }
    }
    /// Microphone for «Seguir mi voz», by CoreAudio UID. Empty means the system default.
    @Published var microphoneUID: String {
        didSet { UserDefaults.standard.set(microphoneUID, forKey: "microphone-uid") }
    }
    /// Loudness of the other person's audio while listening, 0 to 1.
    @Published var inputLevel: Double = 0
    /// Names and words the transcriber should expect, typed by the user (interviewers, places).
    @Published var extraVocabulary: String {
        didSet { UserDefaults.standard.set(extraVocabulary, forKey: "extra-vocabulary"); rebuildMemory() }
    }
    @Published var profile: String {
        didSet { UserDefaults.standard.set(profile, forKey: "assistant-profile"); rebuildMemory() }
    }
    @Published var interviewNotes: String {
        didSet { UserDefaults.standard.set(interviewNotes, forKey: "interview-notes"); rebuildMemory() }
    }
    @Published private(set) var memory: ProfileMemory?
    private var indexing: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var translations: [String: String] = [:]
    @Published var hasKey = false
    @Published var hasDeepgramKey = false
    /// Which service transcribes right now, while listening.
    @Published private(set) var transcriptionProvider: TranscriptionProvider?
    /// Something worth knowing that does not stop the session, such as Deepgram falling back to Google.
    @Published var notice: String?
    @Published var liveTranscript = ""
    @Published private(set) var suggestion: Suggestion?
    @Published private(set) var questionExpired = false
    @Published var questionDisplay: QuestionDisplay {
        didSet {
            questionDisplay.save(to: .standard)
            restartQuestionTimer()
        }
    }
    private var questionTimer: Task<Void, Never>?
    @Published var demonstration = false
    @Published var isThinking = false
    @Published var timing: Timing?
    @Published var showingSettings = false
    @Published var previewingOverlay = false
    @Published var reconnecting = false

    @Published var overlayEnabled: Bool {
        didSet { UserDefaults.standard.set(overlayEnabled, forKey: "overlay-enabled") }
    }
    @Published var hideFromCapture: Bool {
        didSet { UserDefaults.standard.set(hideFromCapture, forKey: "hide-from-capture") }
    }
    @Published var overlayWidth: Double {
        didSet { UserDefaults.standard.set(overlayWidth, forKey: "overlay-width") }
    }
    @Published var overlayFontSize: Double {
        didSet { UserDefaults.standard.set(overlayFontSize, forKey: "overlay-font-size") }
    }
    /// Height of the text area under the camera. The white line at the bottom changes it, as in Textream.
    @Published var overlayTextHeight: Double {
        didSet { UserDefaults.standard.set(overlayTextHeight, forKey: "overlay-text-height") }
    }
    /// Horizontal offset from the center while the text hangs from the top edge.
    @Published var overlayDockOffset: Double {
        didSet { UserDefaults.standard.set(overlayDockOffset, forKey: "overlay-dock-offset") }
    }
    /// Top center of the text when it was dragged away from the top edge; nil when it sits under the camera.
    @Published var overlayFloatingTop: CGPoint? {
        didSet {
            if let point = overlayFloatingTop {
                UserDefaults.standard.set([Double(point.x), Double(point.y)], forKey: "overlay-floating-top")
            } else {
                UserDefaults.standard.removeObject(forKey: "overlay-floating-top")
            }
        }
    }
    /// Shows one phrase at a time and moves on as the microphone hears the user read it.
    @Published var voiceFollow: Bool {
        didSet { UserDefaults.standard.set(voiceFollow, forKey: "voice-follow") }
    }
    @Published var adaptivePauses: Bool {
        didSet { UserDefaults.standard.set(adaptivePauses, forKey: "adaptive-pauses") }
    }
    @Published var fastAnswers: Bool {
        didSet { UserDefaults.standard.set(fastAnswers, forKey: "fast-answers") }
    }
    /// Default silence before answering when the ending is uncertain.
    @Published var pauseTolerance: Double {
        didSet { UserDefaults.standard.set(pauseTolerance, forKey: "pause-tolerance") }
    }
    static let pauseToleranceRange = 0.5...4.0

    var canRegenerate: Bool { suggestion != nil && !demonstration && hasKey && !isThinking }
    var hasSource: Bool { sourceID == AudioSource.systemID || sources.contains(where: { $0.id == sourceID }) }
    var overlayVisible: Bool {
        overlayEnabled && (phase != .idle || isThinking || previewingOverlay || showingSettings)
    }

    let overlay = CameraOverlay()
    let follower = SpeechFollower()
    private var subscriptions: Set<AnyCancellable> = []
    private var followedAnswer = Int.min

    private var transcriber: LiveTranscriber?
    private var sessionTask: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?
    private var cachedKey: String?
    private var cachedDeepgramKey: String?
    private var key: String?

    private var generations: [Int: Task<Void, Never>] = [:]
    private var turns: [Int: Turn] = [:]
    private var lastQuestionID: Int?
    private var lastTurnID = 0
    private var shownTurnID = 0
    private var assembler = QuestionAssembler(tolerance: .seconds(2), fast: true)
    private var finishTask: Task<Void, Never>?
    private var recentSpeech = ""
    /// The last answers shown in this call, oldest first. Gemini sees them so it does not tell the same
    /// story twice and can follow "tell us more about that".
    private var givenAnswers: [String] = []
    private var rememberedTurnID = 0

    private struct Turn {
        let id: Int
        let text: String
        let preceding: String
        let alternate: Bool
        /// Deepgram's speaker number for this question, when it can tell voices apart.
        let speaker: Int?
        /// Snapshot of the answers already shown when the question arrived.
        let previous: [String]
        /// When the speaker went quiet, if the app heard it. Otherwise timing starts at `transcribed`.
        let spoken: ContinuousClock.Instant?
        let transcribed: ContinuousClock.Instant
        let waited: Duration?
        var contextCharacters = 0
        var local = false
    }

    init() {
        let defaults = UserDefaults.standard
        questionDisplay = QuestionDisplay(defaults: defaults)
        fastAnswers = defaults.object(forKey: "fast-answers") as? Bool ?? true
        adaptivePauses = defaults.object(forKey: "adaptive-pauses") as? Bool ?? true
        profile = defaults.string(forKey: "assistant-profile") ?? ""
        interviewNotes = defaults.string(forKey: "interview-notes") ?? ""
        sourceID = defaults.string(forKey: "audio-source") ?? "us.zoom.xos"
        microphoneUID = defaults.string(forKey: "microphone-uid") ?? ""
        extraVocabulary = defaults.string(forKey: "extra-vocabulary") ?? ""
        overlayEnabled = defaults.object(forKey: "overlay-enabled") as? Bool ?? true
        hideFromCapture = defaults.object(forKey: "hide-from-capture") as? Bool ?? true
        overlayWidth = defaults.object(forKey: "overlay-width") as? Double ?? 560
        overlayFontSize = defaults.object(forKey: "overlay-font-size") as? Double ?? 20
        overlayTextHeight = defaults.object(forKey: "overlay-text-height") as? Double ?? 100
        defaults.removeObject(forKey: "overlay-max-height")
        overlayDockOffset = defaults.double(forKey: "overlay-dock-offset")
        overlayFloatingTop = (defaults.array(forKey: "overlay-floating-top") as? [Double])
            .flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
        voiceFollow = defaults.bool(forKey: "voice-follow")
        let range = Self.pauseToleranceRange
        pauseTolerance = (defaults.object(forKey: "pause-tolerance") as? Double)
            .map { min(max($0, range.lowerBound), range.upperBound) } ?? 2
        rebuildMemory(immediate: true)
        refreshSources()
        updateKeyStatus()
        overlay.bind(to: self)
        // objectWillChange fires before the change lands; the follower catches up on the next turn.
        objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.syncFollower() } }
            .store(in: &subscriptions)
    }

    /// Debounce edits and do all parsing off the main thread. A stale index is never
    /// published over a more recent edit, even when importing a long profile.
    private func rebuildMemory(immediate: Bool = false) {
        indexing?.cancel()
        memory = nil
        translations.removeAll()
        let markdown = profile, notes = interviewNotes, extra = extraVocabulary
        indexing = Task { [weak self] in
            if !immediate {
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            }
            let worker = Task.detached(priority: .userInitiated) {
                ProfileMemory(markdown: markdown, notes: notes, extraVocabulary: extra)
            }
            let built = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            self?.memory = built
        }
    }

    func refreshSources() {
        sources = AudioSource.runningApps()
        if !hasSource, let zoom = sources.first(where: { $0.id == "us.zoom.xos" }) {
            sourceID = zoom.id
        }
    }

    func updateKeyStatus() {
        do {
            hasKey = try cachedKey != nil || StoredKey.gemini.exists()
            hasDeepgramKey = try cachedDeepgramKey != nil || StoredKey.deepgram.exists()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func saveDeepgramKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try StoredKey.deepgram.save(trimmed)
        cachedDeepgramKey = nil
        updateKeyStatus()
    }

    func removeDeepgramKey() throws {
        try StoredKey.deepgram.remove()
        cachedDeepgramKey = nil
        updateKeyStatus()
    }

    /// Checks the Google key with a request that uses no tokens.
    func testGoogleKey() async -> String {
        do {
            guard let key = try storedKey() else { return "No hay clave de Google guardada." }
            try await Gemini.warmUp(key: key)
            return "Funciona ✓"
        } catch {
            return error.localizedDescription
        }
    }

    /// Opens a Deepgram connection and closes it right away. No audio is sent, so nothing is charged.
    func testDeepgramKey() async -> String {
        do {
            guard let key = try storedDeepgramKey() else { return "No hay clave de Deepgram guardada." }
            let connection = try await DeepgramConnection.open(key: key)
            connection.close()
            return "Funciona ✓"
        } catch {
            return error is URLError ? "No se pudo conectar con Deepgram. Revisa tu conexión." : error.localizedDescription
        }
    }

    func saveKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try StoredKey.gemini.save(trimmed)
        cachedKey = nil
        error = nil
        updateKeyStatus()
    }

    func removeKey() throws {
        try StoredKey.gemini.remove()
        cachedKey = nil
        error = nil
        updateKeyStatus()
    }

    /// Loads a Markdown or text file into the profile, replacing it or adding it at the end.
    func importProfile(from url: URL, replacing: Bool) throws {
        let text: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            text = utf8
        } else {
            var encoding = String.Encoding.utf8
            text = try String(contentsOf: url, usedEncoding: &encoding)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantError.emptyProfile }
        let current = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        profile = replacing || current.isEmpty ? trimmed : current + "\n\n" + trimmed
    }

    func start() {
        guard phase == .idle, let memory else { return }
        error = nil
        do {
            guard let key = try storedKey() else {
                error = "Añade tu clave de Google AI Studio en Configuración."
                return
            }
            guard hasSource else { throw AssistantError.missingSource }
            try AudioCapture.checkPermission()
            resetConversation()
            previewingOverlay = false
            notice = nil
            transcriptionProvider = nil
            self.key = key
            let deepgram = try? storedDeepgramKey()
            phase = .connecting
            status = deepgram == nil ? "Conectando con Gemini Live…" : "Conectando con Nova-3…"

            let capture = AudioCapture { [weak self] level in
                Task { @MainActor in self?.inputLevel = Double(level) }
            }
            let vocabulary = memory.vocabulary
            let keys = TranscriptionKeys(deepgram: deepgram, gemini: key)
            let transcriber = LiveTranscriber(keys: keys, capture: capture, vocabulary: vocabulary) { [weak self] event in
                self?.handle(event)
            }
            self.transcriber = transcriber
            let source = sourceID
            sessionTask = Task { await listen(transcriber, source: source) }
            warmTask = Task { await keepWarm(key: key) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() {
        guard phase == .listening || phase == .connecting else { return }
        phase = .stopping
        status = "Deteniendo…"
        cancelGenerations()
        sessionTask?.cancel()
        let transcriber = self.transcriber
        Task { await transcriber?.stop() }
    }

    /// Closing the window ends the session and takes the text off the screen.
    func windowClosed() {
        stop()
        previewingOverlay = false
        questionTimer?.cancel()
    }

    /// Streaming adds to an existing answer. Only a new turn or its first actual words
    /// should start a fresh countdown, including when regenerating the same question.
    private func present(_ value: Suggestion?, newTurn: Bool = true) {
        let firstWords = suggestion?.answer.isEmpty == true && value?.answer.isEmpty == false
        suggestion = value
        if newTurn || firstWords { restartQuestionTimer() }
    }

    private func restartQuestionTimer() {
        questionTimer?.cancel()
        questionTimer = nil
        questionExpired = false
        let sample = previewingOverlay && suggestion == nil && !isThinking
        guard questionDisplay.usesTimer, sample || suggestion?.answer.isEmpty == false else { return }
        let delay = Duration.seconds(questionDisplay.seconds)
        questionTimer = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.questionExpired = true
        }
    }

    /// The toolbar can display a local preview before a call, without starting the microphone.
    func setOverlayFromToolbar(_ enabled: Bool) {
        overlayEnabled = enabled
        guard phase == .idle else { return }
        previewingOverlay = enabled
        if suggestion == nil { restartQuestionTimer() }
    }

    func showExample() {
        guard phase == .idle, !isThinking, memory != nil else { return }
        resetConversation()
        error = nil
        previewingOverlay = true
        do {
            if let key = try storedKey() {
                self.key = key
                ask(Self.sampleQuestion, preceding: "", spoken: nil)
            } else {
                demonstration = true
                present(Self.sampleSuggestion)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Shows the sample answer under the camera without calling Gemini.
    func previewOverlay() {
        guard phase == .idle, !isThinking else { return }
        resetConversation()
        previewingOverlay = true
        demonstration = true
        present(Self.sampleSuggestion)
    }

    func regenerate() {
        guard canRegenerate, let question = suggestion?.question else { return }
        do {
            guard let key = try storedKey() else { return }
            self.key = key
            ask(question, preceding: recentSpeech, alternate: true, spoken: nil)
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Listening

    private func listen(_ transcriber: LiveTranscriber, source: String) async {
        do {
            try await transcriber.start(bundleID: source)
            try Task.checkCancellation()
            phase = .listening
            status = listeningStatus
            try await transcriber.run()
        } catch {
            if !Task.isCancelled && !(error is CancellationError) { report(error) }
        }
        await transcriber.stop()
        warmTask?.cancel()
        warmTask = nil
        self.transcriber = nil
        sessionTask = nil
        finishTask?.cancel()
        finishTask = nil
        assembler = QuestionAssembler(tolerance: .seconds(pauseTolerance), adaptive: adaptivePauses, fast: fastAnswers)
        liveTranscript = ""
        reconnecting = false
        inputLevel = 0
        transcriptionProvider = nil
        phase = .idle
        status = "En espera"
    }

    private func handle(_ event: LiveTranscriber.Event) {
        switch event {
        case let .content(content):
            accept(content)
        case .speechStarted:
            assembler.speaking(at: .now)
            scheduleFinish()
        case let .paused(instant), let .speechEnded(instant):
            assembler.quiet(since: instant)
            scheduleFinish()
        case .reconnecting:
            reconnecting = true
            if phase == .listening { status = "Reconectando… el audio queda en espera" }
        case .reconnected:
            reconnecting = false
            if phase == .listening { status = listeningStatus }
        case let .provider(provider):
            transcriptionProvider = provider
            if phase == .listening, !reconnecting { status = listeningStatus }
        case let .notice(text):
            notice = text
        case let .failed(error):
            guard phase == .listening || phase == .connecting else { return }
            report(error)
            stop()
        }
    }

    private var listeningStatus: String {
        switch transcriptionProvider {
        case .deepgram: "Escuchando · transcribe Deepgram"
        case .gemini: hasDeepgramKey ? "Escuchando · transcribe Google (respaldo)" : "Escuchando · transcribe Google"
        case nil: "Escuchando"
        }
    }

    private func report(_ error: Error) {
        if let captureError = error as? SCStreamError {
            self.error = captureError.code == .userDeclined
                ? AssistantError.permission.localizedDescription
                : "macOS interrumpió la captura de audio. Reabre la aplicación de la reunión y vuelve a iniciar la escucha."
        } else if let error = error as? AssistantError {
            self.error = error.localizedDescription
        } else {
            self.error = AssistantError.connection.localizedDescription
        }
    }

    private func accept(_ content: LiveEvent.Content) {
        guard phase == .listening else { return }
        let now = ContinuousClock.now
        if let partial = content.interimInputTranscription?.text {
            assembler.heard(partial, final: false, speaker: content.speaker, preceding: recentSpeech, at: now)
        }
        if let text = content.inputTranscription?.text {
            assembler.heard(text, final: true, speaker: content.speaker, preceding: recentSpeech, at: now)
        }
        if liveTranscript != assembler.text { liveTranscript = assembler.text }
        if assembler.revisingPrevious { retractLastQuestion() }
        scheduleFinish()
    }

    /// A date or place arrived just after the previous deadline. Stop the outdated
    /// stream as soon as that continuation is confirmed, before the next silence.
    private func retractLastQuestion() {
        guard let id = lastQuestionID else { return }
        lastQuestionID = nil
        generations[id]?.cancel()
        turns[id] = nil
        if rememberedTurnID == id { _ = givenAnswers.popLast() }
        if shownTurnID == id {
            present(nil)
            timing = nil
        }
    }

    private func scheduleFinish() {
        finishTask?.cancel()
        finishTask = nil
        guard phase == .listening, let deadline = assembler.deadline else { return }
        finishTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.finishQuestion()
        }
    }

    /// Only a settled question triggers generation. Short pauses and revisions of the
    /// transcript stay local instead of requesting an answer for every fragment.
    private func finishQuestion() {
        finishTask = nil
        guard phase == .listening else { return }
        let now = ContinuousClock.now
        guard let question = assembler.finish(at: now) else {
            scheduleFinish()
            return
        }
        liveTranscript = ""
        if question.revisesPrevious { retractLastQuestion() }
        let line = question.speaker.map { "Speaker \($0 + 1): \(question.text)" } ?? question.text
        recentSpeech = String([question.preceding, line].filter { !$0.isEmpty }.joined(separator: "\n").suffix(900))
        lastQuestionID = ask(question.text, preceding: question.preceding, speaker: question.speaker,
                             spoken: question.ended, transcribed: question.transcribed,
                             waited: question.ended.map { $0.duration(to: now) })
    }

    // MARK: - Answers

    @discardableResult
    private func ask(_ text: String, preceding: String, alternate: Bool = false, speaker: Int? = nil,
                     spoken: ContinuousClock.Instant?, transcribed: ContinuousClock.Instant = .now,
                     waited: Duration? = nil) -> Int {
        lastTurnID += 1
        let id = lastTurnID
        guard let key else { return id }
        turns[id] = Turn(id: id, text: text, preceding: preceding, alternate: alternate, speaker: speaker,
                         previous: givenAnswers, spoken: spoken, transcribed: transcribed, waited: waited)
        generations[id] = Task { [weak self] in await self?.generate(id, key: key) }
        refreshThinking()
        return id
    }

    /// Streams one answer. The newest question that deserves an answer owns the screen; older
    /// requests stop as soon as a newer one starts answering.
    private func generate(_ id: Int, key: String) async {
        defer { finish(id) }
        guard var turn = turns[id], let memory, !Task.isCancelled else { return }
        if !turn.alternate, let saved = memory.match(turn.text) {
            turn.local = true
            turns[id] = turn
            let translation = translations[turn.text] ?? saved.translation
            let reply = Reply(decision: .answer, translation: translation, answer: saved.answer, isComplete: true)
            if show(reply, turnID: id), translation.isEmpty {
                translateLegacyQuestion(turn.text, id: id, key: key)
            }
            return
        }
        let facts = memory.context(for: turn.text, preceding: turn.preceding)
        turn.contextCharacters = facts.count
        turns[id] = turn
        do {
            let replies = Gemini(key: key).reply(to: turn.text, preceding: turn.preceding, profile: facts,
                                                 alternate: turn.alternate, speaker: turn.speaker, previous: turn.previous)
            for try await reply in replies {
                guard !Task.isCancelled else { return }
                guard reply.decision == .answer else { continue }
                guard show(reply, turnID: id) else { return }
            }
            if id == lastTurnID { error = nil }
        } catch {
            guard !Task.isCancelled, id == lastTurnID else { return }
            self.error = error is URLError
                ? "No se pudo consultar Gemini. Revisa tu conexión e inténtalo de nuevo."
                : error.localizedDescription
        }
    }

    /// Older Markdown profiles have only English. Never hold up the saved answer
    /// while translating the question, and never overwrite a newer suggestion.
    private func translateLegacyQuestion(_ text: String, id: Int, key: String) {
        guard questionDisplay.window != .hidden || (overlayEnabled && questionDisplay.overlay != .hidden) else { return }
        translationTask = Task { [weak self] in
            guard let translation = try? await Gemini(key: key).translate(question: text),
                  !Task.isCancelled, let self, shownTurnID == id,
                  var current = suggestion, current.question == text else { return }
            translations[text] = translation
            current.translation = translation
            present(current, newTurn: false)
        }
    }

    @discardableResult
    private func show(_ reply: Reply, turnID id: Int) -> Bool {
        guard id >= shownTurnID, let turn = turns[id] else { return false }
        let origin = turn.spoken ?? turn.transcribed
        let newTurn = id > shownTurnID
        if newTurn {
            translationTask?.cancel()
            shownTurnID = id
            error = nil
            for (other, task) in generations where other < id { task.cancel() }
            demonstration = false
            timing = Timing(fromSpeech: turn.spoken != nil,
                            transcript: turn.spoken.map { max($0.duration(to: turn.transcribed), .zero) },
                            waited: turn.waited, local: turn.local, contextCharacters: turn.contextCharacters)
        }
        present(Suggestion(question: turn.text, translation: reply.translation, answer: reply.answer), newTurn: newTurn)
        let now = ContinuousClock.now
        if timing?.firstWords == nil, !reply.answer.isEmpty { timing?.firstWords = origin.duration(to: now) }
        if reply.isComplete {
            timing?.complete = origin.duration(to: now)
            remember(reply.answer, turnID: id)
        }
        return true
    }

    private func remember(_ answer: String, turnID id: Int) {
        guard id > rememberedTurnID, !demonstration, !answer.isEmpty else { return }
        rememberedTurnID = id
        givenAnswers = Array((givenAnswers + [answer]).suffix(3))
    }

    private func finish(_ id: Int) {
        generations[id] = nil
        turns[id] = nil
        refreshThinking()
    }

    private func refreshThinking() {
        let thinking = !generations.isEmpty
        if isThinking != thinking { isThinking = thinking }
    }

    /// Refreshes the HTTPS connection while listening so the next answer starts on a warm connection.
    private func keepWarm(key: String) async {
        var first = true
        while !Task.isCancelled {
            do {
                try await Gemini.warmUp(key: key)
            } catch AssistantError.http(let code) where first && code < 500 {
                self.error = AssistantError.http(code).localizedDescription
            } catch {}
            first = false
            try? await Task.sleep(for: .seconds(45))
        }
    }

    private func cancelGenerations() {
        translationTask?.cancel()
        translations.removeAll()
        generations.values.forEach { $0.cancel() }
        generations.removeAll()
        turns.removeAll()
        lastQuestionID = nil
        shownTurnID = lastTurnID
        isThinking = false
    }

    private func resetConversation() {
        cancelGenerations()
        finishTask?.cancel()
        finishTask = nil
        assembler = QuestionAssembler(tolerance: .seconds(pauseTolerance), adaptive: adaptivePauses, fast: fastAnswers)
        recentSpeech = ""
        givenAnswers = []
        liveTranscript = ""
        present(nil)
        demonstration = false
        timing = nil
    }

    /// Keeps the microphone follower on the answer that is on screen, only while voice mode is on.
    private func syncFollower() {
        guard voiceFollow, overlayVisible, let answer = suggestion?.answer, !answer.isEmpty else {
            follower.stop()
            return
        }
        let identity = demonstration ? -1 : shownTurnID
        if follower.deviceUID != microphoneUID { follower.deviceUID = microphoneUID }
        follower.load(answer, isNew: identity != followedAnswer)
        followedAnswer = identity
        follower.start()
    }

    private func storedDeepgramKey() throws -> String? {
        if let cachedDeepgramKey { return cachedDeepgramKey }
        cachedDeepgramKey = try StoredKey.deepgram.read()
        return cachedDeepgramKey
    }

    private func storedKey() throws -> String? {
        if let cachedKey { return cachedKey }
        cachedKey = try StoredKey.gemini.read()
        return cachedKey
    }
}
