import Foundation
import Testing
@testable import Connection

struct QuestionAssemblerTests {
    private let start = ContinuousClock.now
    private let movie = "What is your favorite movie?"

    @Test func movieWithPlaceAndYearIsOneQuestion() throws {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.quiet(since: start)
        speech.heard(movie, final: true, speaker: 0, preceding: "Hello.", at: start + .milliseconds(600))
        #expect(speech.finish(at: start + .seconds(3)) == nil)
        speech.speaking(at: start + .seconds(3))
        // The next transcript arrives after the old deadline.
        #expect(speech.finish(at: start + .seconds(4)) == nil)
        speech.heard("In the United States.", final: true, speaker: 0, preceding: "", at: start + .seconds(4))
        speech.quiet(since: start + .seconds(4))
        #expect(speech.finish(at: start + .seconds(7)) == nil)
        speech.speaking(at: start + .seconds(7))
        speech.heard("from 2011", final: false, speaker: nil, preceding: "", at: start + .milliseconds(7500))
        speech.quiet(since: start + .seconds(8))
        speech.heard("from 2012?", final: true, speaker: 0, preceding: "", at: start + .milliseconds(8500))
        let finished = speech.finish(at: start + .seconds(10))
        let question = try #require(finished)
        #expect(EnglishSpeech.words(question.text) == EnglishSpeech.words("What is your favorite movie in the United States from 2012?"))
        #expect(question.preceding == "Hello.")
        #expect(question.ended == start + .seconds(8))
        #expect(question.speaker == 0)
        #expect(speech.finish(at: start + .seconds(12)) == nil)
        #expect(speech.text.isEmpty)
    }

    @Test(arguments: ["Tell me about.", "Could you", "What is your favorite…", "Can you describe the", "I mean", "How would you, um"])
    func unfinishedSentencesGetExtraTime(_ text: String) {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.heard(text, final: true, speaker: nil, preceding: "", at: start)
        speech.quiet(since: start)
        #expect(speech.finish(at: start + .milliseconds(3900)) == nil)
        #expect(speech.finish(at: start + .seconds(4))?.text == text)
    }

    @Test(arguments: ["How are you?", "Where are you from?", "Good morning!", "How do you work in a team?"])
    func completeSentencesKeepTheBaseDelay(_ text: String) {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.quiet(since: start)
        speech.heard(text, final: true, speaker: 1, preceding: "", at: start)
        #expect(speech.deadline == start + .seconds(2))
    }

    @Test func fixedModeRespectsCustomTolerance() {
        var speech = QuestionAssembler(tolerance: .milliseconds(750), adaptive: false)
        speech.heard(movie, final: true, speaker: 0, preceding: "", at: start)
        speech.quiet(since: start)
        #expect(speech.finish(at: start + .milliseconds(749)) == nil)
        #expect(speech.finish(at: start + .milliseconds(750))?.text == movie)
        speech.heard("In the United States.", final: true, speaker: 0, preceding: movie, at: start + .seconds(1))
        #expect(speech.text == "In the United States.")
    }

    @Test func noiseFallbackStartsAgainWhenSpeechResumes() {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.heard("How are you?", final: true, speaker: nil, preceding: "", at: start)
        #expect(speech.deadline == start + .milliseconds(2700))
        speech.quiet(since: start)
        speech.speaking(at: start + .milliseconds(1900))
        #expect(speech.finish(at: start + .seconds(3)) == nil)
        #expect(speech.finish(at: start + .milliseconds(4600))?.text == "How are you?")
    }

    @Test func retainProvisionalEndingIfNoFinalArrives() {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.heard("Tell me about", final: true, speaker: nil, preceding: "", at: start)
        speech.heard("your project from 2012", final: false, speaker: nil, preceding: "", at: start)
        speech.quiet(since: start)
        #expect(speech.finish(at: start + .seconds(2)) == nil)
        #expect(speech.finish(at: start + .seconds(3))?.text == "Tell me about your project from 2012")
    }

    @Test func duplicatesAndOverlappingResultsDoNotRestartTheQuestion() {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.heard("What is your", final: true, speaker: 0, preceding: "", at: start)
        speech.heard(movie, final: true, speaker: 0, preceding: "", at: start)
        speech.heard("what is your favorite movie.", final: true, speaker: 0, preceding: "", at: start)
        #expect(speech.text == movie)
        speech.heard("favorite movie from 2012?", final: true, speaker: 0, preceding: "", at: start)
        #expect(EnglishSpeech.words(speech.text) == EnglishSpeech.words("What is your favorite movie from 2012?"))
        speech.quiet(since: start)
        let first = speech.finish(at: start + .seconds(2))
        speech.heard(first?.text ?? "", final: true, speaker: 0, preceding: "", at: start + .seconds(3))
        #expect(speech.deadline == nil)
        speech.heard(movie, final: true, speaker: 0, preceding: "", at: start + .seconds(12))
        #expect(speech.text == movie)
    }

    @Test func lateFinalDoesNotRepeatTheProvisionalEnding() {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.heard(movie, final: true, speaker: nil, preceding: "", at: start)
        speech.heard("From 2012?", final: false, speaker: nil, preceding: "", at: start)
        speech.quiet(since: start)
        let first = speech.finish(at: start + .seconds(3))
        #expect(first?.text == "What is your favorite movie from 2012?")
        speech.heard("From 2012.", final: true, speaker: nil, preceding: movie, at: start + .seconds(4))
        #expect(speech.deadline == nil)
    }

    @Test func repeatedInterimsDoNotDeferTheNoiseFallbackForever() {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.heard("How are you?", final: false, speaker: nil, preceding: "", at: start)
        let initialDeadline = speech.deadline
        speech.heard("How are you?", final: false, speaker: nil, preceding: "", at: start + .seconds(2))
        #expect(speech.deadline == initialDeadline)
        #expect(speech.finish(at: start + .milliseconds(3700))?.text == "How are you?")
    }

    @Test func lateQualificationReusesTheQuestionAndItsContext() throws {
        var speech = QuestionAssembler(tolerance: .seconds(2))
        speech.quiet(since: start)
        speech.heard(movie, final: true, speaker: nil, preceding: "Good morning", at: start)
        #expect(speech.finish(at: start + .milliseconds(3500))?.text == movie)
        speech.speaking(at: start + .seconds(5))
        speech.heard("From 2012.", final: true, speaker: nil, preceding: movie, at: start + .seconds(6))
        speech.quiet(since: start + .seconds(6))
        let finished = speech.finish(at: start + .seconds(8))
        let revision = try #require(finished)
        #expect(revision.revisesPrevious)
        #expect(revision.preceding == "Good morning")
        #expect(EnglishSpeech.words(revision.text) == EnglishSpeech.words("What is your favorite movie from 2012?"))
    }

    @Test func newQuestionDifferentVoiceAndLongSilenceStaySeparate() {
        for (text, speaker, delay) in [("In your opinion, what did they miss?", 0, 4), ("From 2012?", 1, 4), ("From 2012?", 0, 9)] {
            var speech = QuestionAssembler(tolerance: .seconds(2))
            speech.quiet(since: start)
            speech.heard(movie, final: true, speaker: 0, preceding: "", at: start)
            _ = speech.finish(at: start + .milliseconds(3500))
            speech.heard(text, final: true, speaker: speaker, preceding: movie, at: start + .seconds(delay))
            #expect(speech.text == text)
        }
    }
}
