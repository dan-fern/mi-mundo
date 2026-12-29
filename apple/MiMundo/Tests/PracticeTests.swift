import Foundation
import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// Practice suggestions' wiring (§5.1) and quizzes that are played once or
/// played next (§5.4): what the app stores, passes to the Rust core and
/// shows. The rules are tested in core/src/practice.rs and queue.rs.
@MainActor
final class PracticeTests: XCTestCase {
    private var family: Family!
    private var atlas: Atlas!
    private var context: ModelContext { family.context }
    private let morning = TestSupport.morning
    private let tomorrow = TestSupport.nextMorning

    override func setUp() async throws {
        family = try Family()
        atlas = try await TestSupport.atlas()
    }

    // MARK: - Helpers

    @discardableResult
    private func add(_ title: String, once: Bool = false, next: Bool = false,
                     countries: [String] = ["FRA"], now: Date = TestSupport.morning) throws -> QuizSet {
        var draft = QuizDraft()
        draft.title = title
        draft.countryIDs = countries
        draft.asksFlag = false
        draft.playsOnce = once
        draft.playsNext = next
        XCTAssertTrue(QuizQueue.add(draft, by: family.parent, in: context, now: now))
        return try XCTUnwrap(QuizQueue.quizzes(in: context).first { $0.title == title })
    }

    @discardableResult
    private func today(_ now: Date = TestSupport.morning) -> QuizSet? {
        QuizQueue.refresh(in: context, now: now)
    }

    private var titles: [String] { QuizQueue.quizzes(in: context).map(\.title) }
    private var positions: [Int] { QuizQueue.quizzes(in: context).map(\.position) }

    private func open(_ quiz: QuizSet, as profile: Profile? = nil,
                      now: Date = TestSupport.morning) throws -> QuizAttempt {
        try XCTUnwrap(QuizPlay.begin(quiz, targets: QuizTarget.all(for: quiz, in: atlas),
                                     for: profile ?? family.kid, in: context, now: now))
    }

    @discardableResult
    private func answer(_ quiz: QuizSet, _ attempt: QuizAttempt, _ id: String = "FRA",
                        now: Date = TestSupport.morning) throws -> QuizAnswer {
        let country = try XCTUnwrap(atlas.countries.first { $0.meta.id == id })
        return try XCTUnwrap(QuizPlay.record(country.name, correctAnswer: country.name, kind: .name,
                                             country: country, chosenCountry: nil, choices: [],
                                             quiz: quiz, attempt: attempt, askedAt: nil, in: context,
                                             now: now))
    }

    /// A kid (or `profile`) answers one question of today's quiz.
    private func play(_ quiz: QuizSet, as profile: Profile? = nil,
                      now: Date = TestSupport.morning) throws {
        try answer(quiz, try open(quiz, as: profile, now: now), now: now)
    }

    private func sibling() throws -> Profile {
        let sibling = Profile(name: "Sib", emoji: "🐸", role: .child)
        context.insert(sibling)
        try context.save()
        return sibling
    }

    // MARK: - Played once

    func testAPlayedOnceQuizLeavesTheNextGameDayAndKeepsItsHistory() throws {
        let once = try add("Once", once: true)
        try add("B")
        try add("C")
        let attempt = try open(once)
        try answer(once, attempt)
        let run = try XCTUnwrap(family.record).run

        XCTAssertEqual(today(TestSupport.lastMinute)?.id, once.id, "10:59 pm is still today")
        XCTAssertNil(once.removedAt)
        XCTAssertEqual(today(TestSupport.nextDayStart)?.title, "B")

        XCTAssertEqual(once.removedAt, TestSupport.nextDayStart)
        XCTAssertEqual(titles, ["B", "C"])
        XCTAssertEqual(family.record?.position, 0)
        XCTAssertEqual(family.record?.run, run + 1)
        XCTAssertEqual(family.record?.attemptedByKid, false)
        XCTAssertEqual(family.record?.started, false)
        XCTAssertEqual(family.fetchAll(QuizSet.self).count, 3, "removed, not deleted")
        XCTAssertEqual(family.fetchAll(QuizAttempt.self).map(\.quizSetID), [once.id])
        XCTAssertEqual(family.fetchAll(QuizAnswer.self).map(\.attemptID), [attempt.id])
        XCTAssertFalse(context.hasChanges, "saved with the queue's move")
    }

