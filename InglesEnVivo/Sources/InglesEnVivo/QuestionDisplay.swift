import Foundation

/// Each surface has its own visibility choice. Both measure time from the same first
/// words of the answer so switching between views never restarts the countdown.
struct QuestionDisplay: Equatable {
    enum Mode: String {
        case always, timed, hidden

        func isVisible(expired: Bool) -> Bool {
            self == .always || (self == .timed && !expired)
        }
    }

    var window: Mode
    var overlay: Mode
    var seconds: Int
    static let range = 5...60
    var usesTimer: Bool { window == .timed || overlay == .timed }

    init(defaults: UserDefaults) {
        window = defaults.string(forKey: "question-window").flatMap(Mode.init) ?? .timed
        overlay = defaults.string(forKey: "question-overlay").flatMap(Mode.init) ?? .timed
        let delay = defaults.integer(forKey: "question-seconds")
        seconds = Self.range.contains(delay) ? delay : 10
    }

    func save(to defaults: UserDefaults) {
        defaults.set(window.rawValue, forKey: "question-window")
        defaults.set(overlay.rawValue, forKey: "question-overlay")
        defaults.set(seconds, forKey: "question-seconds")
    }
}
