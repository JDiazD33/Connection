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

    /// What to paste into ChatGPT so it writes a profile this app can use.
    static let profileInstructions = """
        Escribe mi perfil en Markdown para una app que me ayuda a responder en inglés, al instante, durante una entrevista o conversación. La app usará este texto como la única fuente de datos sobre mí y lo envía a la IA en cada pregunta, así que debe ser concreto y corto.

        Reglas:
        - Usa solo lo que sabes de mí por nuestras conversaciones. No inventes nada.
        - Si no sabes algo, escribe "Por completar" en ese punto.
        - Frases cortas, en primera persona, con datos concretos (nombres de proyectos, tecnologías, fechas, resultados).
        - Entre 1.200 y 1.800 palabras en total.
        - Las respuestas preparadas van en inglés sencillo (nivel B1), naturales para decir en voz alta, con contracciones (I'm, I'd), de 5 a 6 frases cortas (unas 60 a 90 palabras): una respuesta directa, un ejemplo concreto de mi perfil y una frase final que lo conecte con mis metas. Usa un ejemplo distinto en cada respuesta; no repitas el mismo proyecto en todas.

        Usa exactamente esta estructura:

        # Perfil
        ## Contexto de la entrevista
        (para qué es, quiénes entrevistan y cuántos son, en qué idioma, si es en línea)
        ## Datos básicos
        (nombre, de dónde soy, edad, a qué me dedico, idiomas y nivel de inglés)
        ## Mi ciudad
        (dos o tres datos concretos de mi ciudad para poder describirla)
        ## Estudios
        ## Programación
        (lenguajes y herramientas que domino, cómo programo, qué me gusta y qué me cuesta)
        ## Proyectos
        (uno por párrafo: qué era, qué hice yo exactamente, tecnologías y resultado)
        ## Cómo trabajo en equipo
        ## Cómo soy con mis amigos
        ## Cómo soy con mi familia
        ## Personalidad
        (fortalezas, puntos a mejorar y valores)
        ## Intereses y tiempo libre
        ## Metas
        ## Respuestas preparadas
        (entre 20 y 25 preguntas, cada una con el formato "### Pregunta en inglés" y debajo mi respuesta. Incluye: saludos y charla breve (How are you?, Where are you from?, Tell us about your city); preguntas típicas de la entrevista (Tell us about yourself, Why should we choose you?, What is your biggest weakness?, Tell us about a challenge you overcame, What will you do after the program?, Do you have any questions for us?); y preguntas sobre mis proyectos, mi motivación y cómo aplicaría lo aprendido en mi ciudad)
        """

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
        didSet { UserDefaults.standard.set(extraVocabulary, forKey: "extra-vocabulary") }
    }
    @Published var profile: String {
        didSet { UserDefaults.standard.set(profile, forKey: "assistant-profile") }
    }
    @Published var hasKey = false
    @Published var hasDeepgramKey = false
    /// Which service transcribes right now, while listening.
    @Published private(set) var transcriptionProvider: TranscriptionProvider?
    /// Something worth knowing that does not stop the session, such as Deepgram falling back to Google.
    @Published var notice: String?
    /// Learned when listening starts: the free tier cannot keep the profile in a cache.
    @Published private(set) var googleFreeTier: Bool?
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
    /// The rules and profile are stored at Google for this session.
    @Published private(set) var profileCached = false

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
    /// Seconds of silence that end a question. A shorter pause to read, think or hesitate keeps the
    /// same question open, and what follows is added to it.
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
    private var profileCache: (name: String, profile: String)? {
        didSet { profileCached = profileCache != nil }
    }
    private var cacheTask: Task<Void, Never>?

    private var generations: [Int: Task<Void, Never>] = [:]
    private var turns: [Int: Turn] = [:]
    /// Answers started before the question was over. They stay hidden until the finished question
    /// confirms the words.
    private var unconfirmed: Set<Int> = []
    private var held: [Int: Reply] = [:]
    /// Early answers whose request failed before the finished question confirmed them.
    private var failedEarly: Set<Int> = []
    private var lastTurnID = 0
    private var shownTurnID = 0
    /// The question being heard. It stays open through pauses shorter than `pauseTolerance`.
    private var assembler = QuestionAssembler(tolerance: .seconds(2))
    /// Ends the question once the silence reaches the tolerance.
    private var finishTask: Task<Void, Never>?
    private var speculation: Speculation?
    private var lastSpeculation: ContinuousClock.Instant?
    private var recentSpeech = ""
    /// The last answers shown in this call, oldest first. Gemini sees them so it does not tell the same
    /// story twice and can follow "tell us more about that".
    private var givenAnswers: [String] = []
    private var rememberedTurnID = 0

    private struct Turn {
        let id: Int
        var text: String
        let preceding: String
        let alternate: Bool
        /// Deepgram's speaker number for this question, when it can tell voices apart.
        let speaker: Int?
        /// `givenAnswers` when the question arrived, so an early start and its confirmation match.
        let previous: [String]
        /// When the speaker went quiet, if the app heard it. Otherwise timing starts at `transcribed`.
        var spoken: ContinuousClock.Instant?
        var transcribed: ContinuousClock.Instant
        /// The pause tolerance the app waited before showing this answer.
        var waited: Duration? = nil
    }

    private struct Speculation {
        let turnID: Int
        let words: [String]
        let preceding: String
    }

    init() {
        let defaults = UserDefaults.standard
        questionDisplay = QuestionDisplay(defaults: defaults)
        profile = defaults.string(forKey: "assistant-profile") ?? ""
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
        refreshSources()
        updateKeyStatus()
        overlay.bind(to: self)
        // objectWillChange fires before the change lands; the follower catches up on the next turn.
        objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.syncFollower() } }
            .store(in: &subscriptions)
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
        guard phase == .idle else { return }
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
            status = "Conectando con Gemini Live…"

            let capture = AudioCapture { [weak self] level in
                Task { @MainActor in self?.inputLevel = Double(level) }
            }
            let vocabulary = ProfileText.vocabulary(from: profile, extra: extraVocabulary)
            let keys = TranscriptionKeys(deepgram: deepgram, gemini: key)
            let transcriber = LiveTranscriber(keys: keys, capture: capture, vocabulary: vocabulary) { [weak self] event in
                self?.handle(event)
            }
            self.transcriber = transcriber
            let source = sourceID
            sessionTask = Task { await listen(transcriber, source: source) }
            warmTask = Task { await keepWarm(key: key) }
            prepareCache(key: key)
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
        guard phase == .idle, !isThinking else { return }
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
        dropCache()
        self.transcriber = nil
        sessionTask = nil
        finishTask?.cancel()
        finishTask = nil
        assembler = QuestionAssembler(tolerance: .seconds(pauseTolerance))
        speculation = nil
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
            // Talking again within the tolerance: the question goes on.
            assembler.speaking()
            scheduleFinish()
        case let .paused(instant):
            assembler.quiet(since: instant)
            speculate(spokenAt: instant)
            scheduleFinish()
        case let .speechEnded(instant):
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
        if let partial = content.interimInputTranscription?.text, !partial.isEmpty {
            assembler.heard(interim: partial, speaker: content.speaker, at: now)
        }
        if let text = content.inputTranscription?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            let speaker = content.speaker ?? assembler.interimSpeaker
            assembler.heard(final: text, speaker: speaker, preceding: recentSpeech, at: now)
            // With Deepgram each line says who spoke, so Gemini can tell the interviewers apart.
            let line = speaker.map { "Speaker \($0 + 1): \(text)" } ?? text
            recentSpeech = String([recentSpeech, line].filter { !$0.isEmpty }.joined(separator: "\n").suffix(900))
            // The answer starts in the background for everything heard so far, so it is ready if the
            // question ends here.
            if let question = assembler.question {
                prepare(question.text, speaker: question.speaker, spoken: assembler.quietSince, minimumWords: 1)
            }
        }
        // Through the pauses the question keeps growing on screen instead of starting over.
        let heard = assembler.text
        if !heard.isEmpty { liveTranscript = heard }
        scheduleFinish()
    }

    /// At a short pause the question so far, provisional words included, already goes to Gemini.
    private func speculate(spokenAt instant: ContinuousClock.Instant) {
        guard phase == .listening else { return }
        // Every request counts against the per-minute limit of the free tier; one early start per
        // second covers natural pauses without spending the quota.
        if let lastSpeculation, lastSpeculation.duration(to: instant) < .milliseconds(900) { return }
        let speaker = assembler.question?.speaker ?? assembler.interimSpeaker
        if prepare(assembler.text, speaker: speaker, spoken: instant, minimumWords: 3) {
            lastSpeculation = instant
        }
    }

    /// Asks for the answer to the question so far, hidden. It shows only if the finished question
    /// says the same words, so a half-finished question is never answered on screen.
    @discardableResult
    private func prepare(_ text: String, speaker: Int?, spoken: ContinuousClock.Instant?, minimumWords: Int) -> Bool {
        guard key != nil else { return false }
        let words = Self.words(text)
        guard words.count >= minimumWords else { return false }
        let preceding = assembler.question?.preceding ?? recentSpeech
        if let previous = speculation {
            if previous.preceding == preceding, Self.sameUtterance(previous.words, words) { return false }
            cancelTurn(previous.turnID)
        }
        let id = ask(text, preceding: preceding, speaker: speaker, spoken: spoken, speculative: true)
        speculation = Speculation(turnID: id, words: words, preceding: preceding)
        return true
    }

    /// Ends the question when the silence reaches the tolerance. Any new words or speech move the
    /// moment, so this runs again after every event.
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

    /// The other person stayed quiet for the whole tolerance, so the question is complete. The answer
    /// prepared for the same words shows at once; otherwise the question is asked now.
    private func finishQuestion() {
        finishTask = nil
        guard phase == .listening else { return }
        guard let question = assembler.finish(at: .now) else {
            scheduleFinish()
            return
        }
        liveTranscript = question.text
        let waited = question.ended == nil ? nil : assembler.tolerance
        if let guess = speculation {
            speculation = nil
            if guess.preceding == question.preceding, Self.sameUtterance(guess.words, Self.words(question.text)) {
                turns[guess.turnID]?.text = question.text
                turns[guess.turnID]?.spoken = question.ended
                turns[guess.turnID]?.transcribed = question.transcribed
                turns[guess.turnID]?.waited = waited
                confirm(guess.turnID)
                return
            }
            cancelTurn(guess.turnID)
        }
        ask(question.text, preceding: question.preceding, speaker: question.speaker, spoken: question.ended,
            transcribed: question.transcribed, waited: waited)
    }

    // MARK: - Answers

    @discardableResult
    private func ask(_ text: String, preceding: String, alternate: Bool = false, speaker: Int? = nil,
                     spoken: ContinuousClock.Instant?, transcribed: ContinuousClock.Instant = .now,
                     waited: Duration? = nil, speculative: Bool = false) -> Int {
        lastTurnID += 1
        let id = lastTurnID
        guard let key else { return id }
        turns[id] = Turn(id: id, text: text, preceding: preceding, alternate: alternate, speaker: speaker,
                         previous: givenAnswers, spoken: spoken, transcribed: transcribed, waited: waited)
        if speculative { unconfirmed.insert(id) }
        generations[id] = Task { [weak self] in await self?.generate(id, key: key) }
        refreshThinking()
        return id
    }

    /// Streams one answer. The newest question that deserves an answer owns the screen; older
    /// requests stop as soon as a newer one starts answering.
    private func generate(_ id: Int, key: String) async {
        defer { finish(id) }
        var cache = profileCache?.profile == profile ? profileCache?.name : nil
        while let turn = turns[id] {
            do {
                let replies = Gemini(key: key).reply(to: turn.text, preceding: turn.preceding, profile: profile,
                                                     alternate: turn.alternate, cache: cache, speaker: turn.speaker,
                                                     previous: turn.previous)
                for try await reply in replies {
                    guard !Task.isCancelled else { return }
                    guard reply.decision == .answer else { continue }
                    if unconfirmed.contains(id) {
                        held[id] = reply
                        continue
                    }
                    guard show(reply, turnID: id) else { return }
                }
                if id == lastTurnID, !unconfirmed.contains(id) { error = nil }
                return
            } catch {
                guard !Task.isCancelled else { return }
                if cache != nil, let failure = error as? AssistantError, case let .http(code) = failure, (400...404).contains(code) {
                    // The cache expired or this key cannot use one: send the profile inline from now on.
                    profileCache = nil
                    cache = nil
                    continue
                }
                if unconfirmed.contains(id) {
                    // Nobody sees this early answer yet. If the final transcript confirms the words,
                    // confirm() asks again instead of leaving the question without an answer.
                    failedEarly.insert(id)
                    return
                }
                guard id == lastTurnID else { return }
                self.error = error is URLError
                    ? "No se pudo consultar Gemini. Revisa tu conexión e inténtalo de nuevo."
                    : error.localizedDescription
                return
            }
        }
    }

    @discardableResult
    private func show(_ reply: Reply, turnID id: Int) -> Bool {
        guard id >= shownTurnID, let turn = turns[id] else { return false }
        let origin = turn.spoken ?? turn.transcribed
        let newTurn = id > shownTurnID
        if newTurn {
            shownTurnID = id
            for (other, task) in generations where other < id { task.cancel() }
            demonstration = false
            timing = Timing(fromSpeech: turn.spoken != nil,
                            transcript: turn.spoken.map { max($0.duration(to: turn.transcribed), .zero) },
                            waited: turn.waited)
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

    private func confirm(_ id: Int) {
        unconfirmed.remove(id)
        if let reply = held.removeValue(forKey: id) { show(reply, turnID: id) }
        if failedEarly.remove(id) != nil, generations[id] == nil, turns[id] != nil, let key {
            // The early request failed while the question was unconfirmed: ask again now.
            generations[id] = Task { [weak self] in await self?.generate(id, key: key) }
        } else if generations[id] == nil {
            turns[id] = nil
        }
        refreshThinking()
    }

    private func cancelTurn(_ id: Int) {
        generations[id]?.cancel()
        generations[id] = nil
        unconfirmed.remove(id)
        failedEarly.remove(id)
        held[id] = nil
        turns[id] = nil
        refreshThinking()
    }

    private func finish(_ id: Int) {
        generations[id] = nil
        if !unconfirmed.contains(id) { turns[id] = nil }
        refreshThinking()
    }

    /// Only answers that may reach the screen count; hidden early starts do not light up the indicator.
    private func refreshThinking() {
        let thinking = generations.keys.contains { !unconfirmed.contains($0) }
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

    /// Leaves the rules and profile stored at Google for this session, so each question sends only
    /// the new speech. Short profiles are sent inline; they cost little and Gemini also reuses them.
    private func prepareCache(key: String) {
        let profile = self.profile
        let system = Gemini.systemText(profile: profile)
        guard system.count >= 8_000 else { return }
        cacheTask = Task {
            let name: String
            do {
                name = try await Gemini.createCache(key: key, system: system)
                googleFreeTier = false
            } catch AssistantError.quota {
                // "TotalCachedContentStorageTokensPerModelFreeTier … limit=0": the free tier has no cache.
                googleFreeTier = true
                return
            } catch {
                return
            }
            guard !Task.isCancelled, phase == .connecting || phase == .listening else {
                await Gemini.deleteCache(key: key, name: name)
                return
            }
            profileCache = (name, profile)
        }
    }

    private func dropCache() {
        cacheTask?.cancel()
        cacheTask = nil
        guard let profileCache, let key else { return }
        self.profileCache = nil
        Task { await Gemini.deleteCache(key: key, name: profileCache.name) }
    }

    private func cancelGenerations() {
        generations.values.forEach { $0.cancel() }
        generations.removeAll()
        turns.removeAll()
        unconfirmed.removeAll()
        failedEarly.removeAll()
        held.removeAll()
        speculation = nil
        shownTurnID = lastTurnID
        isThinking = false
    }

    private func resetConversation() {
        cancelGenerations()
        finishTask?.cancel()
        finishTask = nil
        assembler = QuestionAssembler(tolerance: .seconds(pauseTolerance))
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

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }

    /// Same words, allowing one to differ, but never a missing or extra one: a question still missing
    /// its last word must not be answered early.
    private static func sameUtterance(_ a: [String], _ b: [String]) -> Bool {
        a.count == b.count && zip(a, b).filter { $0 != $1 }.count <= 1
    }
}
