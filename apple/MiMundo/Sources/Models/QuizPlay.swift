import Foundation
import MiMundoCore
import SwiftData
import UIKit

/// The kinds of question a quiz asks about a country (requirements §3.2),
/// asked in this order.
enum QuestionKind: String, CaseIterable, Sendable {
    case name
    case capital
    /// A language lots of people there speak. Several answers can be right.
    case language
    /// Draw the country's flag freehand (full points; a mirror image ¾, the
    /// right colours ½), optionally over a tracing outline. Help: pick it
    /// from four (half points, §3.3).
    case flag
}

/// Points a right answer earns on a first try, by the Rust core's rules.
enum QuizScoring {
    static func firstTry(base: Int, multipleChoice: Bool) -> Int {
        Int(pointsForAttempt(basePoints: UInt32(clamping: max(base, 0)), attempt: 1,
                             usedMultipleChoice: multipleChoice))
    }

    /// The most a question can earn on a first try: every question,
    /// flags included (drawn), can earn its full points.
    static func best(base: Int) -> Int {
        firstTry(base: base, multipleChoice: false)
    }
}

/// What a flag question can still earn on this try, as the kid sees it on
/// the buttons: real points, no fractions. Each number is what the Rust
/// core's `points_with_help` pays for a right answer given that way.
struct FlagPoints: Equatable {
    /// Drawing it (less the colour hint, once that's been shown).
    let draw: Int
    /// Drawing it after having the colours shown.
    let drawWithColours: Int
    /// Picking it from four.
    let pick: Int

    init(base: Int, attempt: Int, colourHint: Bool) {
        func points(pick: Bool, hint: Bool) -> Int {
            Int(pointsWithHelp(basePoints: UInt32(clamping: max(base, 0)),
                               attempt: UInt32(clamping: max(attempt, 1)),
                               usedMultipleChoice: pick, creditPercent: 100, colourHint: hint))
        }
        draw = points(pick: false, hint: colourHint)
        drawWithColours = points(pick: false, hint: true)
        pick = points(pick: true, hint: colourHint)
    }

    /// Under "Start drawing"; nil when there's nothing to earn. "Up to",
    /// as a nearly right drawing earns part of it.
    var drawWords: String? { draw > 0 ? "up to \(Self.words(draw))" : nil }
    /// Under "Pick it from four instead".
    var pickWords: String? { pick > 0 ? Self.words(pick) : nil }

    private var hintIsFree: Bool { drawWithColours >= draw }
    /// Beside "Show colours".
    var hintNote: String { hintIsFree ? "costs no points" : "then up to \(Self.words(drawWithColours))" }
    /// Asked before showing them.
    var hintQuestion: String {
        hintIsFree ? "It doesn't cost any points."
            : "This flag will then be worth up to \(Self.words(drawWithColours)), not \(draw)."
    }

    private static func words(_ points: Int) -> String { points == 1 ? "1 point" : "\(points) points" }
}

extension SchemaV10 {
    /// One quiz sitting by anyone, kid or parent (requirements §3.4, §7).
    /// Attempt numbers count within a run, so they start again at 1 when
    /// the quiz comes back around in the queue.
    @Model
    final class QuizAttempt {
        @Attribute(.unique) var id: UUID
        var profileID: UUID
        var roleRaw: String
        var quizSetID: UUID
        /// The queue's run number when the sitting started.
        var run: Int
        /// Game day the sitting started on.
        var day: Int32
        /// 1 for the first sitting in this run, 2 for the second, …
        var number: Int
        var startedAt: Date
        /// Nil until every question has been answered.
        var finishedAt: Date?
        /// The quiz as it was when the sitting started, so later edits
        /// don't change what an old result meant (§3.8 comparisons, §5.2).
        /// The last two are of what this sitting asks.
        var quizCountryIDs: [String] = []
        var questionCount: Int = 0
        var perfectPoints: Int = 0
        /// "Try the missed ones": the questions it asks (`QuizQuestion`
        /// names). Empty for the whole quiz.
        var askedQuestions: [String] = []
        /// Countries whose flag's colours, or tracing outline, the kid has
        /// had shown in this sitting. Saved as they're shown, so stopping
        /// before answering doesn't give the points back (§3.3).
        var coloursShownFor: [String] = []
        var outlineShownFor: [String] = []

