import Foundation

/// Built once per edit. The Markdown stays on the Mac. Only the selected material
/// goes to the answer model, even when the account has no server-side cache.
struct ProfileMemory: Sendable {
    static let contextLimit = 3_200
    static let notesLimit = 600

    private struct Entry: Sendable {
        let text: String
        let keys: Set<String>
        let topics: Set<Int>
        let prepared: Bool
    }

    private var entries: [Entry] = []
    private var direct: [String: Suggestion] = [:]
    private var core = ""
    private(set) var vocabulary: [String] = []
    private(set) var facts = 0
    var answerCount: Int { direct.count }

    init(markdown: String, notes: String = "", extraVocabulary: String = "") {
        let notes = String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.notesLimit))
        if !notes.isEmpty { core = "[Current interview — priority]\n" + notes }
        let compatible = notes.isEmpty || markdown.localizedCaseInsensitiveContains(notes)
        var section = ""
        var question: String?
        var body: [String] = []
        var ambiguous = Set<String>()
        var seen = Set<String>()

        func flush(_ memory: inout Self) {
            defer { question = nil; body.removeAll(keepingCapacity: true) }
            guard !body.isEmpty else { return }
            if let question {
                let key = Self.questionKey(question)
                let translation = body.first(where: { $0.uppercased().hasPrefix("ES:") })
                    .map { $0.dropFirst(3).trimmingCharacters(in: .whitespaces) } ?? ""
                let english = body.filter { !$0.uppercased().hasPrefix("ES:") }
                let labeled = english.first?.uppercased().hasPrefix("EN:") == true
                let answer = english.map { $0.uppercased().hasPrefix("EN:") ? String($0.dropFirst(3)) : $0 }
                    .joined(separator: " ").trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty, !answer.isEmpty, !answer.lowercased().contains("por completar") else { return }
                let item = Suggestion(question: question, translation: translation, answer: answer)
                // Conflicting duplicates or new interview notes must not silently reuse a stale script.
                if let prior = memory.direct[key], prior.answer != answer {
                    ambiguous.insert(key)
                    memory.direct[key] = nil
                } else if compatible, !ambiguous.contains(key), (labeled || Self.looksEnglish(answer)),
                          answer.count <= 1_200 {
                    memory.direct[key] = item
                }
                let text = "Q: \(question)\nA: \(answer)"
                if compatible, seen.insert(text).inserted { memory.add(text, search: question, prepared: true) }
                return
            }
            let base = ["contexto de la entrevista", "datos básicos", "datos basicos", "context", "basics"].contains(section.lowercased())
            for line in body {
                let text = section.isEmpty ? line : "[\(section)] \(line)"
                guard seen.insert(text).inserted else { continue }
                memory.facts += 1
                if base, memory.core.count + text.count < 1_250 {
                    memory.core += (memory.core.isEmpty ? "" : "\n") + text
                } else {
                    memory.add(text, search: text, prepared: false)
                }
            }
        }

        for line in ProfileText.compact(markdown).components(separatedBy: "\n") {
            if Task.isCancelled { return }
            if line.hasPrefix("["), line.hasSuffix("]") {
                flush(&self)
                section = String(line.dropFirst().dropLast())
            } else if line.hasPrefix("Q: ") {
                flush(&self)
                let title = String(line.dropFirst(3))
                if section.lowercased().contains("respuestas") || title.hasSuffix("?") || title.hasSuffix(".") {
                    question = title
                } else {
                    section = title
                }
            } else if !line.isEmpty, !line.hasPrefix("```") {
                body.append(line)
            }
        }
        flush(&self)
        vocabulary = ProfileText.vocabulary(from: notes + "\n" + markdown, extra: extraVocabulary)
    }

    private mutating func add(_ text: String, search: String, prepared: Bool) {
        let keys = Self.keywords(search)
        entries.append(Entry(text: text, keys: keys, topics: Self.topics(for: keys), prepared: prepared))
    }

    /// Match punctuation, casing, polite lead-ins and equivalent hobby questions. Never discard a
    /// negation, destination, year or the second half of a multi-part question.
    func match(_ question: String) -> Suggestion? {
        guard var item = direct[Self.questionKey(question)] else { return nil }
        item.question = question
        return item
    }

    private static func questionKey(_ text: String) -> String {
        var words = EnglishSpeech.words(text)[...]
        while let first = words.first, ["so", "please", "well", "um", "uh"].contains(first) { words.removeFirst() }
        if words.starts(with: ["could", "you", "tell"]) || words.starts(with: ["can", "you", "tell"]) {
            words = words.dropFirst(2)
        }
        if words.starts(with: ["tell", "us"]) { words[words.startIndex + 1] = "me" }
        let key = words.joined(separator: " ")
        switch key {
        case "what do you like to do in your free time", "what do you do in your spare time",
             "what are your hobbies", "what do you do in your free time":
            return "what are your hobbies"
        default: return key
        }
    }

    /// Old profiles stored an English paragraph below each heading without an EN label.
    private static func looksEnglish(_ text: String) -> Bool {
        let words = Set(EnglishSpeech.words(text))
        return !words.isDisjoint(with: ["i", "my", "i'm", "i've", "we", "i'd", "it's", "the", "our"])
    }

    /// Keep the facts for all parts of a long question. Short follow-ups also see
    /// the previous topic. Prepared examples compete for only one slot.
    func context(for question: String, preceding: String = "") -> String {
        let query = Self.keywords(question)
        let previous = query.count <= 2 ? Self.keywords(String(preceding.suffix(320))) : []
        let topics = Self.topics(for: query)
        let priorTopics = Self.topics(for: previous)
        var ranked: [(Int, Int)] = []
        for (index, entry) in entries.enumerated() {
            let overlap = entry.keys.intersection(query).count
            let related = entry.topics.intersection(topics).count
            let score = overlap * 5 + related * 4 + entry.topics.intersection(priorTopics).count
                + entry.keys.intersection(previous).count
            if entry.prepared && (overlap < 2 || overlap * 2 < entry.keys.count) { continue }
            ranked.append((index, score))
        }
        ranked.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        var result = core
        var usedAnswer = false
        var included = 0
        for (index, score) in ranked {
            let entry = entries[index]
            if score == 0 && included >= 3 { break }
            if entry.prepared && usedAnswer { continue }
            let piece = String(entry.text.prefix(1_000))
            if result.count + piece.count + 1 > Self.contextLimit { continue }
            result += (result.isEmpty ? "" : "\n") + piece
            if entry.prepared { usedAnswer = true }
            included += 1
            if included == 9 { break }
        }
        return result
    }

    private static let stop: Set<String> = Set("the a an of to is are and in for with at on i it your you do did have does would could can will about us me my how what why when where which who tell please that from this".split(separator: " ").map(String.init))
    private static func keywords(_ text: String) -> Set<String> {
        Set(EnglishSpeech.words(text.folding(options: .diacriticInsensitive, locale: nil))).subtracting(stop)
    }

    /// Spanish headings and notes can be found by English questions without a remote embedding call.
    private static let subjects: [Set<String>] = [
        "family parents mother father brother sister siblings home familia padres madre padre hermanos hermana hermano",
        "hobby hobbies activities free weekend weekends sports fun interests spare enjoy leisure hobbies pasatiempos intereses tiempo libre actividades deportes",
        "study studies studying major degree education university college courses academic school carrera estudios universidad estudio educacion",
        "work job role career position hire employment company experience trabajo laboral puesto empleo empresa experiencia",
        "project projects built build developed technical programming tools technology technologies software code proyecto proyectos programacion herramientas tecnologias",
        "team teammate teammates disagreement conflict colleagues collaborate challenge difficult problem equipo colaborar desacuerdo conflicto reto problema",
        "scholarship program exchange opportunity motivation choose apply abroad country destination research beca intercambio programa motivacion destino pais extranjero",
        "future plans goals return home community city contribute impact hometown after back metas objetivos futuro comunidad ciudad regresar aportar",
        "strength strengths weakness weaknesses personality friends values improve personalidad fortalezas debilidades amigos valores mejorar",
        "yourself introduce background presentacion estudios intereses metas",
        "hungary hungarian hungria", "usa us united states america eeuu estados unidos", "china chinese", "chile chilean"
    ].map { Set($0.split(separator: " ").map(String.init)) }

    private static func topics(for keys: Set<String>) -> Set<Int> {
        Set(subjects.indices.filter { !subjects[$0].isDisjoint(with: keys) })
    }
}
