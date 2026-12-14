import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
enum Launcher {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--probar-deepgram") {
            Task {
                await Benchmark.testDeepgram()
                exit(0)
            }
            dispatchMain()
        } else if let index = arguments.firstIndex(of: "--medir") {
            let count = arguments.dropFirst(index + 1).first.flatMap { Int($0) } ?? 3
            let path = arguments.firstIndex(of: "--perfil").flatMap { arguments.dropFirst($0 + 1).first }
            let custom = arguments.firstIndex(of: "--preguntas").flatMap { arguments.dropFirst($0 + 1).first }?
                .split(separator: "|").map { String($0) } ?? []
            Task {
                await Benchmark.measure(questions: count, profilePath: path, custom: custom, voice: arguments.contains("--con-voz"))
                exit(0)
            }
            dispatchMain()
        } else if arguments.contains("--diagnostico") {
            Task {
                await Benchmark.diagnose()
                exit(0)
            }
            dispatchMain()
        } else if let index = arguments.firstIndex(of: "--benchmark-perfil") {
            let runs = arguments.dropFirst(index + 1).first.flatMap { Int($0) } ?? 4
            Task {
                await Benchmark.compareProfiles(runs: max(1, runs))
                exit(0)
            }
            dispatchMain()
        } else if let index = arguments.firstIndex(of: "--benchmark") {
            let runs = arguments.dropFirst(index + 1).first.flatMap { Int($0) } ?? 5
            Task {
                await Benchmark.run(runs: max(1, runs))
                exit(0)
            }
            dispatchMain()
        } else {
            ConnectionApp.main()
        }
    }
}

struct ConnectionApp: App {
    @StateObject private var model = AssistantModel()
    @AppStorage("window-pinned") private var pinned = true

    var body: some Scene {
        Window("Connection", id: "assistant") {
            AssistantView(model: model, pinned: $pinned)
                .frame(minWidth: 465, minHeight: 450)
                .onDisappear { model.windowClosed() }
        }
        .defaultSize(width: 535, height: 510)
        .windowLevel(pinned ? .floating : .normal)
    }
}