    func testAPlayedOnceQuizInTheMiddleHandsOnToTheOneAfterIt() throws {
        try add("A")
        let once = try add("Once", once: true)
        try add("C")
        XCTAssertTrue(QuizQueue.makeToday(once, in: context, now: morning))
        try play(once)

        XCTAssertEqual(today(tomorrow)?.title, "C")
        XCTAssertEqual(titles, ["A", "C"])
        XCTAssertEqual(family.record?.position, 1)
    }

    func testAParentPlayingDoesNotMakeAPlayedOnceQuizLeave() throws {
        let once = try add("Once", once: true)
        try add("B")
        try play(once, as: family.parent)

        XCTAssertEqual(today(tomorrow)?.id, once.id)
        XCTAssertNil(once.removedAt)
        XCTAssertEqual(titles, ["Once", "B"])
    }

    func testAnyKidsAnswerIsEnough() throws {
        let other = try sibling()
        let once = try add("Once", once: true)
        try add("B")
        _ = try open(once)
        try play(once, as: other)

        XCTAssertEqual(today(tomorrow)?.title, "B")
        XCTAssertNotNil(once.removedAt)
    }

    func testOpeningAloneKeepsAPlayedOnceQuiz() throws {
        let once = try add("Once", once: true)
        _ = try open(once)

        XCTAssertEqual(today(tomorrow)?.id, once.id)
        XCTAssertNil(once.removedAt)
    }

    func testTheOnlyQuizPlayedOnceLeavesNoQuizUntilOneIsAdded() throws {
        let once = try add("Once", once: true)
        try play(once)

        XCTAssertNil(today(tomorrow))
        XCTAssertNotNil(once.removedAt)
        XCTAssertEqual(titles, [])
        XCTAssertNil(family.record?.currentQuizID)

        try add("New", now: tomorrow)
        XCTAssertEqual(today(tomorrow)?.title, "New")
    }

    func testAnOrdinaryQuizComesRoundAgain() throws {
        let quiz = try add("Only")
        try play(quiz)
        let run = try XCTUnwrap(family.record).run

        XCTAssertEqual(today(tomorrow)?.id, quiz.id)
        XCTAssertEqual(family.record?.run, run + 1)
        XCTAssertNil(quiz.removedAt)
    }

    func testEditingSwitchesPlayOnceOnAndOff() throws {
        let quiz = try add("Only")
        var draft = QuizDraft(quiz)
        XCTAssertFalse(draft.playsOnce)
        draft.playsOnce = true
        XCTAssertTrue(QuizQueue.edit(quiz, to: draft, in: context, now: morning))
        XCTAssertTrue(quiz.playsOnce)
        XCTAssertTrue(QuizDraft(quiz).playsOnce, "the editor opens with it on")

        draft.playsOnce = false
        XCTAssertTrue(QuizQueue.edit(quiz, to: draft, in: context, now: morning))
        XCTAssertFalse(quiz.playsOnce)
        try play(quiz)
        XCTAssertEqual(today(tomorrow)?.id, quiz.id)
        XCTAssertNil(quiz.removedAt)

        draft.playsOnce = true
        XCTAssertTrue(QuizQueue.edit(quiz, to: draft, in: context, now: tomorrow))
        try play(quiz, now: tomorrow)
        XCTAssertNil(today(TestSupport.morning(plusDays: 2)))
        XCTAssertNotNil(quiz.removedAt)
    }

    func testAnUnfinishedSittingInAPlayedOnceQuizStillSavesALateAnswer() throws {
        let once = try add("Once", once: true, countries: ["FRA", "ESP"])
        let next = try add("Next")
        let attempt = try open(once)
        try answer(once, attempt, "FRA")

        XCTAssertEqual(today(tomorrow)?.id, next.id)
        XCTAssertNotNil(once.removedAt)
        try answer(once, attempt, "ESP", now: tomorrow)

        let answers = family.fetchAll(QuizAnswer.self)
        XCTAssertEqual(Set(answers.map(\.countryID)), ["FRA", "ESP"])
        XCTAssertEqual(Set(answers.map(\.attemptID)), [attempt.id])
        XCTAssertNil(attempt.finishedAt)
        XCTAssertEqual(family.record?.attemptedByKid, false, "the new quiz hasn't been played")
        XCTAssertEqual(family.record?.started, false)
        XCTAssertEqual(today(TestSupport.morning(plusDays: 2))?.id, next.id)
    }

