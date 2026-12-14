import Foundation

/// Local cues for English speech. Transcribers often insert a period or a question mark
/// at every breath, even in the middle of the sentence.
enum EnglishSpeech {
    private static let trailing: Set<String> = [
        "a", "an", "the", "your", "our", "their", "my", "his", "its", "and", "or", "but",
        "because", "if", "when", "while", "whether", "that", "which", "whose", "how", "why",
        "to", "about", "with", "without", "from", "for", "in", "on", "at", "of", "by",
        "between", "during", "through", "including", "like", "is", "are", "was", "were",
        "could", "would", "should", "can", "will", "um", "uh", "erm", "hmm"
    ]
    private static let qualifiers: Set<String> = [
        "in", "from", "at", "on", "during", "between", "since", "before", "after",
        "with", "without", "for", "about", "specifically", "especially", "particularly"
    ]
    private static let questionWords: Set<String> = [
        "what", "what's", "which", "who", "when", "where", "why", "how", "can", "could",
        "would", "will", "did", "do", "does", "have", "has", "is", "are", "tell", "describe"
    ]

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    enum Ending {
        case incomplete, open, complete

        func silence(minimum: Duration) -> Duration {
            switch self {
            case .incomplete: max(.seconds(4), minimum + .seconds(2))
            case .open: max(.milliseconds(3500), minimum + .milliseconds(1500))
            case .complete: minimum
            }
        }
    }

    static func ending(of text: String) -> Ending {
        let tokens = words(text)
        guard let first = tokens.first, let last = tokens.last else { return .complete }
        // Complete questions with a stranded preposition, e.g. "Where are you from?"
        let complete = ["where are you from", "how are you", "what do you do", "what was it like",
                        "what are you looking for", "what did you work on", "who did you work with"]
        if complete.contains(tokens.joined(separator: " ")) { return .complete }
        let tail = tokens.suffix(2).joined(separator: " ")
        if trailing.contains(last) || [",", "…", "...", "-", "—"].contains(where: text.hasSuffix)
            || ["can you", "could you", "would you", "tell me", "tell us", "i mean", "you know"]
                .contains(tail) {
            return .incomplete
        }
        if ["yourself", "family", "hobbies", "study", "studies", "strength", "strengths", "weakness",
            "weaknesses", "name", "city", "goals", "friends", "career", "improve"].contains(last)
            || ["free time", "spare time", "you learned", "five years"].contains(tail) { return .complete }
        // Short open questions often get a place, date or other constraint after a breath.
        // Give them room even if the first part already looks like a complete question.
        if ["what", "what's", "which", "tell", "describe"].contains(first), tokens.count <= 12,
           !last.allSatisfy(\.isNumber) {
            return .open
        }
        return .complete
    }

    /// Some recognizers put a period on a long multi-part question, even after a
    /// question mark in the middle. An unfinished last clause always takes priority.
    static func hasClearEnding(_ text: String) -> Bool {
        guard ending(of: text) == .complete else { return false }
        let tokens = words(text)
        guard let first = tokens.first else { return false }
        return text.contains("?") || questionWords.contains(first)
            || ["hello", "hi", "goodbye"].contains(first)
            || tokens.starts(with: ["good", "morning"])
    }

    /// Reopen a recently finished question only for a clear qualification, never for a new
    /// independent question such as "In your last job, what did you build?".
    static func extendsQuestion(_ fragment: String, after text: String) -> Bool {
        let next = words(fragment)
        guard let first = next.first, qualifiers.contains(first) || first.allSatisfy(\.isNumber),
              questionWords.isDisjoint(with: next.dropFirst()),
              let start = words(text).first else { return false }
        return questionWords.contains(start) || text.hasSuffix("?")
    }

    /// A provider can repeat the last few words, or send the whole sentence again in a final
    /// result. Compare whole words, keeping the provider's original spelling and punctuation.
    static func joining(_ text: String, _ fragment: String) -> String {
        let a = words(text)
        let b = words(fragment)
        guard !a.isEmpty, !b.isEmpty else { return text + " " + fragment }
        if a == b || (b.count >= 2 && a.suffix(b.count).elementsEqual(b)) { return text }
        if a.count >= 2 && b.starts(with: a) { return fragment }
        var suffix = fragment[...]
        for count in stride(from: min(a.count, b.count), through: 2, by: -1) {
            if a.suffix(count).elementsEqual(b.prefix(count)) {
                let parts = fragment.split { !$0.isLetter && !$0.isNumber && !"'’".contains($0) }
                guard count < parts.count else { return text }
                suffix = fragment[parts[count].startIndex...]
                break
            }
        }
        var prefix = text
        let qualification = extendsQuestion(String(suffix), after: text)
        if qualification || ending(of: text) == .incomplete {
            while let last = prefix.last, ".?…".contains(last) { prefix.removeLast() }
        }
        if qualification, let initial = suffix.first, initial.isUppercase {
            return prefix + " " + initial.lowercased() + suffix.dropFirst()
        }
        return prefix + " " + suffix
    }
}