private struct AssistantView: View {
    @ObservedObject var model: AssistantModel
    @Binding var pinned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
                .padding(16)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let notice = model.notice {
                        Label(notice, systemImage: "info.circle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let suggestion = model.suggestion {
                        if model.demonstration {
                            Text("Ejemplo local · respuesta de muestra")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        VStack(spacing: 0) {
                            QuestionBlock(visible: model.questionDisplay.window.isVisible(expired: model.questionExpired)) {
                                VStack(alignment: .leading, spacing: 18) {
                                    result("Pregunta en inglés", suggestion.question)
                                    if !suggestion.translation.isEmpty {
                                        result("Traducción al español", suggestion.translation)
                                    }
                                }
                                .padding(.bottom, 18)
                            }
                            result("Tu respuesta en inglés", suggestion.answer.isEmpty ? "…" : suggestion.answer, prominent: true)
                        }
                        if let timing = model.timing, let summary = timing.summary {
                            Text(summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if model.phase == .idle && !model.isThinking {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Tu respuesta aparecerá aquí").font(.headline)
                            Text(model.hasKey ? "Selecciona Zoom y activa la escucha." : "Añade tu clave de Gemini y escribe tu perfil en Configuración.")
                                .foregroundStyle(.secondary)
                            Divider().padding(.vertical, 8)
                            Label(model.overlayEnabled ? "La respuesta también se mostrará bajo la cámara." : "La respuesta se mostrará solo en esta ventana.",
                                  systemImage: "camera.viewfinder")
                            Label(pinned ? "Esta ventana se mantiene encima de las demás." : "Esta ventana se puede cubrir con otras.",
                                  systemImage: pinned ? "pin.fill" : "pin")
                        }
                        .font(.callout)
                    } else {
                        Text(model.isThinking ? "Preparando tu respuesta…" : "Esperando una pregunta en inglés…")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if model.questionDisplay.window != .hidden, !model.liveTranscript.isEmpty {
                    Text("Audio: \(model.liveTranscript)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .accessibilityLabel("Última transcripción: \(model.liveTranscript)")
                }
                HStack {
                    Button("Probar ejemplo") { model.showExample() }
                        .disabled(model.phase != .idle || model.isThinking || model.memory == nil)
                    Button("Regenerar") { model.regenerate() }
                        .disabled(!model.canRegenerate)
                    Spacer()
                    if model.isThinking {
                        ProgressView().controlSize(.small)
                        Text("Preparando respuesta…").font(.callout)
                    }
                }
            }
            .padding(14)
        }
        .background(CapturePrivacy(excluded: model.hideFromCapture))
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: Binding(get: { model.overlayEnabled }, set: model.setOverlayFromToolbar)) {
                    Label("Franja", systemImage: "camera.viewfinder")
                }
                .toggleStyle(.button)
                .labelStyle(.titleAndIcon)
                .help(model.overlayEnabled ? "Ocultar la franja bajo la cámara" : "Mostrar la respuesta bajo la cámara. No se enciende la cámara.")
                Toggle(isOn: $pinned) {
                    Label(pinned ? "Fijada" : "Fijar", systemImage: pinned ? "pin.fill" : "pin")
                }
                .toggleStyle(.button)
                .labelStyle(.titleAndIcon)
                .help(pinned ? "Dejar de mantener esta ventana encima de las demás" : "Mantener esta ventana encima de la reunión")
                Button {
                    model.showingSettings = true
                } label: {
                    Label("Configuración", systemImage: "gearshape")
                }
                .disabled(model.phase != .idle || model.isThinking)
                .help("Configurar audio, preguntas, franja, perfil y claves")
            }
        }
        .sheet(isPresented: $model.showingSettings) { SettingsView(model: model) }
        .onAppear {
            if CommandLine.arguments.contains("--preview-overlay") { model.previewOverlay() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            if model.phase == .idle { model.refreshSources() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            if model.phase == .idle { model.refreshSources() }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SourcePicker(model: model, title: "Audio de")

                if model.phase == .idle {
                    Button("Iniciar escucha") { model.start() }
                        .disabled(model.memory == nil)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Detener escucha") { model.stop() }
                        .disabled(model.phase == .stopping)
                }
            }
            HStack(spacing: 10) {
                Label(model.status, systemImage: model.phase == .listening ? "waveform" : "circle")
                    .foregroundStyle(model.phase == .listening ? (model.reconnecting ? Color.orange : Color.green) : Color.secondary)
                if model.phase == .listening {
                    LevelMeter(level: model.inputLevel)
                        .help("Nivel del audio de la otra persona. Si no se mueve cuando habla, revisa la fuente de audio.")
                }
                if model.memory == nil {
                    ProgressView().controlSize(.small)
                    Text("Preparando perfil…")
                } else if model.phase == .listening, let memory = model.memory, memory.answerCount > 0 {
                    Label("\(memory.answerCount) en memoria", systemImage: "bolt.fill")
                        .foregroundStyle(.secondary)
                        .help("Respuestas preparadas que Connection puede mostrar desde este Mac.")
                }
            }
            .font(.caption)
        }
    }

    private func result(_ title: String, _ value: String, prominent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(value)
                .font(prominent ? .title3 : .body)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(prominent ? 12 : 0)
        .background(prominent ? Color.accentColor.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension Timing {
    var summary: String? {
        guard let firstWords else { return nil }
        let origin = fromSpeech ? "desde que terminó la pregunta" : "desde la transcripción"
        var parts = [local ? "Memoria local" : "Gemini · \(contextCharacters) caracteres de perfil",
                     "primeras palabras en \(Self.seconds(firstWords)) \(origin)"]
        if let complete, !local { parts.append("completa en \(Self.seconds(complete))") }
        if let waited {
            parts.append("espera \(Self.seconds(waited))")
            if !local { parts.append("generación \(Self.seconds(max(.zero, firstWords - waited)))") }
        }
        if let transcript { parts.append("transcripción \(Self.seconds(transcript))") }
        return parts.joined(separator: " · ")
    }

    static func seconds(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return value.formatted(.number.precision(.fractionLength(2))) + " s"
    }
}

private struct SettingsView: View {
    @ObservedObject var model: AssistantModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft = SettingsDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Configuración").font(.title2.bold())
            TabView {
                apisTab.tabItem { Text("APIs") }
                profileTab.tabItem { Text("Perfil") }
                audioTab.tabItem { Text("Audio") }
                questionTab.tabItem { Text("Pregunta") }
                overlayTab.tabItem { Text("Bajo la cámara") }
            }
            HStack {
                Spacer()
                Button("Listo") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 560)
        .background(CapturePrivacy(excluded: model.hideFromCapture))
        .confirmationDialog("Ya tienes un perfil. ¿Qué hago con el archivo?", isPresented: $draft.askingImportMode,
                            presenting: draft.pendingImport) { url in
            Button("Reemplazar el perfil") { load(url, replacing: true) }
            Button("Añadir al final") { load(url, replacing: false) }
            Button("Cancelar", role: .cancel) {}
        }
    }

    /// Every service the app uses, what it does, and whether its key is saved.
    private var apisTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Transcripción en vivo").font(.headline)
                serviceRow("Deepgram Nova-3", role: "Principal", ready: model.hasDeepgramKey,
                           detail: "Transcribe a los entrevistadores y distingue quién habla.",
                           missing: "Sin clave: transcribe Google.")
                SecureField(model.hasDeepgramKey ? "Pega una clave nueva para reemplazarla" : "Pega tu clave de Deepgram",
                            text: $draft.deepgramKey)
                HStack {
                    Link("Abrir Deepgram", destination: URL(string: "https://console.deepgram.com")!)
                    Spacer()
                    if model.hasDeepgramKey {
                        Button("Probar") { test(google: false) }.disabled(draft.testing)
                        Button("Quitar") { perform { try model.removeDeepgramKey() } }
                    }
                    Button("Guardar") {
                        perform {
                            try model.saveDeepgramKey(draft.deepgramKey)
                            draft.deepgramKey = ""
                        }
                        test(google: false)
                    }
                    .disabled(draft.deepgramKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let result = draft.deepgramResult { testResult(result) }
                serviceRow("Google Gemini Transcribe Live", role: "Respaldo", ready: model.hasKey,
                           detail: "Entra sola si Deepgram falla o no hay clave de Deepgram. Usa la clave de Google.",
                           missing: "Necesita la clave de Google.")

                Divider()
                Text("Respuestas").font(.headline)
                serviceRow("Google Gemini 3.5 Flash-Lite y 3.1 Flash-Lite", role: "Con respaldo", ready: model.hasKey,
                           detail: "La memoria local resuelve las coincidencias. Gemini redacta las demás respuestas con los datos relevantes.",
                           missing: "Sin clave de Google no hay respuestas.")
                SecureField(model.hasKey ? "Pega una clave nueva para reemplazarla" : "Pega tu clave de Google AI Studio",
                            text: $draft.key)
                HStack {
                    Link("Abrir Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    Spacer()
                    if model.hasKey {
                        Button("Probar") { test(google: true) }.disabled(draft.testing)
                        Button("Quitar") { perform { try model.removeKey() } }
                    }
                    Button("Guardar") {
                        perform {
                            try model.saveKey(draft.key)
                            draft.key = ""
                        }
                        test(google: true)
                    }
                    .disabled(draft.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let result = draft.googleResult { testResult(result) }
                if let error = draft.error { Text(error).foregroundStyle(.red) }
                Text("Las claves se guardan en el Llavero de este Mac. «Probar» no envía audio ni gasta crédito.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    private func serviceRow(_ name: String, role: String, ready: Bool, detail: String, missing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ready ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).fontWeight(.medium)
                    Text(role)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                Text(ready ? detail : missing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ready ? "Clave guardada" : "Sin clave")
    }

    private func testResult(_ result: String) -> some View {
        Text(result)
            .font(.caption)
            .foregroundStyle(result.hasSuffix("✓") ? Color.green : Color.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func test(google: Bool) {
        draft.testing = true
        if google { draft.googleResult = "Probando…" } else { draft.deepgramResult = "Probando…" }
        Task {
            let result = google ? await model.testGoogleKey() : await model.testDeepgramKey()
            if google { draft.googleResult = result } else { draft.deepgramResult = result }
            draft.testing = false
        }
    }

    private var profileTab: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Apuntes de esta entrevista").font(.headline)
            TextField("Ej. Beca en Hungría, ingeniería de software, entrevista en inglés",
                      text: $model.interviewNotes, axis: .vertical)
                .lineLimit(1...3)
                .onChange(of: model.interviewNotes) { _, value in
                    if value.count > ProfileMemory.notesLimit {
                        model.interviewNotes = String(value.prefix(ProfileMemory.notesLimit))
                    }
                }
            Text("Estos apuntes tienen prioridad y se incluyen al copiar las instrucciones. Actualízalos cuando cambies de entrevista.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Importar .md…") { chooseFile() }
                Button(draft.copied ? "Copiado ✓" : "Copiar instrucciones para ChatGPT") { copyInstructions() }
                    .help("Pega las instrucciones en ChatGPT y guarda el resultado como perfil.md")
                Spacer()
            }
            TextEditor(text: $model.profile)
                .font(.body)
                .padding(5)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .accessibilityLabel("Tu perfil en Markdown")
            if let memory = model.memory {
                Label("\(memory.facts) apuntes · \(memory.answerCount) respuestas directas en memoria", systemImage: "bolt.fill")
                    .font(.callout.weight(.medium))
                Text(memory.answerCount == 0 && !model.interviewNotes.isEmpty && !model.profile.isEmpty
                     ? "Si cambiaste de entrevista, actualiza el contexto del archivo con los mismos apuntes para usar las respuestas guardadas."
                     : "El Markdown se prepara en tu Mac. Para preguntas nuevas se envían a Gemini hasta 3.200 caracteres seleccionados del perfil.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("Preparando la memoria local…", systemImage: "clock")
            }
            if let error = draft.importError { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .padding(12)
    }

    private var audioTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Voz de la otra persona").font(.headline)
                HStack {
                    SourcePicker(model: model, title: "Escuchar")
                    Spacer()
                }
                Text("La app toma el sonido directamente de esa aplicación, antes de que llegue a tus altavoces o audífonos, así que no hace falta elegir altavoces. Solo se transcribe lo que dice la otra persona: tu micrófono nunca se usa para detectar preguntas. «Todo el audio del Mac» sirve si la llamada está en el navegador u otra app, pero también tomaría música o avisos.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Pausas de quien pregunta").font(.headline)
                LabeledContent("Espera habitual") {
                    HStack {
                        Slider(value: $model.pauseTolerance, in: AssistantModel.pauseToleranceRange, step: 0.25)
                            .frame(width: 180)
                            .accessibilityValue(pauseToleranceText)
                        Text(pauseToleranceText)
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle("Adaptar la espera a lo que dice la persona", isOn: $model.adaptivePauses)
                if model.adaptivePauses {
                    Toggle("Responder en cuanto la pregunta esté clara", isOn: $model.fastAnswers)
                    if model.fastAnswers {
                        Text("Con una transcripción definitiva y un final claro, la espera baja a 0,75 s o menos.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(model.adaptivePauses
                     ? "Connection espera al menos 3,5 s si faltan detalles y 4 s si la frase queda a medias. Si la persona continúa, se unen los fragmentos."
                     : "Connection usa la espera indicada para todas las preguntas. Auméntala si la persona suele hacer pausas largas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Nombres que debe reconocer").font(.headline)
                TextField("Ej.: nombres de los entrevistadores, Hungary, Budapest", text: $model.extraVocabulary)
                Text(vocabularySummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                Text("Tu micrófono").font(.headline)
                HStack {
                    Picker("Micrófono", selection: $model.microphoneUID) {
                        Text(AudioDevices.defaultInputName().map { "Predeterminado del sistema (\($0))" } ?? "Predeterminado del sistema")
                            .tag("")
                        ForEach(draft.microphones) { device in Text(device.name).tag(device.id) }
                        if !model.microphoneUID.isEmpty, !draft.microphones.contains(where: { $0.id == model.microphoneUID }) {
                            Text("Micrófono no conectado").tag(model.microphoneUID)
                        }
                    }
                    .frame(maxWidth: 360)
                    Button {
                        draft.microphones = AudioDevices.inputs()
                    } label: {
                        Label("Actualizar micrófonos", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .help("Actualizar la lista de micrófonos")
                }
                Text("Solo se usa en el modo «Seguir mi voz», para avanzar el texto mientras lees la respuesta. Se procesa en este Mac con el reconocimiento de voz de Apple.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
        .onAppear { draft.microphones = AudioDevices.inputs() }
    }

    private var pauseToleranceText: String {
        model.pauseTolerance.formatted(.number.precision(.fractionLength(1...2))) + " s"
    }

    private var questionTab: some View {
        Form {
            Section {
                questionMode("Ventana principal", selection: $model.questionDisplay.window)
                questionMode("Bajo la cámara", selection: $model.questionDisplay.overlay)
            } header: {
                Text("Pregunta y traducción")
            } footer: {
                Text("Elige dónde ver la pregunta en inglés y su traducción. La respuesta permanece visible en ambos casos.")
            }
            Section {
                LabeledContent("Ocultar después de") {
                    HStack {
                        Text("\(model.questionDisplay.seconds) s")
                            .monospacedDigit()
                        Stepper("Segundos", value: $model.questionDisplay.seconds, in: QuestionDisplay.range, step: 5)
                            .labelsHidden()
                    }
                }
                .disabled(!model.questionDisplay.usesTimer)
            } header: {
                Text("Duración")
            } footer: {
                Text("En «Por tiempo», la cuenta empieza con las primeras palabras de cada respuesta. Puedes elegir de 5 a 60 segundos.")
            }
        }
        .formStyle(.grouped)
    }

    private func questionMode(_ title: String, selection: Binding<QuestionDisplay.Mode>) -> some View {
        Picker(title, selection: selection) {
            Text("Siempre").tag(QuestionDisplay.Mode.always)
            Text("Por tiempo").tag(QuestionDisplay.Mode.timed)
            Text("Oculta").tag(QuestionDisplay.Mode.hidden)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: .infinity)
    }

    private var overlayTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Mostrar la franja bajo la cámara", isOn: $model.overlayEnabled)
            Toggle("Seguir mi voz: mostrar una frase a la vez y avanzar mientras leo", isOn: $model.voiceFollow)
            Text("Usa el micrófono con el reconocimiento de voz de Apple, dentro de este Mac. Tu voz no se envía a Google. También se activa con el botón del micrófono en la franja, y un clic en la frase pasa a la siguiente.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Ocultar Connection al compartir pantalla", isOn: $model.hideFromCapture)
            LabeledContent("Ancho") {
                Slider(value: $model.overlayWidth, in: 360...1_000, step: 10).frame(width: 240)
            }
            LabeledContent("Alto del texto") {
                Slider(value: $model.overlayTextHeight, in: 30...600, step: 5).frame(width: 240)
            }
            LabeledContent("Tamaño de letra") {
                Slider(value: $model.overlayFontSize, in: 15...28, step: 1).frame(width: 240)
            }
            HStack {
                Button("Volver bajo la cámara") {
                    model.overlayFloatingTop = nil
                    model.overlayDockOffset = 0
                }
                Spacer()
            }
            Text("Mientras esta ventana está abierta verás una vista previa. En la franja: arrástrala para moverla, tira de la línea blanca para el alto y de los costados para el ancho.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(12)
    }

    private var vocabularySummary: String {
        let fromProfile = model.memory?.vocabulary ?? []
        let sample = fromProfile.prefix(6).joined(separator: ", ")
        return fromProfile.isEmpty
            ? "Sepáralos con comas. Ayudan a transcribir bien nombres propios, ciudades y países."
            : "Sepáralos con comas. Se usan \(fromProfile.count) términos (\(sample)…)."
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md"), .init(filenameExtension: "markdown"), .plainText, .text]
            .compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.message = "Elige tu perfil en Markdown o texto"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if model.profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            load(url, replacing: true)
        } else {
            draft.pendingImport = url
            draft.askingImportMode = true
        }
    }

    private func load(_ url: URL, replacing: Bool) {
        do {
            try model.importProfile(from: url, replacing: replacing)
            draft.importError = nil
        } catch {
            draft.importError = "No se pudo leer \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func copyInstructions() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ProfilePrompt.instructions(notes: model.interviewNotes), forType: .string)
        draft.copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            draft.copied = false
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            draft.error = nil
        } catch {
            draft.error = error.localizedDescription
        }
    }
}

@MainActor
private final class SettingsDraft: ObservableObject {
    @Published var key = ""
    @Published var error: String?
    @Published var importError: String?
    @Published var copied = false
    @Published var pendingImport: URL?
    @Published var askingImportMode = false
    @Published var microphones: [InputDevice] = []
    @Published var deepgramKey = ""
    @Published var deepgramResult: String?
    @Published var googleResult: String?
    @Published var testing = false
}

/// The app whose sound carries the other person's voice, or the whole Mac.
private struct SourcePicker: View {
    @ObservedObject var model: AssistantModel
    let title: String

    var body: some View {
        HStack {
            Picker(title, selection: $model.sourceID) {
                if !model.hasSource {
                    Text("Selecciona una app").tag(model.sourceID)
                }
                ForEach(model.sources) { source in Text(source.name).tag(source.id) }
                Divider()
                Text(AudioSource.system.name).tag(AudioSource.systemID)
            }
            .disabled(model.phase != .idle)

            Button {
                model.refreshSources()
            } label: {
                Label("Actualizar aplicaciones", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .disabled(model.phase != .idle)
            .help("Actualizar aplicaciones abiertas")
        }
    }
}

/// A small bar that shows whether the other person's audio is arriving.
private struct LevelMeter: View {
    let level: Double

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .frame(width: 46, height: 5)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(.green)
                    .frame(width: 46 * min(max(level, 0), 1), height: 5)
            }
            .animation(.linear(duration: 0.1), value: level)
            .accessibilityLabel("Nivel del audio")
            .accessibilityValue("\(Int(level * 100)) por ciento")
    }
}

/// Keeps the window that contains it out of screenshots, recordings and screen sharing.
private struct CapturePrivacy: NSViewRepresentable {
    let excluded: Bool

    func makeNSView(context: Context) -> WindowProbe { WindowProbe() }

    func updateNSView(_ view: WindowProbe, context: Context) {
        view.excluded = excluded
    }

    final class WindowProbe: NSView {
        var excluded = true {
            didSet { apply() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            window?.sharingType = excluded ? .none : .readOnly
        }
    }
}