        init(profile: Profile, quiz: QuizSet, run: Int, day: Int32, number: Int, startedAt: Date,
             targets: [QuizTarget], askedQuestions: [String] = []) {
            self.id = UUID()
            self.profileID = profile.id
            self.roleRaw = profile.roleRaw
            self.quizSetID = quiz.id
            self.run = run
            self.day = day
            self.number = number
            self.startedAt = startedAt
            self.askedQuestions = askedQuestions
            takeSnapshot(of: quiz, targets: targets)
        }

        /// Records the quiz as it is now: its countries, and how many
        /// questions this sitting asks and what they're worth. `targets` is
        /// the whole quiz.
        func takeSnapshot(of quiz: QuizSet, targets: [QuizTarget]) {
            let targets = asked(of: targets)
            quizCountryIDs = quiz.countryIDs
            questionCount = targets.reduce(0) { $0 + $1.kinds.count }
            perfectPoints = targets.reduce(0) { total, target in
                total + target.kinds.reduce(0) {
                    $0 + QuizScoring.best(base: quiz.basePoints(for: $1))
                }
            }
        }

        var isKid: Bool { roleRaw == Role.child.rawValue }

        /// A "Try the missed ones" sitting, not the whole quiz.
        var isMissedOnes: Bool { !askedQuestions.isEmpty }

        /// The part of the quiz this sitting asks.
        func asked(of targets: [QuizTarget]) -> [QuizTarget] {
            guard isMissedOnes else { return targets }
            let asked = Set(askedQuestions)
            return targets.compactMap { target in
                let kinds = target.kinds.filter { asked.contains(target.question($0).name) }
                return kinds.isEmpty ? nil : QuizTarget(country: target.country, kinds: kinds)
            }
        }
    }
}

/// One question of a quiz: which country, and what's asked about it.
struct QuizQuestion: Hashable {
    let countryID: String
    let kindRaw: String

    /// What it's called in a sitting's list and in the Rust core's
    /// `quiz_standing`: "FRA|flag". Stored, so never change it.
    var name: String { "\(countryID)|\(kindRaw)" }
}

extension SchemaV8 {
    /// One answered question. It stores its own scoring inputs (base
    /// points, attempt number, multiple choice), so a parent can later
    /// overturn a verdict and award what it was worth (requirements §5.3),
    /// and what was offered and picked, for the stats (§5.2: commonly
    /// confused pairs, answer speed).
    @Model
    final class QuizAnswer {
        #Unique<QuizAnswer>([\.attemptID, \.countryID, \.kindRaw])

        @Attribute(.unique) var id: UUID
        var attemptID: UUID
        var profileID: UUID
        /// Natural Earth ADM0_A3 code of the country asked about.
        var countryID: String
        var kindRaw: String
        var chosen: String
        var correctAnswer: String
        var correct: Bool
        var basePoints: Int
        var attemptNumber: Int
        /// Flag questions answered by multiple choice earn half (§3.4);
        /// always false for the other questions.
        var usedMultipleChoice: Bool
        var pointsAwarded: Int
        var answeredAt: Date
        /// The country whose name (or capital) was picked, by ADM0_A3 code:
        /// "confused Niger with Nigeria" survives a renamed country.
        var chosenCountryID: String?
        /// The buttons shown, in order.
        var choices: [String] = []
        /// When the question appeared (answer speed, §5.2; never shown to
        /// the child).
        var askedAt: Date?
        /// Flag questions: whether the kid had the flag's colours shown, and
        /// the tracing outline, however they then answered (§5.2). Nil for
        /// other questions, and for answers from before version 8, which
        /// didn't record it.
        var colourHintShown: Bool?
        var outlineShown: Bool?

