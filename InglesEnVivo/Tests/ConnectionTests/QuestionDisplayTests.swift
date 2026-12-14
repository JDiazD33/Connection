import Foundation
import Testing
@testable import Connection

struct QuestionDisplayTests {
    @Test func settingsPersistIndependently() throws {
        let name = "ConnectionTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = QuestionDisplay(defaults: defaults)
        #expect(settings.window == .timed && settings.overlay == .timed)
        #expect(settings.seconds == 10)
        settings.seconds = 15
        settings.window = .always
        settings.overlay = .hidden
        #expect(!settings.usesTimer)
        settings.save(to: defaults)
        #expect(QuestionDisplay(defaults: defaults) == settings)
        defaults.set(0, forKey: "question-seconds")
        #expect(QuestionDisplay(defaults: defaults).seconds == 10)
    }

    @Test func expirationAffectsOnlyTimedQuestions() {
        for expired in [false, true] {
            #expect(QuestionDisplay.Mode.always.isVisible(expired: expired))
            #expect(!QuestionDisplay.Mode.hidden.isVisible(expired: expired))
            #expect(QuestionDisplay.Mode.timed.isVisible(expired: expired) == !expired)
        }
    }
}
