import Foundation
import MiMundoCore
import SwiftData

extension SchemaV11 {
    /// One quiz in the family queue (requirements §5.4): a set of countries,
    /// which questions to ask about each, and what they're worth.
    ///
    /// Removing a quiz from the queue sets `removedAt` rather than deleting
    /// it, so past attempts can still say which quiz they were for.
    @Model
    final class QuizSet {
        @Attribute(.unique) var id: UUID
        var title: String
        /// Natural Earth ADM0_A3 codes (`CountryMeta.id`), e.g. "FRA".
        var countryIDs: [String]
        var asksName: Bool
        var asksCapital: Bool
        var asksLanguage: Bool = false
        var asksFlag: Bool
        /// Points for a correct first-attempt answer of each kind.
        var namePoints: Int
        var capitalPoints: Int
        var languagePoints: Int = 5
        var flagPoints: Int
        /// Order in the queue (lowest first). Gaps are fine.
        var position: Int
        var createdBy: UUID?
        var createdAt: Date
        var removedAt: Date?
        /// Leaves the queue once it's been played (practice suggestions,
        /// §5.1), instead of coming round again. When is the Rust core's
        /// `queue_step`.
        var playsOnce: Bool = false

        init(draft: QuizDraft, position: Int, createdBy: UUID?, createdAt: Date = .now) {
            self.id = UUID()
            self.title = draft.title
            self.countryIDs = draft.countryIDs
            self.asksName = draft.asksName
            self.asksCapital = draft.asksCapital
            self.asksLanguage = draft.asksLanguage
            self.asksFlag = draft.asksFlag
            self.namePoints = draft.namePoints
            self.capitalPoints = draft.capitalPoints
            self.languagePoints = draft.languagePoints
            self.flagPoints = draft.flagPoints
            self.position = position
            self.createdBy = createdBy
            self.createdAt = createdAt
            self.playsOnce = draft.playsOnce
        }

        func apply(_ draft: QuizDraft) {
            title = draft.title
            countryIDs = draft.countryIDs
            asksName = draft.asksName
            asksCapital = draft.asksCapital
            asksLanguage = draft.asksLanguage
            asksFlag = draft.asksFlag
            namePoints = draft.namePoints
            capitalPoints = draft.capitalPoints
            languagePoints = draft.languagePoints
            flagPoints = draft.flagPoints
            playsOnce = draft.playsOnce
        }
    }
}

extension SchemaV2 {
    /// The queue's memory between launches: a single record mirroring the
    /// Rust core's `QueueState` (core/src/queue.rs), which owns the rules.
    @Model
    final class QueueRecord {
        var currentQuizID: UUID?
        var position: Int
        var run: Int
        var day: Int32
        var attemptedByKid: Bool
        var started: Bool

        init(_ state: QueueState) {
            self.currentQuizID = state.current.flatMap(UUID.init(uuidString:))
            self.position = Int(state.position)
            self.run = Int(state.run)
            self.day = state.day
            self.attemptedByKid = state.attemptedByKid
            self.started = state.started
        }

        var state: QueueState {
            QueueState(current: currentQuizID?.uuidString, position: UInt32(clamping: max(position, 0)),
                       run: UInt32(clamping: max(run, 0)), day: day,
                       attemptedByKid: attemptedByKid, started: started)
        }

        func update(_ state: QueueState) {
            currentQuizID = state.current.flatMap(UUID.init(uuidString:))
            position = Int(state.position)
            run = Int(state.run)
            day = state.day
            attemptedByKid = state.attemptedByKid
            started = state.started
        }
    }
}

/// A quiz being created or edited, before it's saved.
struct QuizDraft: Equatable {
    var title = ""
    var countryIDs: [String] = []
    var asksName = true
    var asksCapital = true
    /// Off until a parent turns it on: it's new, and not for every kid.
    var asksLanguage = false
    /// Flags are asked by default (beta feedback), worth 15.
    var asksFlag = true
    var namePoints = 10
    var capitalPoints = 10
    var languagePoints = 5
    var flagPoints = 15
    /// Leaves the queue once it's been played. Off unless a parent turns it
    /// on or it's a practice suggestion (§5.1).
    var playsOnce = false
    /// Goes right after today's quiz when it's added, not at the end. Not
    /// saved: later it's just where the quiz is in the queue.
    var playsNext = false