        init(attempt: QuizAttempt, countryID: String, kind: QuestionKind, chosen: String,
             chosenCountryID: String?, correctAnswer: String, choices: [String],
             basePoints: Int, multipleChoice: Bool, isCorrect: Bool? = nil, creditPercent: Int? = nil,
             colourHint: Bool = false, outlineShown: Bool = false, askedAt: Date?, answeredAt: Date) {
            // A drawn flag can be right without matching exactly (close
            // shades count), so the grader's verdict wins when there is one,
            // and it can be partly right (`creditPercent`, e.g. 75 for a
            // mirror image): that earns part of the points but isn't "right".
            let credit = creditPercent ?? ((isCorrect ?? (chosen == correctAnswer)) ? 100 : 0)
            let right = credit >= 100
            self.id = UUID()
            self.attemptID = attempt.id
            self.profileID = attempt.profileID
            self.countryID = countryID
            self.kindRaw = kind.rawValue
            self.chosen = chosen
            self.chosenCountryID = chosenCountryID
            self.correctAnswer = correctAnswer
            self.correct = right
            self.choices = choices
            self.basePoints = basePoints
            self.attemptNumber = attempt.number
            self.usedMultipleChoice = multipleChoice
            // A flag's colour hint costs a quarter off the top (§3.4).
            self.pointsAwarded = Int(pointsWithHelp(basePoints: UInt32(clamping: max(basePoints, 0)),
                                                    attempt: UInt32(clamping: max(attempt.number, 1)),
                                                    usedMultipleChoice: multipleChoice,
                                                    creditPercent: UInt32(clamping: max(credit, 0)),
                                                    colourHint: colourHint))
            self.askedAt = askedAt
            self.answeredAt = answeredAt
            if kind == .flag {
                self.colourHintShown = colourHint
                self.outlineShown = outlineShown
            }
        }

        var kind: QuestionKind? { QuestionKind(rawValue: kindRaw) }
        var question: QuizQuestion { QuizQuestion(countryID: countryID, kindRaw: kindRaw) }
    }
}

extension QuizSet {
    func asks(_ kind: QuestionKind) -> Bool {
        switch kind {
        case .name: asksName
        case .capital: asksCapital
        case .language: asksLanguage
        case .flag: asksFlag
        }
    }

    func basePoints(for kind: QuestionKind) -> Int {
        switch kind {
        case .name: namePoints
        case .capital: capitalPoints
        case .language: languagePoints
        case .flag: flagPoints
        }
    }
}