    func testDeletingTheOnlyKidWhoPlayedKeepsThePlayedOnceQuiz() throws {
        let other = try sibling()
        let once = try add("Once", once: true)
        try add("B")
        try play(once, as: other)

        XCTAssertTrue(Profiles.deleteForever(other, in: context))

        XCTAssertEqual(today(tomorrow)?.id, once.id)
        XCTAssertNil(once.removedAt)
        XCTAssertEqual(titles, ["Once", "B"])
    }

    // MARK: - Play it next

    func testAddingWithPlayItNextGoesRightAfterTodays() throws {
        try add("A")
        try add("B")
        try add("C")
        try add("First", next: true)
        XCTAssertEqual(titles, ["A", "First", "B", "C"])
        XCTAssertEqual(positions, [0, 1, 2, 3])

        let b = try XCTUnwrap(QuizQueue.quizzes(in: context).first { $0.title == "B" })
        XCTAssertTrue(QuizQueue.makeToday(b, in: context, now: morning))
        try add("Middle", next: true)
        XCTAssertEqual(titles, ["A", "First", "B", "Middle", "C"])
        XCTAssertEqual(positions, [0, 1, 2, 3, 4])
        XCTAssertEqual(today()?.id, b.id)
        XCTAssertEqual(family.record?.position, 2)
    }

    func testPlayItNextWhenTodaysIsLast() throws {
        try add("A")
        let b = try add("B")
        XCTAssertTrue(QuizQueue.makeToday(b, in: context, now: morning))
        let new = try add("New", next: true)
        XCTAssertEqual(titles, ["A", "B", "New"])
        XCTAssertEqual(today()?.id, b.id)

        try play(b)
        XCTAssertEqual(today(tomorrow)?.id, new.id)
    }

    func testPlayItNextIntoAnEmptyQueueIsToday() throws {
        let quiz = try add("New", once: true, next: true)
        XCTAssertEqual(today()?.id, quiz.id)
        XCTAssertEqual(quiz.position, 0)
    }

    func testWithoutPlayItNextAQuizGoesAtTheEnd() throws {
        let a = try add("A")
        try add("B")
        try add("C")
        XCTAssertEqual(titles, ["A", "B", "C"])
        XCTAssertEqual(positions, [0, 1, 2])
        XCTAssertEqual(today()?.id, a.id)
    }

    func testAFullQueueRefusesAnother() throws {
        for index in 0..<Int(queueMax()) { try add("Q\(index)") }
        var draft = QuizDraft()
        draft.title = "One more"
        draft.countryIDs = ["FRA"]
        draft.playsNext = true

        XCTAssertFalse(QuizQueue.add(draft, by: family.parent, in: context, now: morning))
        XCTAssertEqual(titles.count, 20)
        XCTAssertFalse(titles.contains("One more"))
        XCTAssertEqual(positions, Array(0..<20))
    }

    func testAPlayedOnceQuizLeavingMakesRoomInAFullQueue() throws {
        let once = try add("Q0", once: true)
        for index in 1..<Int(queueMax()) { try add("Q\(index)") }
        try play(once)
        var draft = QuizDraft()
        draft.title = "One more"
        draft.countryIDs = ["FRA"]
        draft.playsNext = true
        XCTAssertFalse(QuizQueue.add(draft, by: family.parent, in: context, now: morning), "not until tomorrow")

        // Nothing has refreshed the queue since the day changed.
        XCTAssertTrue(QuizQueue.add(draft, by: family.parent, in: context, now: tomorrow))

        XCTAssertNotNil(once.removedAt)
        XCTAssertEqual(titles.count, 20)
        XCTAssertEqual(Array(titles.prefix(3)), ["Q1", "One more", "Q2"])
        XCTAssertEqual(today(tomorrow)?.title, "Q1")
    }

    func testPlayNextMovesAQueuedQuizUp() throws {
        let a = try add("A")
        try add("B")
        let c = try add("C")

        XCTAssertTrue(QuizQueue.playNext(c, in: context, now: morning))

        XCTAssertEqual(titles, ["A", "C", "B"])
        XCTAssertEqual(positions, [0, 1, 2])
        XCTAssertEqual(today()?.id, a.id)
        XCTAssertFalse(context.hasChanges)
    }

    func testPlayNextForAQuizBeforeTodays() throws {
        let a = try add("A")
        let b = try add("B")
        try add("C")
        XCTAssertTrue(QuizQueue.makeToday(b, in: context, now: morning))

        XCTAssertTrue(QuizQueue.playNext(a, in: context, now: morning))

        XCTAssertEqual(titles, ["B", "A", "C"])
        XCTAssertEqual(today()?.id, b.id)
        XCTAssertEqual(family.record?.position, 0)
        try play(b)
        XCTAssertEqual(today(tomorrow)?.id, a.id)
    }

