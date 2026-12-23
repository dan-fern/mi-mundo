import Foundation
import MiMundoCore

/// What the parent stats say (requirements §5.2), kept apart from the layout
/// so it can be tested. Parents see percentages and counts.
enum KidStatsWords {
    // MARK: Scores

    static func mastery(_ mastery: Mastery, window: StatsWindow) -> String {
        switch mastery {
        case .strong: "Strong"
        case .gettingThere: "Getting there"
        case .needsPractice: "Needs practice"
        case .notEnough: "Not enough yet"
        case .notAsked: window == .allTime ? "Not asked yet" : "Not asked lately"
        }
    }

    /// "18 of 25 right · 2 so close".
    static func count(_ tally: StatsTally) -> String {
        let right = "\(tally.right) of \(tally.answered) right"
        return tally.soClose > 0 ? "\(right) · \(tally.soClose) so close" : right
    }

    /// "72%", or nil when there's nothing or too little to give one for.
    static func percent(_ score: StatsScore) -> String? {
        switch score.mastery {
        case .notAsked, .notEnough: nil
        case .strong, .gettingThere, .needsPractice: "\(score.tally.percent)%"
        }
    }

    static func trend(_ trend: Trend) -> String {
        let change = "from \(trend.before.percent)% to \(trend.recent.percent)%"
        return switch trend.direction {
        case .up: "Going up: \(change)"
        case .down: "Going down: \(change)"
        case .aboutTheSame: "About the same: \(change)"
        case .notEnough: "Not enough answers yet to compare"
        }
    }

    // MARK: Questions

    static func kind(_ kind: AskedAbout) -> String {
        switch kind {
        case .name: "Name"
        case .capital: "Capital"
        case .language: "Language"
        case .flag: "Flag"
        }
    }

    /// "Capital of Chad".
    static func question(_ kind: AskedAbout, country: String) -> String {
        switch kind {
        case .name: "Finding \(country)"
        case .capital: "Capital of \(country)"
        case .language: "Language of \(country)"
        case .flag: "Flag of \(country)"
        }
    }

    static func label(_ label: RoundLabel) -> String {
        switch label {
        case .knewIt: "Knew it"
        case .pickedUp(let onTry): "Picked it up on try \(onTry)"
        case .stillLearning: "Still learning"
        case .wobbly: "Wobbly"
        case .missedOnce: "Missed once"
        }
    }

    /// Whether it was still known when it came back; nil if it hasn't.
    static func stick(_ stick: Stick) -> String? {
        switch stick {
        case .notYet: nil
        case .stuck: "it stuck"
        case .slipped: "it slipped"
        }
    }

    static func outcome(_ round: QuestionRound) -> String {
        [label(round.label), stick(round.stick)].compactMap { $0 }.joined(separator: " · ")
    }

    static func mark(_ mark: TryMark) -> String {
        switch mark {
        case .right: "right"
        case .soClose: "so close"
        case .missed: "missed"
        }
    }

    /// "Tries: missed, missed, right."
    static func triesSpoken(_ tries: [TryMark]) -> String {
        "\(tries.count == 1 ? "One try" : "Tries"): " + tries.map(mark).joined(separator: ", ") + "."
    }

    static func roundSpoken(_ round: QuestionRound, today: Int32) -> String {
        "\(day(round.day, today: today)). \(triesSpoken(round.tries)) \(outcome(round))."
    }

    // MARK: Days

    static func day(_ day: Int32, today: Int32) -> String {
        switch Int(today) - Int(day) {
        case ..<0: gameDayLabel(day: day)
        case 0: "Today"
        case 1: "Yesterday"
        case let days: "\(days) days ago"
        }
    }

    static func lastAsked(_ day: Int32?, today: Int32) -> String {
        guard let day else { return "Never asked" }
        return "Last asked \(self.day(day, today: today).lowercased())"
    }

    // MARK: Mix-ups and help

    static func times(_ n: UInt32) -> String { n == 1 ? "once" : n == 2 ? "twice" : "\(n) times" }

    /// "3 times: 2 names, 1 capital".
    static func mixUp(_ mixUp: MixUp) -> String {
        let parts = [(mixUp.names, "name"), (mixUp.capitals, "capital"), (mixUp.flags, "flag")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return "\(times(mixUp.times)): ".capitalizedFirst + parts.joined(separator: ", ")
    }

    /// "2 of 10 flags", and how many older answers didn't record it.
    static func help(_ use: HelpUse, of answered: UInt32) -> String {
        let missing = answered - min(use.known, answered)
        guard use.known > 0 else { return "Not recorded" }
        let used = "\(use.used) of \(use.known)"
        return missing > 0 ? "\(used) · not recorded for \(missing)" : used
    }

    // MARK: Days played and points

    static func streak(_ streak: BoardStreak) -> String {
        "\(BoardWords.days(streak.now)) · best \(BoardWords.days(streak.best))"
    }

    static func archiveTitle(_ name: String) -> String { "Archive \(name)?" }
    static let archiveMessage = "Their scores are kept, and you can bring them back from parent home."
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