/// Starting, resuming and recording quiz sittings. Scoring and the queue's
/// rules are the Rust core's; this loads and saves around them.
enum QuizPlay {
    /// The credit (percent) of each drawn flag among `answers`, by answer:
    /// a nearly right drawing earns part of the points without being right,
    /// and the answer itself only keeps right or not. Includes a parent's
    /// verdict. Answers without a drawing are left out.
    @MainActor
    static func drawingCredits(for answers: [QuizAnswer], in context: ModelContext) -> [UUID: Int] {
        let ids = Set(answers.map(\.id))
        guard let profileID = answers.first?.profileID else { return [:] }
        // Not the drawings themselves: their strokes can be big.
        var descriptor = FetchDescriptor<FlagDrawing>(predicate: #Predicate { $0.profileID == profileID })
        descriptor.propertiesToFetch = [\.id, \.answerID, \.autoCorrect, \.autoCreditPercent, \.parentVerdict]
        let drawings = (try? context.fetch(descriptor)) ?? []
        var credits: [UUID: Int] = [:]
        for drawing in drawings where ids.contains(drawing.answerID) {
            credits[drawing.answerID] = drawing.creditPercent
        }
        return credits
    }

    /// The sitting to play now: an unfinished one from this run if there is
    /// one (leaving a quiz and coming back carries on), else a new one. A
    /// kid's sitting locks today's quiz against edits for the rest of its
    /// run (§5.4); a parent trying it out doesn't. Nil if the quiz is no
    /// longer today's or has nothing to ask.
    ///
    /// `missedOnes` starts a sitting of only the questions not fully right
    /// as the quiz now stands (§3.2), nil if there are none. An unfinished
    /// sitting carries on as what it was, whichever was asked for. `ofRun` is
    /// the run whose misses those are: a lone quiz comes round again the
    /// next game day, and then nothing in it has been missed yet.
    @MainActor
    static func begin(_ quiz: QuizSet, targets: [QuizTarget], for profile: Profile,
                      missedOnes: Bool = false, ofRun: Int? = nil,
                      in context: ModelContext, now: Date = .now) -> QuizAttempt? {
        guard !targets.isEmpty else { return nil }
        QuizQueue.refresh(in: context, now: now)
        guard let record = try? context.fetch(FetchDescriptor<QueueRecord>()).first,
              record.currentQuizID == quiz.id, ofRun == nil || ofRun == record.run else { return nil }
        let (profileID, quizID, run) = (profile.id, quiz.id, record.run)
        let descriptor = FetchDescriptor<QuizAttempt>(
            predicate: #Predicate { $0.profileID == profileID && $0.quizSetID == quizID && $0.run == run },
            sortBy: [SortDescriptor(\.number)]
        )
        guard let earlier = try? context.fetch(descriptor) else { return nil }
        let attempt: QuizAttempt
        if let unfinished = earlier.last(where: { $0.finishedAt == nil }) {
            attempt = unfinished
            // A parent's own sitting doesn't lock the quiz, so an edit may
            // have taken out every question it was going to ask.
            // Or put in some that were never asked: they're asked now.
            var changed = false
            if unfinished.isMissedOnes {
                let before = standing(of: targets, after: earlier.filter { $0.number < unfinished.number }, in: context)
                let already = Set(unfinished.askedQuestions)
                let new = targets.flatMap { target in target.kinds.map(target.question) }
                    .filter { before[$0] == nil && !already.contains($0.name) }
                unfinished.askedQuestions += new.map(\.name)
                changed = !new.isEmpty
            }
            let emptied = unfinished.asked(of: targets).isEmpty
            if emptied { unfinished.askedQuestions = [] }
            // Opened before but nothing answered: a parent may have edited
            // the quiz since (it isn't locked until a kid answers), so the
            // snapshot is taken again and kid vs. grown-ups (§3.8) compares
            // the quiz actually played.
            let unfinishedID = unfinished.id
            let answered = (try? context.fetchCount(FetchDescriptor<QuizAnswer>(
                predicate: #Predicate { $0.attemptID == unfinishedID }))) ?? 1
            if answered == 0 || emptied || changed { unfinished.takeSnapshot(of: quiz, targets: targets) }
        } else {
            var asked: [String] = []
            if missedOnes {
                asked = missed(in: standing(of: targets, after: earlier, in: context), of: targets)
                guard !asked.isEmpty else { return nil }
            }
            attempt = QuizAttempt(profile: profile, quiz: quiz, run: run, day: Attendance.today(now: now),
                                  number: (earlier.map(\.number).max() ?? 0) + 1, startedAt: now,
                                  targets: targets, askedQuestions: asked)
            context.insert(attempt)
        }
        // Opening the quiz doesn't lock it: only a kid's first answer does
        // (record), so a parent can still swap or remove a quiz nobody has
        // really attempted.
        return context.saveOrRollback("start quiz attempt") ? attempt : nil
    }

    // MARK: Try the missed ones (§3.2)

    /// Where each of the quiz's questions stands after some sittings of one
    /// run, as a credit in percent: the last whole try, and every
    /// missed-ones try since (`quiz_standing` in core/src/standing.rs).
    /// Questions not answered since are left out.
    @MainActor
    static func standing(of targets: [QuizTarget], after sittings: [QuizAttempt],
                         in context: ModelContext) -> [QuizQuestion: Int] {
        let ids = sittings.map(\.id)
        let answers = (try? context.fetch(FetchDescriptor<QuizAnswer>(
            predicate: #Predicate { ids.contains($0.attemptID) }))) ?? []
        let drawn = drawingCredits(for: answers, in: context)
        let questions = targets.flatMap { target in target.kinds.map(target.question) }
        let credits = quizStanding(
            questions: questions.map(\.name),
            wholeTries: sittings.filter { !$0.isMissedOnes }.map { UInt32(clamping: $0.number) },
            answers: answers.map {
                TryAnswer(tryNumber: UInt32(clamping: $0.attemptNumber), question: $0.question.name,
                          creditPercent: UInt32(clamping: credit(of: $0, drawn: drawn)))
            })
        return zip(questions, credits).reduce(into: [:]) { standing, pair in
            if let credit = pair.1 { standing[pair.0] = Int(credit) }
        }
    }

    /// The share of a right answer it was, in percent. `drawn` is from
    /// `drawingCredits`.
    static func credit(of answer: QuizAnswer, drawn: [UUID: Int]) -> Int {
        answer.correct ? 100 : drawn[answer.id] ?? 0
    }

    /// The names of the questions a missed-ones try would ask, in order.
    static func missed(in standing: [QuizQuestion: Int], of targets: [QuizTarget]) -> [String] {
        targets.flatMap { target in target.kinds.map(target.question) }
            .filter { isMissed(creditPercent: standing[$0].map { UInt32(clamping: $0) }) }
            .map(\.name)
    }

    /// This player's sittings of the same quiz, the same time it came up,
    /// before this one.
    @MainActor
    static func earlierSittings(before attempt: QuizAttempt, in context: ModelContext) -> [QuizAttempt] {
        let (profileID, quizID, run, number) = (attempt.profileID, attempt.quizSetID, attempt.run, attempt.number)
        return (try? context.fetch(FetchDescriptor<QuizAttempt>(predicate: #Predicate {
            $0.profileID == profileID && $0.quizSetID == quizID && $0.run == run && $0.number < number }))) ?? []
    }

    /// Remembers that a flag's colours, or its outline, were shown, for the
    /// rest of this sitting (§3.3). False if that couldn't be saved.
    @MainActor
    @discardableResult
    static func helpShown(_ help: ReferenceWritableKeyPath<QuizAttempt, [String]>, for countryID: String,
                          attempt: QuizAttempt, in context: ModelContext) -> Bool {
        guard !attempt[keyPath: help].contains(countryID) else { return true }
        attempt[keyPath: help].append(countryID)
        return context.saveOrRollback("remember flag help")
    }

    /// Saves one answer; nil if it couldn't be saved (nothing changes then,
    /// so the question can be answered again). A kid's first answer is what
    /// counts as "a kid attempted today's quiz", which lets the queue move on
    /// at the next game day. A second answer to the same question is refused
    /// (nil). The queue is brought up to date first, so an
    /// answer given just after 11 pm ET counts for the day it was given.
    /// `right` is every button that counts, if more than `correctAnswer` does
    /// (languages); `isCorrect` is the grader's verdict on a drawing.
    @MainActor
    static func record(_ chosen: String, correctAnswer: String, kind: QuestionKind,
                       country: AtlasCountry, chosenCountry: AtlasCountry?, choices: [String],
                       right: Set<String>? = nil,
                       multipleChoice: Bool = false, isCorrect: Bool? = nil, creditPercent: Int? = nil,
                       colourHint: Bool = false, outlineShown: Bool = false,
                       drawing: (content: FlagDrawingContent, scorePercent: Int)? = nil,
                       quiz: QuizSet, attempt: QuizAttempt, askedAt: Date?,
                       in context: ModelContext, now: Date = .now) -> QuizAnswer? {
        assert(kind != .language || right != nil, "a language question can have two right answers")
        QuizQueue.refresh(in: context, now: now)
        // One answer per sitting, country and question. The store's unique
        // constraint would otherwise silently *replace* the first answer with
        // this one (letting a wrong answer be "fixed" for points), so refuse.
        let (attemptID, countryID, kindRaw) = (attempt.id, country.meta.id, kind.rawValue)
        let existing = FetchDescriptor<QuizAnswer>(predicate: #Predicate {
            $0.attemptID == attemptID && $0.countryID == countryID && $0.kindRaw == kindRaw })
        guard ((try? context.fetchCount(existing)) ?? 0) == 0 else {
            dataLog.error("Refused a second answer to the same question")
            return nil
        }
        let answer = QuizAnswer(attempt: attempt, countryID: country.meta.id, kind: kind,
                                chosen: chosen, chosenCountryID: chosenCountry?.meta.id,
                                correctAnswer: correctAnswer, choices: choices,
                                basePoints: quiz.basePoints(for: kind), multipleChoice: multipleChoice,
                                isCorrect: isCorrect ?? right?.contains(chosen), creditPercent: creditPercent, colourHint: colourHint,
                                outlineShown: outlineShown, askedAt: askedAt, answeredAt: now)
        context.insert(answer)
        // Every drawing is kept for parent review (§5.3).
        if let drawing {
            context.insert(FlagDrawing(answerID: answer.id, profileID: attempt.profileID,
                                       countryID: country.meta.id, content: drawing.content,
                                       scorePercent: drawing.scorePercent,
                                       autoCorrect: answer.correct, autoCreditPercent: creditPercent,
                                       drawnAt: now))
        }
        if attempt.isKid,
           let record = try? context.fetch(FetchDescriptor<QueueRecord>()).first,
           record.currentQuizID == quiz.id, record.run == attempt.run {
            record.attemptedByKid = true
            record.started = true
        }
        return context.saveOrRollback("record quiz answer") ? answer : nil
    }

    @MainActor
    static func finish(_ attempt: QuizAttempt, in context: ModelContext, now: Date = .now) {
        guard attempt.finishedAt == nil else { return }
        attempt.finishedAt = now
        context.saveOrRollback("finish quiz attempt")
    }
}

/// One country in a quiz, with the questions it gets (`askable_kinds` in
/// the Rust core: a place with no capital isn't asked for one, and so on).
struct QuizTarget: Identifiable {
    let country: AtlasCountry
    let kinds: [QuestionKind]

    var id: UInt32 { country.id }

    func question(_ kind: QuestionKind) -> QuizQuestion {
        QuizQuestion(countryID: country.meta.id, kindRaw: kind.rawValue)
    }

    static func all(for quiz: QuizSet, in atlas: Atlas) -> [QuizTarget] {
        all(countryIDs: quiz.countryIDs, asks: quiz.asks, in: atlas)
    }

    static func all(countryIDs: [String], asks: (QuestionKind) -> Bool, in atlas: Atlas) -> [QuizTarget] {
        let wanted = Set(countryIDs)
        let asked = QuestionKind.allCases.filter(asks).map(\.askedAbout)
        let flags = asks(.flag)
        return atlas.countries.filter { wanted.contains($0.meta.id) }.compactMap { country in
            let askable = askableKinds(wanted: asked, country: country.choiceCountry(withFlag: flags))
            let kinds = QuestionKind.allCases.filter { askable.contains($0.askedAbout) }
            return kinds.isEmpty ? nil : QuizTarget(country: country, kinds: kinds)
        }
    }
}

extension QuestionKind {
    /// The same kind, as the Rust core names it.
    var askedAbout: AskedAbout {
        switch self {
        case .name: .name
        case .capital: .capital
        case .language: .language
        case .flag: .flag
        }
    }
}

extension AtlasCountry {
    /// What the answer rules need to know about this country. `hasFlag`
    /// looks up an image, so it's only checked when flags are in question
    /// (nothing else uses it).
    func choiceCountry(withFlag: Bool) -> ChoiceCountry {
        let anchor = capitals.first ?? CGPoint(x: CGFloat(meta.labelX), y: CGFloat(meta.labelY))
        return ChoiceCountry(index: meta.index, code: meta.id, iso2: meta.iso2, name: name,
                             capitals: facts?.capitals ?? [], independent: facts?.independent == true,
                             hasFlag: withFlag && hasFlag, anchorX: Double(anchor.x), anchorY: Double(anchor.y),
                             languages: facts?.languages ?? [], languagesHeard: facts?.languagesHeard ?? [])
    }
}

extension AtlasCountry {
    /// The name inside a sentence: "the Netherlands", but "Chad".
    var nameInSentence: String { Self.takesThe(name) ? "the \(name)" : name }

    private static func takesThe(_ name: String) -> Bool {
        let words = Set(name.split(separator: " ").map(String.init))
        let kinds: Set = ["Islands", "Republic", "States", "Kingdom", "Emirates", "Territory", "Isle"]
        let others: Set = ["Bahamas", "Comoros", "Gambia", "Maldives", "Netherlands", "Philippines"]
        return !words.isDisjoint(with: kinds) || others.contains(name)
    }
}

extension Atlas {
    /// The right answers and the buttons for a question, by the Rust core's
    /// rules (`question_choices`: two from the nearest independent countries
    /// and one from well outside the area, wrapping around the ±180° line, no
    /// look-alike flags, no capital that's also arguably right). Countries in
    /// `excluding` aren't offered. Which ones, and the order, come from
    /// `seed`: asked again, a question shows the same ones, except any that
    /// `excluding` has gained since. `correct` is
    /// the answer to show and store; `right` is every button that counts
    /// (more than one only for languages).
    func choices(for kind: QuestionKind, about country: AtlasCountry, excluding: Set<UInt32> = [],
                 seed: UInt64)
        -> (correct: String, right: Set<String>, all: [String], countries: [String: AtlasCountry]) {
        let flags = kind == .flag
        let made = questionChoices(kind: kind.askedAbout, asked: country.choiceCountry(withFlag: flags),
                                   others: countries.map { $0.choiceCountry(withFlag: flags) }, excluding: Array(excluding),
                                   mapWidth: Double(bounds.width), seed: seed)
        let byIndex = Dictionary(countries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var owners: [String: AtlasCountry] = [:]
        for owner in made.owners { owners[owner.answer] = byIndex[owner.countryIndex] }
        return (made.correct, Set(made.right), made.choices, owners)
    }
}

/// A seed for one question that stays the same within a sitting but
/// differs between sittings (`question_seed` in the Rust core).
enum QuestionSeed {
    static func make(attempt: UUID, country: String, kind: QuestionKind) -> UInt64 {
        questionSeed(attempt: attempt.uuidString, country: country, kind: kind.askedAbout)
    }
}