    static let pointsRange = 0...100

    /// The name a picker gave the quiz ("Balkans", "Random: Africa"), so a
    /// later pick can rename it. A name the parent typed is never replaced.
    var autoTitle: String?
    /// The countries the last random roll picked, so rolling again replaces
    /// them without asking (but not countries picked by hand).
    var rolledCountryIDs: [String]?

    /// The name for a random quiz from `area` (nil: the whole world).
    static func randomTitle(area: String?) -> String { "Random: " + (area ?? "the world") }

    /// Names the quiz after a pick, unless the parent named it.
    mutating func nameAutomatically(_ name: String) {
        let typed = title.trimmingCharacters(in: .whitespaces)
        guard typed.isEmpty || typed == autoTitle else { return }
        title = name
        autoTitle = name
    }

    init() {}

    init(_ quiz: QuizSet) {
        title = quiz.title
        countryIDs = quiz.countryIDs
        asksName = quiz.asksName
        asksCapital = quiz.asksCapital
        asksLanguage = quiz.asksLanguage
        asksFlag = quiz.asksFlag
        namePoints = quiz.namePoints
        capitalPoints = quiz.capitalPoints
        languagePoints = quiz.languagePoints
        flagPoints = quiz.flagPoints
        playsOnce = quiz.playsOnce
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespaces) }
    var asksAnything: Bool { asksName || asksCapital || asksLanguage || asksFlag }
    var isValid: Bool { !trimmedTitle.isEmpty && !countryIDs.isEmpty && asksAnything }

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

extension QuizSet {
    /// "Name · Capital", for list rows.
    var questionSummary: String {
        var kinds: [String] = []
        if asksName { kinds.append("Name") }
        if asksCapital { kinds.append("Capital") }
        if asksLanguage { kinds.append("Language") }
        if asksFlag { kinds.append("Flag") }
        return kinds.joined(separator: " · ")
    }

    /// Points for a perfect first try. With the map loaded this counts only
    /// the questions really asked (no capital question for a place without
    /// one); without it, an estimate.
    func perfectPoints(in atlas: Atlas?) -> Int {
        guard let atlas else {
            return countryIDs.count * QuestionKind.allCases.filter(asks).reduce(0) {
                $0 + QuizScoring.best(base: basePoints(for: $1))
            }
        }
        return QuizTarget.all(for: self, in: atlas).reduce(0) { total, target in
            total + target.kinds.reduce(0) {
                $0 + QuizScoring.best(base: basePoints(for: $1))
            }
        }
    }
}