    func testPlayNextOnTodaysQuizChangesNothing() throws {
        let a = try add("A")
        try add("B")
        let run = try XCTUnwrap(family.record).run

        XCTAssertTrue(QuizQueue.playNext(a, in: context, now: morning))

        XCTAssertEqual(titles, ["A", "B"])
        XCTAssertEqual(today()?.id, a.id)
        XCTAssertEqual(family.record?.run, run)
    }

    func testPlayNextOnAQuizThatHasJustLeftIsRefused() throws {
        let once = try add("Once", once: true)
        try add("B")
        try add("C")
        try play(once)

        XCTAssertFalse(QuizQueue.playNext(once, in: context, now: tomorrow))

        XCTAssertEqual(once.removedAt, tomorrow)
        XCTAssertEqual(titles, ["B", "C"])
        XCTAssertEqual(today(tomorrow)?.title, "B")
    }

    // MARK: - Suggestions from what's stored

    /// One sitting's answers, written straight to the store (runs below 0,
    /// so today's queue is untouched). `number` above 1 is a retake.
    @discardableResult
    private func history(_ ids: [String], kind: QuestionKind = .name, right: Bool = false,
                         by profile: Profile? = nil, run: Int = -1, number: Int = 1,
                         credit: Int? = nil) throws -> [QuizAnswer] {
        let quiz = QuizSet(draft: QuizDraft(), position: 0, createdBy: nil)
        quiz.id = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
        let attempt = QuizAttempt(profile: profile ?? family.kid, quiz: quiz, run: run, day: 0,
                                  number: number, startedAt: morning, targets: [])
        attempt.finishedAt = morning
        context.insert(attempt)
        let answers = ids.map { id in
            QuizAnswer(attempt: attempt, countryID: id, kind: kind, chosen: right ? id : "x",
                       chosenCountryID: nil, correctAnswer: id, choices: [], basePoints: 10,
                       multipleChoice: false, creditPercent: credit, askedAt: nil,
                       answeredAt: morning.addingTimeInterval(Double(number)))
        }
        answers.forEach { context.insert($0) }
        try context.save()
        return answers
    }

    private func countries() -> [PracticeCountry] {
        Practice.countries(in: StatsPlaces(atlas: atlas).regions)
    }

    private func suggestions(daysLater: Int = 1) throws -> [PracticeSuggestion] {
        let data = try KidStatsData.load(kidID: family.kid.id, in: context)
        return Practice.suggestions(answers: data.answers, countries: countries(),
                                    quizzes: QuizQueue.quizzes(in: context),
                                    current: family.record?.currentQuizID,
                                    today: Attendance.today(now: TestSupport.morning(plusDays: daysLater)))
    }

    private let balkans = ["ALB", "KOS", "SRB"]

    func testMissedQuestionsAreSuggestedForTheirArea() throws {
        try history(balkans)

        let all = try suggestions()

        XCTAssertEqual(all.map(\.area), ["Balkans"])
        let first = try XCTUnwrap(all.first)
        XCTAssertEqual(first.missed.sorted(), balkans)
        XCTAssertEqual(first.rested, [])
        XCTAssertEqual(first.kinds, [.name])
        XCTAssertNil(first.queued)
        XCTAssertEqual(try suggestions(daysLater: 0), [], "not until the next game day")
    }

    func testAnswersOfARemovedQuizStillCount() throws {
        let quiz = try add("Gone", countries: balkans)
        let attempt = try open(quiz)
        for id in balkans {
            let country = try XCTUnwrap(atlas.countries.first { $0.meta.id == id })
            XCTAssertNotNil(QuizPlay.record("wrong", correctAnswer: country.name, kind: .name,
                                            country: country, chosenCountry: nil, choices: [], quiz: quiz,
                                            attempt: attempt, askedAt: nil, in: context, now: morning))
        }
        try add("Other")
        XCTAssertEqual(today(tomorrow)?.title, "Other")
        XCTAssertTrue(QuizQueue.remove(quiz, in: context, now: tomorrow))

        let all = try suggestions()

        XCTAssertEqual(all.first?.missed.sorted(), balkans)
        XCTAssertNil(all.first?.queued, "a removed quiz is no near-copy")
    }

