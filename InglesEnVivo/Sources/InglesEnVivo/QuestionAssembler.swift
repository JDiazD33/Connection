import Foundation

/// Joins what the other person says into whole questions. A question ends only once they stay quiet
/// for `tolerance`: a shorter pause to read, think or hesitate keeps the question open, and the words
/// that follow are added to it instead of starting a new one.
///
/// The capture reports the silence from the audio level (`quiet(since:)` and `speaking()`). If noise
/// in the call keeps the level up, the question also ends when no new words arrive for a while.
struct QuestionAssembler {
    typealias Instant = ContinuousClock.Instant

    struct Question: Equatable {
        var text: String
        /// What was said before the question started: context for its answer.
        let preceding: String
        /// Deepgram's number for whoever started the question.
        var speaker: Int?
        /// When the last final piece arrived.
        var transcribed: Instant
        /// When the other person went quiet at the end, if the capture heard it.
        var ended: Instant?
    }

    /// Silence that ends a question.
    var tolerance: Duration
    /// Without a measured silence: how long after the words are spoken they show up in the transcript.
    static let transcriptLag = Duration.milliseconds(700)
    /// After the silence, how long to wait for the final transcript of words still provisional.
    static let finalGrace = Duration.seconds(1)

    /// The final pieces heard so far.
    private(set) var question: Question?
    /// Provisional words after the final pieces.
    private(set) var interim = ""
    private(set) var interimSpeaker: Int?
    /// When the other person went quiet; nil while they are heard.
    private(set) var quietSince: Instant?
    /// When the transcript last changed.
    private(set) var wordsAt: Instant?

    init(tolerance: Duration) {
        self.tolerance = tolerance
    }

    /// The question as heard so far, provisional words included.
    var text: String {
        [question?.text ?? "", interim].filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func speaking() {
        quietSince = nil
    }

    /// `instant` is the last moment the other person was heard.
    mutating func quiet(since instant: Instant) {
        quietSince = instant
    }

    mutating func heard(interim text: String, speaker: Int?, at now: Instant) {
        if text != interim { wordsAt = now }
        interim = text
        interimSpeaker = speaker
    }

    /// Adds a final piece. `preceding` is kept only when the piece starts a new question.
    mutating func heard(final text: String, speaker: Int?, preceding: String, at now: Instant) {
        if var current = question {
            current.text += " " + text
            current.speaker = current.speaker ?? speaker
            current.transcribed = now
            question = current
        } else {
            question = Question(text: text, preceding: preceding, speaker: speaker, transcribed: now)
        }
        interim = ""
        interimSpeaker = nil
        wordsAt = now
    }

    /// When the question may be over; nil while there is nothing to finish.
    var deadline: Instant? {
        guard question != nil else { return nil }
        var deadline: Instant
        if let quietSince {
            deadline = quietSince + tolerance
        } else if let wordsAt {
            deadline = wordsAt + tolerance + Self.transcriptLag
        } else {
            return nil
        }
        // Words still provisional may belong to the question: their final transcript gets a moment.
        if !interim.isEmpty { deadline = deadline + Self.finalGrace }
        return deadline
    }

    /// Hands over the question once the silence has lasted long enough, and starts the next one.
    /// Provisional words that never became final are dropped.
    mutating func finish(at now: Instant) -> Question? {
        guard let deadline, now >= deadline, var finished = question else { return nil }
        finished.ended = quietSince
        question = nil
        interim = ""
        interimSpeaker = nil
        return finished
    }
}
