import Foundation
import MiMundoCore

/// Practice suggestions for one kid (requirements §5.1). What's due, how it's
/// grouped and what's already queued are the Rust core's
/// (`practice_suggestions` in core/src/practice.rs); this passes it the
/// kid's answers, the countries and the queue.
enum Practice {
    /// Every country a quiz can ask about, with its area and what can be
    /// asked. Looks up every flag picture, so work it out once.
    static func countries(in regions: [QuizRegion]) -> [PracticeCountry] {
        regions.flatMap { region in
            region.countries.map { country in
                PracticeCountry(id: country.meta.id, area: region.name,
                                askable: askableKinds(wanted: QuestionKind.allCases.map(\.askedAbout),
                                                      country: country.choiceCountry(withFlag: true)))
            }
        }
    }

    static func suggestions(answers: [StatsAnswer], countries: [PracticeCountry], quizzes: [QuizSet],
                            current: UUID?, today: Int32) -> [PracticeSuggestion] {
        let queue = quizzes.map { quiz in
            QueuedQuiz(id: quiz.id.uuidString, countryIds: quiz.countryIDs,
                       kinds: QuestionKind.allCases.filter(quiz.asks).map(\.askedAbout))
        }
        return practiceSuggestions(answers: answers, countries: countries, queue: queue,
                                   current: current?.uuidString, today: today)
    }

    /// The suggestion as a new quiz, for a parent to check and add: played
    /// next, and once.
    static func draft(_ suggestion: PracticeSuggestion) -> QuizDraft {
        var draft = QuizDraft()
        draft.nameAutomatically(PracticeWords.quizTitle(suggestion))
        draft.countryIDs = suggestion.missed + suggestion.rested
        draft.asksName = suggestion.kinds.contains(.name)
        draft.asksCapital = suggestion.kinds.contains(.capital)
        draft.asksLanguage = suggestion.kinds.contains(.language)
        draft.asksFlag = suggestion.kinds.contains(.flag)
        draft.playsNext = true
        draft.playsOnce = true
        return draft
    }
}

/// What the suggestions say, kept apart from the layout so it can be tested.
enum PracticeWords {
    static let title = "Practise next"
    static let nothing = "Nothing to practise right now."
    static let setUp = "Set up quiz"
    static let playNext = "Play it next"
    static let queueFull = "The queue is full. Remove a quiz from Quiz queue to add this one."

    /// Under the suggestions.
    static func note(_ name: String) -> String {
        "What \(name) is likely to be forgetting, going by first tries at every quiz. The choices above don't change it. Everyone in the family plays the quiz you add."
    }

    /// Under "Nothing to practise right now.", which isn't "knows it all".
    static func emptyNote(_ name: String) -> String {
        "Suggestions appear when \(name) is likely to be forgetting at least \(practiceMinCountries()) countries. Ones \(name) has never been asked about don't count."
    }

    static func added(_ title: String) -> String { "\u{201C}\(title)\u{201D} is in the queue." }
    static func movedUp(_ title: String) -> String { "\u{201C}\(title)\u{201D} comes up next." }

    /// "Balkans", or "From all over".
    static func area(_ suggestion: PracticeSuggestion) -> String { suggestion.area ?? "From all over" }

    static func heading(_ suggestion: PracticeSuggestion) -> String {
        "\(area(suggestion)) · \(suggestion.missed.count + suggestion.rested.count) countries"
    }

    /// The name of the quiz, which kids see too.
    static func quizTitle(_ suggestion: PracticeSuggestion) -> String {
        "Practice: " + (suggestion.area ?? "around the world")
    }

    /// Why, and what the quiz would ask.
    static func reasons(_ suggestion: PracticeSuggestion, name: (String) -> String) -> [String] {
        var lines: [String] = []
        if !suggestion.missed.isEmpty {
            lines.append("Missed last time: \(suggestion.missed.map(name).joined(separator: ", ")).")
        }
        if !suggestion.rested.isEmpty {
            lines.append("Not asked for a while: \(suggestion.rested.map(name).joined(separator: ", ")).")
        }
        var asks = "Asks \(list(suggestion.kinds))."
        // What was missed may be one of these.
        if !suggestion.waiting.isEmpty {
            asks += " Some \(list(suggestion.waiting)) are due too, but too few for a quiz."
        }
        lines.append(asks)
        return lines
    }

    private static func list(_ kinds: [AskedAbout]) -> String {
        kinds.map(plural).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    private static func plural(_ kind: AskedAbout) -> String {
        switch kind {
        case .name: "names"
        case .capital: "capitals"
        case .language: "languages"
        case .flag: "flags"
        }
    }

    /// Where the quiz that would do is in the queue.
    static func queued(_ title: String, away: UInt32) -> String {
        switch away {
        case 0: "\u{201C}\(title)\u{201D} is today's quiz and asks most of this."
        case 1: "\u{201C}\(title)\u{201D} comes up next and asks most of this."
        default: "\u{201C}\(title)\u{201D} asks most of this and is already in the queue, \(away) quizzes from now."
        }
    }
}