/// The family quiz queue on this iPad. The rules (when today's quiz moves
/// on) are the Rust core's; this loads and saves around them.
enum QuizQueue {
    /// Quizzes in the queue, in order.
    @MainActor
    static func quizzes(in context: ModelContext) -> [QuizSet] {
        let descriptor = FetchDescriptor<QuizSet>(
            predicate: #Predicate { $0.removedAt == nil },
            sortBy: [SortDescriptor(\.position), SortDescriptor(\.createdAt)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Brings the queue up to date (new game day, or the queue was edited)
    /// and returns today's quiz. Cheap and safe to call often.
    @MainActor
    @discardableResult
    static func refresh(in context: ModelContext, now: Date = .now) -> QuizSet? {
        let today = Attendance.today(now: now)
        let quizzes = quizzes(in: context)
        let record: QueueRecord
        do {
            if let existing = try context.fetch(FetchDescriptor<QueueRecord>()).first {
                record = existing
            } else {
                record = QueueRecord(queueInitialState(today: today))
                context.insert(record)
            }
        } catch {
            // Don't guess: a second record would fork the queue's memory.
            dataLog.error("Couldn't load the quiz queue state: \(error, privacy: .public)")
            return nil
        }
        let before = record.state
        let step = queueStep(state: before, queue: quizzes.map(\.id.uuidString),
                             once: quizzes.filter(\.playsOnce).map(\.id.uuidString), today: today)
        var after = step.state
        // Played once, and the queue has moved on: out it goes, in the same
        // save. Like any removed quiz it keeps its row, for the history.
        if let leaves = step.leaves {
            quizzes.first { $0.id.uuidString == leaves }?.removedAt = now
        }
        // Once a kid has answered in this run, today's quiz stays locked for
        // the whole run, even on later days (the core lifts `started` each
        // new day): editing it would change the questions between sittings
        // that are meant to be compared (§3.8). Just opening it doesn't
        // lock it, so a parent can still swap or remove it.
        // Recomputed every time, so a lock left by an older build (which
        // locked as soon as a kid opened the quiz) lifts by itself.
        if let id = after.current.flatMap(UUID.init(uuidString:)) {
            after.started = kidHasAnswered(quiz: id, run: Int(after.run), in: context)
        }
        if after != before || record.modelContext == nil || record.hasChanges {
            record.update(after)
            context.saveOrRollback("refresh quiz queue")
        }
        return quizzes.first { $0.id == record.currentQuizID }
    }

    @MainActor
    private static func kidHasAnswered(quiz: UUID, run: Int, in context: ModelContext) -> Bool {
        let child = Role.child.rawValue
        let attempts = (try? context.fetch(FetchDescriptor<QuizAttempt>(
            predicate: #Predicate { $0.quizSetID == quiz && $0.run == run && $0.roleRaw == child }))) ?? []
        for attempt in attempts {
            let id = attempt.id
            let answers = FetchDescriptor<QuizAnswer>(predicate: #Predicate { $0.attemptID == id })
            if ((try? context.fetchCount(answers)) ?? 0) > 0 { return true }
        }
        return false
    }

    /// Makes another quiz today's (a new run for it), if no kid has
    /// answered today's quiz yet. The queue carries on from there.
    @MainActor
    @discardableResult
    static func makeToday(_ quiz: QuizSet, in context: ModelContext, now: Date = .now) -> Bool {
        refresh(in: context, now: now)
        guard let record = try? context.fetch(FetchDescriptor<QueueRecord>()).first,
              !record.started else { return false }
        let after = queueSetToday(state: record.state, queue: quizzes(in: context).map(\.id.uuidString),
                                  id: quiz.id.uuidString)
        guard after.current == quiz.id.uuidString else { return false }
        record.update(after)
        return context.saveOrRollback("make today's quiz")
    }

    /// Whether today's quiz is locked against edits (a kid has answered in it).
    @MainActor
    static func isLocked(_ quiz: QuizSet, in context: ModelContext, now: Date = .now) -> Bool {
        refresh(in: context, now: now)
        guard let record = try? context.fetch(FetchDescriptor<QueueRecord>()).first else { return false }
        return record.currentQuizID == quiz.id && record.started
    }

    /// Saves an edit unless the quiz got locked while the editor was open.
    @MainActor
    @discardableResult
    static func edit(_ quiz: QuizSet, to draft: QuizDraft, in context: ModelContext, now: Date = .now) -> Bool {
        // Or left the queue: its row is history now.
        guard !isLocked(quiz, in: context, now: now), quiz.removedAt == nil else { return false }
        quiz.apply(draft)
        return context.saveOrRollback("edit quiz")
    }

    /// After a kid is deleted: "a kid attempted today's quiz" must only
    /// count kids who are still here, or the queue would move on tomorrow
    /// because of someone who no longer exists.
    @MainActor
    static func recountKidAttempts(in context: ModelContext) {
        guard let record = try? context.fetch(FetchDescriptor<QueueRecord>()).first,
              let quizID = record.currentQuizID else { return }
        let (run, child) = (record.run, Role.child.rawValue)
        let attempts = (try? context.fetch(FetchDescriptor<QuizAttempt>(
            predicate: #Predicate { $0.quizSetID == quizID && $0.run == run && $0.roleRaw == child }))) ?? []
        let ids = Set(attempts.map(\.id))
        let answered = ((try? context.fetch(FetchDescriptor<QuizAnswer>())) ?? []).contains { ids.contains($0.attemptID) }
        if record.attemptedByKid != answered || record.started != answered {
            record.attemptedByKid = answered
            record.started = answered
            context.saveOrRollback("recount kid attempts")
        }
    }

    /// Adds a quiz: at the end of the queue, or right after today's if the
    /// draft says so. Returns false if the queue is full.
    @MainActor
    @discardableResult
    static func add(_ draft: QuizDraft, by parent: Profile?, in context: ModelContext, now: Date = .now) -> Bool {
        // First: "right after today's" needs today's, and a quiz that was
        // played once may have left a place free.
        refresh(in: context, now: now)
        let quizzes = quizzes(in: context)
        guard quizzes.count < Int(queueMax()) else { return false }
        let position = (quizzes.map(\.position).max() ?? -1) + 1
        let quiz = QuizSet(draft: draft, position: position, createdBy: parent?.id)
        context.insert(quiz)
        if draft.playsNext { putNext(quiz, among: quizzes, in: context) }
        guard context.saveOrRollback("add quiz") else { return false }
        refresh(in: context, now: now)
        return true
    }

    /// Moves a queued quiz right after today's. Today's own stays put.
    @MainActor
    @discardableResult
    static func playNext(_ quiz: QuizSet, in context: ModelContext, now: Date = .now) -> Bool {
        refresh(in: context, now: now)
        // It may have left the queue just now, or on another screen.
        guard quiz.removedAt == nil else { return false }
        putNext(quiz, among: quizzes(in: context), in: context)
        guard context.saveOrRollback("play quiz next") else { return false }
        refresh(in: context, now: now)
        return true
    }

    /// The order is the Rust core's `queue_play_next`. Doesn't save.
    @MainActor
    private static func putNext(_ quiz: QuizSet, among quizzes: [QuizSet], in context: ModelContext) {
        let current = (try? context.fetch(FetchDescriptor<QueueRecord>()).first)?.currentQuizID
        let order = queuePlayNext(queue: quizzes.map(\.id.uuidString), current: current?.uuidString,
                                  id: quiz.id.uuidString)
        let place = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        for each in quizzes + [quiz] {
            if let index = place[each.id.uuidString], each.position != index { each.position = index }
        }
    }

    /// Refused (false) for today's quiz once a kid has answered in it, like
    /// `edit` and `makeToday`: the rule lives here, not only in the screen.
    @MainActor
    @discardableResult
    static func remove(_ quiz: QuizSet, in context: ModelContext, now: Date = .now) -> Bool {
        guard !isLocked(quiz, in: context, now: now) else { return false }
        quiz.removedAt = now
        guard context.saveOrRollback("remove quiz") else { return false }
        refresh(in: context, now: now)
        return true
    }

    /// Puts the queue in a random order. Today's quiz stays today's (as for
    /// any reorder); the rest of the cycle follows the new order.
    @MainActor
    static func shuffle(in context: ModelContext, seed: UInt64 = .random(in: .min ... .max), now: Date = .now) {
        let current = quizzes(in: context)
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id.uuidString, $0) })
        let order = shuffledQueue(ids: current.map(\.id.uuidString), seed: seed).compactMap { byID[$0] }
        reorder(order, in: context, now: now)
    }

    /// Saves a new order (every quiz in the queue, first to last).
    @MainActor
    static func reorder(_ ordered: [QuizSet], in context: ModelContext, now: Date = .now) {
        for (index, quiz) in ordered.enumerated() where quiz.position != index {
            quiz.position = index
        }
        guard context.saveOrRollback("reorder quizzes") else { return }
        refresh(in: context, now: now)
    }
}
