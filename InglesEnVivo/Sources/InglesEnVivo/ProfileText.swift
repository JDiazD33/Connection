import Foundation

/// Prepares the profile for the models: a lean copy for answers and a word list for transcription.
enum ProfileText {
    /// The profile without Markdown decoration, empty "Por completar" fields or blank lines.
    /// Same facts in fewer tokens, so Gemini starts answering sooner.
    static func compact(_ markdown: String) -> String {
        var lines: [String] = []
        for raw in markdown.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(">") || line.hasPrefix("# ") || line == "---" { continue }
            if isPlaceholder(line) { continue }
            if line.hasPrefix("### ") {
                line = "Q: " + line.dropFirst(4)
            } else if line.hasPrefix("## ") {
                line = "[" + line.dropFirst(3) + "]"
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = String(line.dropFirst(2))
            }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// Names and terms worth teaching the transcriber: places, people, projects, technologies.
    /// `extra` holds terms the user typed, such as the interviewers' names; they come first. The rest
    /// follow by how often the profile mentions them, so the most important names survive any limit.
    static func vocabulary(from markdown: String, extra: String = "") -> [String] {
        var terms: [String] = []
        func add(_ term: String) {
            let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard terms.count < 100, cleaned.count >= 2,
                  !terms.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) else { return }
            terms.append(cleaned)
        }
        extra.split(whereSeparator: { ",;\n".contains($0) }).forEach { add(String($0)) }

        var found: [String: (count: Int, order: Int)] = [:]
        func note(_ term: String) {
            let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard cleaned.count >= 2 else { return }
            let words = cleaned.split(separator: " ")
            if words.count == 1, genericWords.contains(cleaned.lowercased()) { return }
            let existing = found[cleaned]
            found[cleaned] = ((existing?.count ?? 0) + 1, existing?.order ?? found.count)
        }
        // Bold text usually marks project or place names: **Winki.**, **Help Desk.**
        for match in markdown.matches(of: /\*\*([^*\n]{2,40})\*\*/) where match.1.split(separator: " ").count <= 4 {
            note(String(match.1))
        }
        for line in compact(markdown).components(separatedBy: .newlines) where !line.hasPrefix("[") {
            let words = line.split(separator: " ").map(String.init)
            var run: [String] = []
            func flush() {
                while let last = run.last, connectors.contains(last) { run.removeLast() }
                if !run.isEmpty { note(run.joined(separator: " ")) }
                run.removeAll()
            }
            for (index, word) in words.enumerated() {
                let bare = word.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
                let sentenceStart = index == 0 || ".:!?".contains(words[index - 1].last ?? " ")
                // iOS, SwiftUI, RutaUTP, iPhone: inner capitals or digits mark a name anywhere.
                let technical = bare.dropFirst().contains(where: \.isUppercase) || bare.contains(where: \.isNumber)
                let capitalized = bare.first?.isUppercase == true
                let hasLetters = bare.contains(where: \.isLetter)
                let nameLike = hasLetters && ((capitalized && !sentenceStart) || technical) && !commonWords.contains(bare.lowercased())
                if nameLike {
                    run.append(bare)
                    if ",.;:!?)(".contains(word.last ?? " ") { flush() }
                } else if !run.isEmpty, connectors.contains(bare), index + 1 < words.count,
                          words[index + 1].first?.isUppercase == true {
                    run.append(bare)
                } else {
                    flush()
                }
            }
            flush()
        }
        found.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.value.order < $1.value.order }
            .prefix(100).forEach { add($0.key) }
        return Array(terms.prefix(100))
    }

    /// Capitalized words that name nothing in particular, so they would only take room in the list.
    private static let genericWords: Set<String> = [
        "ingeniería", "sistemas", "software", "universidad", "tecnológica", "systems", "engineering", "university",
        "beca", "face", "spring", "boot", "desk", "help", "app", "sunday", "sundays", "domingo", "domingos"
    ]

    private static let connectors: Set<String> = ["de", "del", "of"]

    private static func isPlaceholder(_ line: String) -> Bool {
        guard let range = line.range(of: "por completar", options: [.caseInsensitive, .diacriticInsensitive]) else { return false }
        var rest = line
        rest.removeSubrange(range)
        // "- Edad: Por completar" leaves only a label behind.
        let remainder = rest.split(separator: ":").dropFirst().joined().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let bare = rest.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(CharacterSet(charactersIn: "-*")))
        return bare.isEmpty || (rest.contains(":") && remainder.isEmpty)
    }

    /// Capitalized words that are not names (English and Spanish), so they are not sent as vocabulary.
    private static let commonWords: Set<String> = [
        "es", "en", "i", "i'm", "i’m", "i'd", "i’d", "i've", "i’ve", "q", "the", "a", "an", "in", "on", "at", "my", "we", "our",
        "el", "la", "los", "las", "un", "una", "mi", "mis", "y", "con", "para", "por", "que", "si",
        "trabajo", "uso", "soy", "tengo", "hablo", "estudio", "quiero", "me", "nos", "también", "tras", "cuando",
        "today", "lately", "sometimes", "since", "then", "first", "for", "if", "when", "while"
    ]
}
