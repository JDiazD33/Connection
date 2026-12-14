import Foundation

/// A transcription boundary settles words. It does not necessarily end the speaker's question.
struct QuestionAssembler {
    typealias Instant = ContinuousClock.Instant

    struct Question: Equatable {
        var text: String
        let preceding: String
        var speaker: Int?
        var transcribed: Instant
        var ended: Instant?
        var revisesPrevious = false
    }

    let tolerance: Duration
    let adaptive: Bool
    let fast: Bool
    static let fastDelay = Duration.milliseconds(750)
    static let transcriptLag = Duration.milliseconds(700)
    static let finalGrace = Duration.seconds(1)

    private var settled: Question?
    private var provisional: Question?
    private var previous: (question: Question, closed: Instant)?
    private var quietSince: Instant?
    private var resumedAt: Instant?
    private var wordsAt: Instant?

    init(tolerance: Duration, adaptive: Bool = true, fast: Bool = false) {
        self.tolerance = tolerance
        self.adaptive = adaptive
        self.fast = fast
    }

    private var current: Question? { provisional ?? settled }
    var text: String { current?.text ?? "" }
    var revisingPrevious: Bool { settled?.revisesPrevious == true }

    mutating func speaking(at now: Instant) {
        quietSince = nil
        resumedAt = now
    }

    mutating func quiet(since instant: Instant) {
        quietSince = instant
    }

    /// Provisional results replace each other. A final result replaces the provisional text
    /// and is added to the settled prefix only once.
    mutating func heard(_ fragment: String, final: Bool, speaker: Int?, preceding: String, at now: Instant) {
        let input = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
        let incomingWords = EnglishSpeech.words(input)
        guard !incomingWords.isEmpty else { return }
        let speaker = speaker ?? provisional?.speaker
        var next = Question(text: input, preceding: preceding, speaker: speaker, transcribed: now)
        if var prefix = settled {
            let sameVoice = speaker == nil || prefix.speaker == nil || speaker == prefix.speaker
            prefix.text = sameVoice ? EnglishSpeech.joining(prefix.text, input) : prefix.text + " " + input
            prefix.speaker = prefix.speaker ?? speaker
            prefix.transcribed = now
            next = prefix
        } else if let previous, speaker == nil || previous.question.speaker == nil || speaker == previous.question.speaker {
            let prior = previous.question
            // A late final can echo a provisional result already used after the grace period.
            let priorWords = EnglishSpeech.words(prior.text)
            if now - previous.closed <= .seconds(2),
               incomingWords == priorWords || (resumedAt == nil && priorWords.suffix(incomingWords.count).elementsEqual(incomingWords)) {
                if final { provisional = nil }
                return
            }
            if adaptive, (resumedAt ?? now) - previous.closed <= .seconds(2),
               now - previous.closed <= .seconds(6), EnglishSpeech.extendsQuestion(input, after: prior.text) {
                let joined = EnglishSpeech.joining(prior.text, input)
                guard joined != prior.text else { return }
                next = Question(text: joined, preceding: prior.preceding, speaker: prior.speaker ?? speaker,
                                transcribed: now, revisesPrevious: true)
            }
        }
        if next.text != current?.text { wordsAt = now }
        if final {
            settled = next
            provisional = nil
            previous = nil
        } else {
            provisional = next
        }
    }

    var deadline: Instant? {
        guard let current, let wordsAt else { return nil }
        // In continuous noise, use transcript stability. Returning speech must also move
        // that fallback forward, even before the first new words reach the transcriber.
        let anchor = quietSince ?? (max(wordsAt, resumedAt ?? wordsAt) + Self.transcriptLag)
        let wait: Duration
        if !adaptive {
            wait = tolerance
        } else if fast, provisional == nil, EnglishSpeech.hasClearEnding(current.text) {
            wait = min(tolerance, Self.fastDelay)
        } else {
            wait = EnglishSpeech.ending(of: current.text).silence(minimum: tolerance)
        }
        let grace = provisional == nil ? Duration.zero : Self.finalGrace
        return max(anchor + wait, wordsAt) + grace
    }

    mutating func finish(at now: Instant) -> Question? {
        guard let deadline, now >= deadline, var finished = current else { return nil }
        finished.ended = quietSince
        previous = (finished, now)
        settled = nil
        provisional = nil
        quietSince = nil
        resumedAt = nil
        wordsAt = nil
        return finished
    }
}