    func testASoCloseDrawingCountsAsMissed() throws {
        for answer in try history(balkans, kind: .flag, credit: 75) {
            context.insert(FlagDrawing(answerID: answer.id, profileID: answer.profileID,
                                       countryID: answer.countryID, content: .freehand(FlagSketch()),
                                       scorePercent: 30, autoCorrect: false, autoCreditPercent: 75,
                                       drawnAt: morning))
        }
        try context.save()

        let first = try XCTUnwrap(try suggestions().first)

        XCTAssertEqual(first.missed.sorted(), balkans)
        XCTAssertEqual(first.rested, [])
        XCTAssertEqual(first.kinds, [.flag])
    }

    func testARetakeIsNotAFirstTry() throws {
        // Right at first, wrong on the retake: known, so it rests a week.
        try history(balkans, right: true)
        try history(balkans, number: 2)

        XCTAssertEqual(try suggestions(), [])
        XCTAssertEqual(try suggestions(daysLater: 7).first?.rested.sorted(), balkans)
    }

    func testARetakeThatPutsItRightOnlyRestsItAFewDays() throws {
        try history(balkans)
        try history(balkans, right: true, number: 2)

        XCTAssertEqual(try suggestions(), [])
        XCTAssertEqual(try suggestions(daysLater: 3).first?.missed.sorted(), balkans)
    }

    func testASiblingsAnswersDoNotMatter() throws {
        let other = try sibling()
        try history(["HRV", "GRC", "BGR"], by: other)
        XCTAssertEqual(try suggestions(), [])

        try history(balkans, right: true)
        try history(balkans, by: other, run: -2)
        XCTAssertEqual(try suggestions(), [])
    }

    func testFewerThanThreeDueSuggestsNothing() throws {
        try history(["SRB", "ALB"])

        XCTAssertEqual(try suggestions(), [])
    }

    func testACountryWithoutACapitalIsNotAskedForOne() throws {
        let practice = countries()
        let bare = try XCTUnwrap(practice.first { !$0.askable.contains(.capital) && $0.askable.contains(.name) })
        XCTAssertFalse(balkans.contains(bare.id))
        try history([bare.id, "ALB", "SRB"], kind: .capital)
        XCTAssertEqual(try suggestions(), [], "only two capitals can be asked")

        try history(["KOS"], kind: .capital, run: -2)
        let all = try suggestions()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.missed.sorted(), balkans)
    }

    func testPracticeCountriesCarryTheirAreaAndWhatCanBeAsked() throws {
        let practice = countries()
        let regions = StatsPlaces(atlas: atlas).regions
        XCTAssertEqual(practice.count, regions.reduce(0) { $0 + $1.countries.count })
        let serbia = try XCTUnwrap(practice.first { $0.id == "SRB" })
        XCTAssertEqual(serbia.area, "Balkans")
        XCTAssertEqual(serbia.askable, [.name, .capital, .language, .flag])
    }

    func testAQueuedNearCopyIsFoundAndCountedFromTodaysQuiz() throws {
        let a = try add("A")
        let b = try add("B")
        let copy = try add("Copy", countries: balkans)
        try history(balkans)
        XCTAssertEqual(today()?.id, a.id)

        var queued = try XCTUnwrap(try suggestions().first?.queued)
        XCTAssertEqual(queued, AlreadyQueued(quizId: copy.id.uuidString, away: 2))

        XCTAssertTrue(QuizQueue.makeToday(b, in: context, now: morning))
        queued = try XCTUnwrap(try suggestions().first?.queued)
        XCTAssertEqual(queued.away, 1)

        XCTAssertTrue(QuizQueue.makeToday(copy, in: context, now: morning))
        queued = try XCTUnwrap(try suggestions().first?.queued)
        XCTAssertEqual(queued.away, 0)
    }

    func testAQueuedQuizThatAsksSomethingElseIsNoNearCopy() throws {
        var draft = QuizDraft()
        draft.title = "Capitals"
        draft.countryIDs = balkans
        draft.asksName = false
        draft.asksFlag = false
        XCTAssertTrue(QuizQueue.add(draft, by: family.parent, in: context, now: morning))
        try history(balkans)

        let all = try suggestions()

        XCTAssertEqual(all.count, 1)
        XCTAssertNil(all.first?.queued)
    }

    // MARK: - The quiz it sets up, and the words

    private let suggestion = PracticeSuggestion(area: "Balkans", missed: ["SRB", "ALB"], rested: ["HRV"],
                                                kinds: [.name, .flag], waiting: [], queued: nil)

    func testTheDraftIsPlayedNextAndOnce() throws {
        let draft = Practice.draft(suggestion)

        XCTAssertEqual(draft.title, "Practice: Balkans")
        XCTAssertEqual(draft.autoTitle, "Practice: Balkans", "a later pick may rename it")
        XCTAssertEqual(draft.countryIDs, ["SRB", "ALB", "HRV"])
        XCTAssertEqual([draft.asksName, draft.asksCapital, draft.asksLanguage, draft.asksFlag],
                       [true, false, false, true])
        XCTAssertTrue(draft.playsNext)
        XCTAssertTrue(draft.playsOnce)
        XCTAssertTrue(draft.isValid)

        XCTAssertTrue(QuizQueue.add(draft, by: family.parent, in: context, now: morning))
        let quiz = try XCTUnwrap(QuizQueue.quizzes(in: context).first)
        XCTAssertTrue(quiz.playsOnce)
        XCTAssertEqual(quiz.createdBy, family.parent.id)
    }

    func testANewDraftIsNeitherPlayedOnceNorNext() {
        XCTAssertFalse(QuizDraft().playsOnce)
        XCTAssertFalse(QuizDraft().playsNext)
    }

    func testTheSectionsWords() {
        XCTAssertEqual(PracticeWords.title, "Practise next")
        XCTAssertEqual(PracticeWords.nothing, "Nothing to practise right now.")
        XCTAssertEqual(PracticeWords.setUp, "Set up quiz")
        XCTAssertEqual(PracticeWords.playNext, "Play it next")
        XCTAssertEqual(PracticeWords.queueFull, "The queue is full. Remove a quiz from Quiz queue to add this one.")
        XCTAssertEqual(PracticeWords.added("Europe"), "\u{201C}Europe\u{201D} is in the queue.")
        XCTAssertEqual(PracticeWords.movedUp("Europe"), "\u{201C}Europe\u{201D} comes up next.")
        XCTAssertEqual(PracticeWords.emptyNote("Kit"),
                       "Suggestions appear when Kit is likely to be forgetting at least 3 countries. "
                           + "Ones Kit has never been asked about don't count.")
        XCTAssertEqual(PracticeWords.note("Kit"),
                       "What Kit is likely to be forgetting, going by first tries at every quiz. "
                           + "The choices above don't change it. "
                           + "Everyone in the family plays the quiz you add.")
    }

    func testASuggestionsWords() {
        XCTAssertEqual(PracticeWords.area(suggestion), "Balkans")
        XCTAssertEqual(PracticeWords.heading(suggestion), "Balkans · 3 countries")
        XCTAssertEqual(PracticeWords.quizTitle(suggestion), "Practice: Balkans")
        XCTAssertEqual(PracticeWords.reasons(suggestion, name: { $0.lowercased() }),
                       ["Missed last time: srb, alb.", "Not asked for a while: hrv.", "Asks names and flags."])

        let mixed = PracticeSuggestion(area: nil, missed: [], rested: ["TCD", "LAO", "PER"],
                                       kinds: [.capital, .language, .flag], waiting: [], queued: nil)
        XCTAssertEqual(PracticeWords.area(mixed), "From all over")
        XCTAssertEqual(PracticeWords.heading(mixed), "From all over · 3 countries")
        XCTAssertEqual(PracticeWords.quizTitle(mixed), "Practice: around the world")
        XCTAssertEqual(PracticeWords.reasons(mixed, name: { $0 }),
                       ["Not asked for a while: TCD, LAO, PER.", "Asks capitals, languages, and flags."])

        let short = PracticeSuggestion(area: nil, missed: ["TCD"], rested: [], kinds: [.capital],
                                       waiting: [.name, .flag], queued: nil)
        XCTAssertEqual(PracticeWords.reasons(short, name: { $0 }),
                       ["Missed last time: TCD.",
                        "Asks capitals. Some names and flags are due too, but too few for a quiz."])
    }

    func testTheQueuedWords() {
        XCTAssertEqual(PracticeWords.queued("Europe", away: 0),
                       "\u{201C}Europe\u{201D} is today's quiz and asks most of this.")
        XCTAssertEqual(PracticeWords.queued("Europe", away: 1),
                       "\u{201C}Europe\u{201D} comes up next and asks most of this.")
        XCTAssertEqual(PracticeWords.queued("Europe", away: 4),
                       "\u{201C}Europe\u{201D} asks most of this and is already in the queue, 4 quizzes from now.")
    }
}
