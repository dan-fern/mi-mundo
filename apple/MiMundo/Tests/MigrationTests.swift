import Foundation
import SQLite3
import SwiftData
import XCTest
@testable import MiMundo

/// A real store from each shipped schema version (V1–V10, committed under
/// Fixtures/, see FixtureWriter.swift) must open with the current migration
/// plan and keep the family's data. Each test opens a copy.
@MainActor
final class MigrationTests: XCTestCase {
    private var directory: URL!
    private typealias F = FixtureWriter

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A scratch copy of the committed fixture for `version`.
    private func fixtureCopy(_ version: Int) throws -> URL {
        let bundle = Bundle(for: MigrationTests.self)
        let source = try XCTUnwrap(bundle.url(forResource: "v\(version)", withExtension: "store"),
                                   "Missing fixture v\(version).store")
        let copy = directory.appendingPathComponent("v\(version).store")
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    private func openCurrent(_ url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        return try Persistence.open(schema, ModelConfiguration(schema: schema, url: url))
    }

    /// Run once per new schema version (see FixtureWriter): writes the
    /// fixtures missing from $WRITE_FIXTURES_TO. Skipped otherwise.
    ///
    /// It never overwrites one that's there: an old version's fixture must
    /// stay as that version really wrote it. Rewriting it from today's model
    /// classes would hide exactly the in-place model edit these tests catch.
    func testWriteFixtures() throws {
        guard let path = ProcessInfo.processInfo.environment["WRITE_FIXTURES_TO"], !path.isEmpty else {
            throw XCTSkip("Only runs with TEST_RUNNER_WRITE_FIXTURES_TO set")
        }
        for version in 1...10 {
            let url = URL(fileURLWithPath: path).appendingPathComponent("v\(version).store")
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try F.write(version: version, to: url)
        }
    }

    // MARK: - What survives

    private func assertSurvived(version: Int, in container: ModelContainer, file: StaticString = #filePath,
                                line: UInt = #line) throws {
        let context = container.mainContext
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        XCTAssertEqual(Set(profiles.map(\.name)), ["Mama", "Kid"], file: file, line: line)
        let parent = try XCTUnwrap(profiles.first { $0.id == F.parentID }, file: file, line: line)
        XCTAssertEqual(parent.pinHash, Data([4, 5, 6]), "PIN survives", file: file, line: line)
        XCTAssertEqual(parent.pinSalt, Data([1, 2, 3]), file: file, line: line)
        XCTAssertEqual(parent.role, .parent, file: file, line: line)
        let visits = try context.fetch(FetchDescriptor<Visit>())
        XCTAssertEqual(visits.map(\.childID), [F.kidID], file: file, line: line)
        XCTAssertEqual(visits.first?.day, F.day, file: file, line: line)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Session>()), 1, file: file, line: line)
        guard version >= 2 else { return }
        let quizzes = try context.fetch(FetchDescriptor<QuizSet>())
        XCTAssertEqual(quizzes.map(\.title), ["Europe"], file: file, line: line)
        XCTAssertEqual(quizzes.first?.countryIDs, ["FRA", "ESP"], file: file, line: line)
        XCTAssertEqual(quizzes.first?.asksFlag, true, file: file, line: line)
        let queue = try XCTUnwrap(try context.fetch(FetchDescriptor<QueueRecord>()).first, file: file, line: line)
        XCTAssertEqual(queue.currentQuizID, F.quizID, file: file, line: line)
        XCTAssertEqual(queue.run, 3, file: file, line: line)
        XCTAssertTrue(queue.attemptedByKid, file: file, line: line)
        guard version >= 3 else { return }
        let attempts = try context.fetch(FetchDescriptor<QuizAttempt>())
        XCTAssertEqual(attempts.count, 1, file: file, line: line)
        XCTAssertEqual(attempts.first?.id, F.attemptID, file: file, line: line)
        XCTAssertEqual(attempts.first?.number, 2, file: file, line: line)
        XCTAssertEqual(attempts.first?.run, 3, file: file, line: line)
        XCTAssertEqual(attempts.first?.roleRaw, "child", file: file, line: line)
        XCTAssertEqual(attempts.first?.quizSetID, F.quizID, file: file, line: line)
    }

    func testEveryOldVersionOpensAndKeepsItsData() throws {
        for version in [1, 2, 4, 5, 6, 7, 8, 9, 10] {
            let container = try openCurrent(try fixtureCopy(version))
            try assertSurvived(version: version, in: container)
            XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<FlagDrawing>()), version >= 5 ? 2 : 0)
            // The shop's tables came with version 7: its fixture has one of
            // each, and older stores start with them empty.
            let bought = version >= 7 ? 1 : 0
            XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Reward>()), bought)
            XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Redemption>()), bought)
            for quiz in try container.mainContext.fetch(FetchDescriptor<QuizSet>()) {
                // Added in version 9, switched off for older quizzes.
                XCTAssertEqual(quiz.asksLanguage, version >= 9, "v\(version)")
                XCTAssertEqual(quiz.languagePoints, version >= 9 ? 6 : 5, "v\(version)")
                // Added in version 11, off for every older quiz.
                XCTAssertFalse(quiz.playsOnce, "v\(version)")
            }
        }
    }

    // MARK: - Version 8

    /// Version 9 adds the language question to quizzes, switched off, so a
    /// saved quiz asks what it did before.
    func testV8OpensWithTheLanguageQuestionOff() throws {
        let store = try fixtureCopy(8)
        XCTAssertEqual(Persistence.check(storeAt: store), .usable)
        let container = try openCurrent(store)
        try assertSurvived(version: 8, in: container)
        let context = container.mainContext
        let quiz = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizSet>()).first)
        XCTAssertFalse(quiz.asksLanguage)
        XCTAssertEqual(quiz.languagePoints, 5)
        XCTAssertEqual(quiz.id, F.quizID)
        XCTAssertTrue(quiz.asksName && quiz.asksCapital && quiz.asksFlag)
        XCTAssertEqual([quiz.namePoints, quiz.capitalPoints, quiz.flagPoints], [10, 10, 15])
        XCTAssertEqual(quiz.position, 0)
        XCTAssertEqual(quiz.createdBy, F.parentID)
        XCTAssertEqual(quiz.createdAt, F.when)
        XCTAssertNil(quiz.removedAt)

        let attempt = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        XCTAssertNil(attempt.finishedAt)
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(sortBy: [SortDescriptor(\.answeredAt)]))
        XCTAssertEqual(answers.map(\.kindRaw), ["name", "capital", "flag"])
        XCTAssertEqual(answers.map(\.correct), [true, false, false])
        XCTAssertEqual(answers.map(\.chosenCountryID), ["FRA", "ESP", nil])
        XCTAssertEqual(answers.map(\.colourHintShown), [nil, nil, true])
        XCTAssertEqual(answers.map(\.outlineShown), [nil, nil, true])
        XCTAssertEqual(answers[0].pointsAwarded, 7, "attempt 2 earns three quarters of 10")
        XCTAssertGreaterThan(answers[2].pointsAwarded, 0, "a mirror image earns part")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FlagDrawing>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Redemption>()), 1)
    }

    /// A sitting left part-way before the update carries on as it was: the
    /// same questions, the same perfect score and so the same stars.
    func testAnUnfinishedV8SittingResumesUnchanged() async throws {
        let atlas = try await TestSupport.atlas()
        let container = try openCurrent(try fixtureCopy(8))
        let context = container.mainContext
        let quiz = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizSet>()).first)
        let kid = try XCTUnwrap(try context.fetch(FetchDescriptor<Profile>()).first { $0.id == F.kidID })
        let targets = QuizTarget.all(for: quiz, in: atlas)
        let now = Date(timeIntervalSince1970: Double(F.day) * 86_400 + 16 * 3600)
        XCTAssertEqual(Attendance.today(now: now), F.day)

        // Numbers today's quiz wouldn't give, so taking them afresh would show.
        let saved = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        XCTAssertEqual([saved.questionCount, saved.perfectPoints], [6, 70])
        saved.questionCount = 5
        saved.perfectPoints = 65

        let attempt = try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: kid, in: context, now: now))

        XCTAssertEqual(attempt.id, F.attemptID)
        XCTAssertEqual(targets.map(\.kinds), [[.name, .capital, .flag], [.name, .capital, .flag]])
        XCTAssertEqual(attempt.questionCount, 5)
        XCTAssertEqual(attempt.perfectPoints, 65)
        XCTAssertEqual(quiz.perfectPoints(in: atlas), 70)
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(sortBy: [SortDescriptor(\.answeredAt)]))
        XCTAssertEqual(answers.map(\.attemptID), Array(repeating: attempt.id, count: 3), "nothing asked again")
    }

    func testAMigratedQuizCanAskLanguagesAndKeepsThat() throws {
        let store = try fixtureCopy(8)
        do {
            let container = try openCurrent(store)
            let quiz = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<QuizSet>()).first)
            quiz.asksLanguage = true
            quiz.languagePoints = 10
            try container.mainContext.save()
        }
        let reopened = try openCurrent(store)
        let quiz = try XCTUnwrap(try reopened.mainContext.fetch(FetchDescriptor<QuizSet>()).first)
        XCTAssertTrue(quiz.asksLanguage)
        XCTAssertEqual(quiz.languagePoints, 10)
    }

    // MARK: - Version 9

    /// Version 10 adds what a sitting asks and the flag help shown in it,
    /// all empty: the whole quiz, with no help.
    func testV9OpensWithNothingAskedAndNoHelpShown() throws {
        let store = try fixtureCopy(9)
        XCTAssertEqual(Persistence.check(storeAt: store), .usable)
        let container = try openCurrent(store)
        try assertSurvived(version: 9, in: container)
        let context = container.mainContext
        let quiz = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizSet>()).first)
        XCTAssertTrue(quiz.asksName && quiz.asksCapital && quiz.asksLanguage && quiz.asksFlag)
        XCTAssertEqual([quiz.namePoints, quiz.capitalPoints, quiz.languagePoints, quiz.flagPoints], [10, 10, 6, 15])

        let attempt = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        XCTAssertEqual(attempt.askedQuestions, [])
        XCTAssertEqual(attempt.coloursShownFor, [])
        XCTAssertEqual(attempt.outlineShownFor, [])
        XCTAssertFalse(attempt.isMissedOnes)
        XCTAssertEqual(attempt.profileID, F.kidID)
        XCTAssertEqual(attempt.day, F.day)
        XCTAssertEqual(attempt.startedAt, F.when)
        XCTAssertNil(attempt.finishedAt)
        XCTAssertEqual(attempt.quizCountryIDs, ["FRA", "ESP"])
        XCTAssertEqual([attempt.questionCount, attempt.perfectPoints], [6, 70])

        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(sortBy: [SortDescriptor(\.answeredAt)]))
        XCTAssertEqual(answers.map(\.kindRaw), ["name", "capital", "flag"])
        XCTAssertEqual(answers.map(\.correct), [true, false, false])
        XCTAssertEqual(answers.map(\.colourHintShown), [nil, nil, true])
        XCTAssertEqual(answers.map(\.outlineShown), [nil, nil, true])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FlagDrawing>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Redemption>()), 1)
    }

    /// A whole-quiz sitting left part-way before the update carries on with
    /// the whole quiz, even if the missed ones are asked for.
    func testAnUnfinishedV9SittingResumesWithTheWholeQuiz() async throws {
        let atlas = try await TestSupport.atlas()
        let container = try openCurrent(try fixtureCopy(9))
        let context = container.mainContext
        let quiz = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizSet>()).first)
        let kid = try XCTUnwrap(try context.fetch(FetchDescriptor<Profile>()).first { $0.id == F.kidID })
        let targets = QuizTarget.all(for: quiz, in: atlas)
        let now = Date(timeIntervalSince1970: Double(F.day) * 86_400 + 16 * 3600)

        // Numbers today's quiz wouldn't give, so taking them afresh would show.
        let saved = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        saved.questionCount = 5
        saved.perfectPoints = 65

        let attempt = try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: kid, missedOnes: true,
                                                   in: context, now: now))

        XCTAssertEqual(attempt.id, F.attemptID)
        XCTAssertFalse(attempt.isMissedOnes)
        let every: [QuestionKind] = [.name, .capital, .language, .flag]
        XCTAssertEqual(attempt.asked(of: targets).map(\.kinds), [every, every])
        XCTAssertEqual(attempt.questionCount, 5)
        XCTAssertEqual(attempt.perfectPoints, 65)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<QuizAttempt>()), 1)
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>())
        XCTAssertEqual(answers.map(\.attemptID), Array(repeating: attempt.id, count: 3), "nothing asked again")
    }

    // MARK: - Version 10

    /// Version 11 adds "play it once" to quizzes, switched off, so a saved
    /// quiz keeps coming round.
    func testV10OpensWithPlayOnceOff() throws {
        let store = try fixtureCopy(10)
        XCTAssertEqual(Persistence.check(storeAt: store), .usable)
        let container = try openCurrent(store)
        try assertSurvived(version: 10, in: container)
        let context = container.mainContext
        let quiz = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizSet>()).first)
        XCTAssertFalse(quiz.playsOnce)
        XCTAssertEqual(quiz.id, F.quizID)
        XCTAssertTrue(quiz.asksName && quiz.asksCapital && quiz.asksLanguage && quiz.asksFlag)
        XCTAssertEqual([quiz.namePoints, quiz.capitalPoints, quiz.languagePoints, quiz.flagPoints], [10, 10, 6, 15])
        XCTAssertEqual(quiz.position, 0)
        XCTAssertEqual(quiz.createdBy, F.parentID)
        XCTAssertEqual(quiz.createdAt, F.when)
        XCTAssertNil(quiz.removedAt)

        let attempt = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        XCTAssertEqual(attempt.askedQuestions, F.missedOnes)
        XCTAssertEqual(attempt.coloursShownFor, ["FRA"])
        XCTAssertEqual(attempt.outlineShownFor, [])
        XCTAssertNil(attempt.finishedAt)
        XCTAssertEqual([attempt.questionCount, attempt.perfectPoints], [4, 45])
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(sortBy: [SortDescriptor(\.answeredAt)]))
        XCTAssertEqual(answers.map(\.kindRaw), ["name", "capital", "flag"])
        XCTAssertEqual(answers.map(\.colourHintShown), [nil, nil, true])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FlagDrawing>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Redemption>()), 1)

        // The only quiz, played: it comes round again the next game day.
        let tomorrow = Date(timeIntervalSince1970: Double(F.day + 1) * 86_400 + 16 * 3600)
        XCTAssertEqual(Attendance.today(now: tomorrow), F.day + 1)
        XCTAssertEqual(QuizQueue.refresh(in: context, now: tomorrow)?.id, F.quizID)
        XCTAssertEqual(try context.fetch(FetchDescriptor<QueueRecord>()).first?.run, 4)
        XCTAssertNil(quiz.removedAt)
    }

    func testAnUnfinishedV10MissedOnesSittingCarriesOn() async throws {
        let atlas = try await TestSupport.atlas()
        let container = try openCurrent(try fixtureCopy(10))
        let context = container.mainContext
        let quiz = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizSet>()).first)
        let kid = try XCTUnwrap(try context.fetch(FetchDescriptor<Profile>()).first { $0.id == F.kidID })
        let targets = QuizTarget.all(for: quiz, in: atlas)
        let now = Date(timeIntervalSince1970: Double(F.day) * 86_400 + 16 * 3600)
        XCTAssertEqual(Attendance.today(now: now), F.day)
        // A missed-ones sitting follows a whole one, which the fixture leaves
        // out. Without it every other question would count as new and be added.
        let whole = QuizAttempt(profile: kid, quiz: quiz, run: 3, day: F.day, number: 1,
                                startedAt: F.when.addingTimeInterval(-60), targets: targets)
        whole.finishedAt = F.when.addingTimeInterval(-30)
        context.insert(whole)
        for target in targets {
            for kind in target.kinds {
                let missed = F.missedOnes.contains(target.question(kind).name)
                context.insert(QuizAnswer(attempt: whole, countryID: target.country.meta.id, kind: kind,
                                          chosen: missed ? "wrong" : "right", chosenCountryID: nil,
                                          correctAnswer: "right", choices: [], basePoints: 10,
                                          multipleChoice: false, askedAt: nil, answeredAt: whole.startedAt))
            }
        }
        try context.save()

        let attempt = try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: kid, in: context, now: now))

        XCTAssertEqual(attempt.id, F.attemptID)
        XCTAssertTrue(attempt.isMissedOnes)
        XCTAssertEqual(attempt.askedQuestions, F.missedOnes)
        XCTAssertEqual(attempt.coloursShownFor, ["FRA"])
        XCTAssertEqual(attempt.asked(of: targets).map(\.country.meta.id).sorted(), ["ESP", "FRA"])
        XCTAssertEqual(attempt.asked(of: targets).reduce(0) { $0 + $1.kinds.count }, 4)
        XCTAssertEqual([attempt.questionCount, attempt.perfectPoints], [4, 45])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<QuizAttempt>()), 2, "no new sitting")
    }

    func testV6DrawingsKeepTheirPartCreditAndVerdicts() throws {
        let container = try openCurrent(try fixtureCopy(6))
        let drawings = try container.mainContext.fetch(FetchDescriptor<FlagDrawing>())
        let mirrored = try XCTUnwrap(drawings.first { $0.id == F.drawingIDs[0] })
        XCTAssertEqual(mirrored.autoCreditPercent, 75)
        XCTAssertEqual(mirrored.creditPercent, 75)
        XCTAssertNil(mirrored.parentVerdict)
        let overturned = try XCTUnwrap(drawings.first { $0.id == F.drawingIDs[1] })
        XCTAssertEqual(overturned.parentVerdict, false)
        XCTAssertEqual(overturned.creditPercent, 0)
    }

    func testV6KidCanSpendTheirPointsAfterMigrating() throws {
        let store = try fixtureCopy(6)
        do {
            let container = try openCurrent(store)
            let context = container.mainContext
            let kid = try XCTUnwrap(try context.fetch(FetchDescriptor<Profile>()).first { $0.id == F.kidID })
            let earned = try! Rewards.balance(for: F.kidID, in: context).earned
            XCTAssertGreaterThan(earned, 0, "the fixture's kid earned points before rewards existed")
            let reward = Reward(name: "Ice cream", emoji: "🍦", cost: earned)
            context.insert(reward)
            try context.save()
            XCTAssertNoThrow(try Rewards.redeem(reward, by: kid, in: context).get())
        }
        let reopened = try openCurrent(store)
        XCTAssertEqual(try reopened.mainContext.fetchCount(FetchDescriptor<Redemption>()), 1)
        XCTAssertEqual(try! Rewards.balance(for: F.kidID, in: reopened.mainContext).available, 0)
    }

    func testV4AnswersAndAttemptKeepTheirStats() throws {
        let container = try openCurrent(try fixtureCopy(4))
        let context = container.mainContext
        try assertSurvived(version: 4, in: container)
        let attempt = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        XCTAssertEqual(attempt.finishedAt, F.when.addingTimeInterval(120))
        XCTAssertEqual(attempt.questionCount, 3)
        XCTAssertEqual(attempt.perfectPoints, 40)
        XCTAssertEqual(attempt.quizCountryIDs, ["FRA", "ESP"])
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(sortBy: [SortDescriptor(\.answeredAt)]))
        XCTAssertEqual(answers.map(\.kindRaw), ["name", "flag"])
        let name = answers[0], flag = answers[1]
        XCTAssertEqual(name.pointsAwarded, 5, "attempt 2 earns half of 10")
        XCTAssertTrue(name.correct)
        XCTAssertEqual(name.chosenCountryID, "FRA")
        XCTAssertEqual(name.choices, ["France", "Spain", "Italy", "Peru"])
        XCTAssertEqual(name.askedAt, F.when)
        XCTAssertEqual(name.answeredAt, F.when.addingTimeInterval(7))
        XCTAssertFalse(flag.correct)
        XCTAssertEqual(flag.pointsAwarded, 0)
        XCTAssertTrue(flag.usedMultipleChoice)
        XCTAssertEqual(flag.chosenCountryID, "ESP")
    }

    // MARK: - Version 7

    /// Version 8 adds the flag help to answers. Version 7 didn't record it,
    /// so it stays unknown (nil, not "no").
    func testV7AnswersKeepTheirDataWithoutFlagHelp() throws {
        let container = try openCurrent(try fixtureCopy(7))
        try assertSurvived(version: 7, in: container)
        let answers = try container.mainContext.fetch(
            FetchDescriptor<QuizAnswer>(sortBy: [SortDescriptor(\.answeredAt)]))
        XCTAssertEqual(answers.map(\.kindRaw), ["name", "flag"])
        XCTAssertEqual(answers.first?.pointsAwarded, 7)
        XCTAssertEqual(answers.first?.attemptNumber, 2)
        XCTAssertEqual(answers.map(\.colourHintShown), [nil, nil])
        XCTAssertEqual(answers.map(\.outlineShown), [nil, nil])
    }

    func testAMigratedV7StoreSavesTheFlagHelp() throws {
        let store = try fixtureCopy(7)
        do {
            let container = try openCurrent(store)
            let context = container.mainContext
            let attempt = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
            context.insert(QuizAnswer(attempt: attempt, countryID: "ESP", kind: .flag, chosen: "ESP",
                                      chosenCountryID: "ESP", correctAnswer: "ESP", choices: [],
                                      basePoints: 20, multipleChoice: false, colourHint: true,
                                      askedAt: nil, answeredAt: F.when))
            try context.save()
        }
        let reopened = try openCurrent(store)
        let answers = try reopened.mainContext.fetch(FetchDescriptor<QuizAnswer>())
        XCTAssertEqual(answers.count, 3)
        let added = try XCTUnwrap(answers.first { $0.countryID == "ESP" })
        XCTAssertEqual(added.colourHintShown, true)
        XCTAssertEqual(added.outlineShown, false)
    }

    // MARK: - Version 5

    /// Version 6 adds the app's part credit to drawings. Version 5 drawings
    /// have none: they keep counting as all or nothing, and a parent's
    /// verdict still wins.
    func testV5DrawingsKeepTheirVerdictsWithoutPartCredit() throws {
        let container = try openCurrent(try fixtureCopy(5))
        try assertSurvived(version: 5, in: container)
        let drawings = try container.mainContext.fetch(FetchDescriptor<FlagDrawing>())
        XCTAssertEqual(Set(drawings.map(\.id)), Set(F.drawingIDs))
        let reviewed = try XCTUnwrap(drawings.first { $0.id == F.drawingIDs[0] })
        XCTAssertNil(reviewed.autoCreditPercent)
        XCTAssertEqual(reviewed.appCreditPercent, 100)
        XCTAssertEqual(reviewed.parentVerdict, false)
        XCTAssertEqual(reviewed.creditPercent, 0)
        XCTAssertEqual(reviewed.scorePercent, 88)
        XCTAssertEqual(reviewed.decoded, .freehand(FlagSketch()))
        let wrong = try XCTUnwrap(drawings.first { $0.id == F.drawingIDs[1] })
        XCTAssertEqual(wrong.appCreditPercent, 0)
        XCTAssertNil(wrong.parentVerdict)
    }

    // MARK: - Version 3

    /// Version 3 had no uniqueness rule, and version 4 adds one on
    /// (sitting, country, question). A store holding two answers to the same
    /// question has to open anyway (MiMundoMigrationPlan's custom stage drops
    /// the later duplicate): otherwise the family's data would be moved aside.
    func testV3StoreWithDuplicateAnswersStillOpens() throws {
        let container = try openCurrent(try fixtureCopy(3))
        try assertSurvived(version: 3, in: container)
        let answers = try container.mainContext.fetch(FetchDescriptor<QuizAnswer>())
        // The earliest answer to each question is kept; the duplicate is dropped.
        let france = answers.filter { $0.countryID == "FRA" }
        XCTAssertEqual(france.count, 1)
        XCTAssertEqual(france.first?.chosen, "France")
        XCTAssertEqual(france.first?.pointsAwarded, 5)
        XCTAssertTrue(answers.contains { $0.countryID == "ESP" && $0.correct && $0.pointsAwarded == 5 })
        XCTAssertEqual(answers.count, 2)
        // And the store keeps working afterwards.
        try container.mainContext.save()
    }

    func testV3AnswersGainDefaultedFields() throws {
        let container = try openCurrent(try fixtureCopy(3))
        let context = container.mainContext
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>())
        XCTAssertFalse(answers.isEmpty)
        for answer in answers {
            XCTAssertEqual(answer.choices, [])
            XCTAssertNil(answer.askedAt)
            XCTAssertNil(answer.chosenCountryID)
        }
        let attempt = try XCTUnwrap(try context.fetch(FetchDescriptor<QuizAttempt>()).first)
        XCTAssertEqual(attempt.quizCountryIDs, [])
        XCTAssertEqual(attempt.questionCount, 0)
        XCTAssertEqual(attempt.perfectPoints, 0)
        // Version 5 adds only the drawings table, empty.
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FlagDrawing>()), 0)
    }

    // MARK: - After migrating

    func testMigratedStoreAcceptsNewWritesAndReopens() throws {
        let store = try fixtureCopy(4)
        do {
            let container = try openCurrent(store)
            let context = container.mainContext
            context.insert(FlagDrawing(answerID: UUID(), profileID: F.kidID, countryID: "FRA",
                                       content: .freehand(FlagSketch()), scorePercent: 90,
                                       autoCorrect: true, drawnAt: F.when))
            try context.save()
        }
        let reopened = try openCurrent(store)
        XCTAssertEqual(try reopened.mainContext.fetchCount(FetchDescriptor<FlagDrawing>()), 1)
        try assertSurvived(version: 4, in: reopened)
    }

    // MARK: - A store from a newer app

    func testStoreChecksTellNewerFromUnreadable() throws {
        XCTAssertEqual(Persistence.check(storeAt: directory.appendingPathComponent("none.store")), .usable)
        XCTAssertEqual(Persistence.check(storeAt: try fixtureCopy(4)), .usable)
        let garbage = directory.appendingPathComponent("garbage.store")
        try Data("not a database".utf8).write(to: garbage)
        XCTAssertEqual(Persistence.check(storeAt: garbage), .unreadable)
        XCTAssertEqual(Persistence.check(storeAt: try futureStore()), .newerVersion)
    }

    /// Installing an older build over newer data (e.g. a test build of an
    /// earlier PR) must not move the family's data aside.
    func testNewerStoreIsLeftAloneNotMovedAside() throws {
        let store = try futureStore()
        let before = try Data(contentsOf: store)
        let defaults = try scratchDefaults()

        let container = Persistence.makeContainer(at: store, defaults: defaults)

        XCTAssertTrue(Persistence.savedDataIsNewer)
        XCTAssertNil(defaults.object(forKey: Persistence.movedAsideKey), "nothing was moved aside")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .contains { $0.contains("unreadable") })
        XCTAssertEqual(try Data(contentsOf: store), before, "the newer data is untouched")
        // The app runs on an empty, unsaved store meanwhile.
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Profile>()), 0)
    }

    /// A store written by a schema this build doesn't know: today's models
    /// plus one more, as a future version might add.
    private func futureStore() throws -> URL {
        let url = directory.appendingPathComponent("future.store")
        let schema = Schema(CurrentSchema.models + [FutureModel.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        container.mainContext.insert(Profile(name: "From the future", emoji: "🚀", role: .parent))
        try container.mainContext.save()
        try withExtendedLifetime(container) { try finishWriting(url) }
        return url
    }

    /// Moves everything saved so far into the store file itself. SQLite keeps
    /// new rows in a side file (`-wal`) and otherwise moves them over when the
    /// container closes, which can be after a test has read the file.
    private func finishWriting(_ store: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(store.path, &database), SQLITE_OK)
        sqlite3_busy_timeout(database, 5_000)
        // Until it has read something, a connection doesn't know there's a side
        // file, and the call below does nothing (and leaves `left` at -1).
        XCTAssertEqual(sqlite3_exec(database, "SELECT count(*) FROM sqlite_master", nil, nil, nil), SQLITE_OK)
        var left: Int32 = -1
        let result = sqlite3_wal_checkpoint_v2(database, nil, SQLITE_CHECKPOINT_TRUNCATE, &left, nil)
        XCTAssertEqual(result, SQLITE_OK, "couldn't finish writing the store")
        XCTAssertEqual(left, 0, "the side file still has rows")
    }

    // MARK: - A store that can't be opened

    /// A throwaway `UserDefaults` for the moved-aside flag, removed after the test.
    private func scratchDefaults() throws -> UserDefaults {
        let name = "migration-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testUnreadableStoreIsMovedAsideNotDeleted() throws {
        let store = directory.appendingPathComponent("default.store")
        let garbage = Data("not a database".utf8)
        try garbage.write(to: store)
        let defaults = try scratchDefaults()

        let container = Persistence.makeContainer(at: store, defaults: defaults)

        // The parent is told (parent home shows it)...
        XCTAssertNotNil(defaults.object(forKey: Persistence.movedAsideKey))
        // ...the old file is kept next to the new store, untouched...
        let aside = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("default.store.unreadable-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(aside[0])), garbage)
        // ...and the app starts fresh, with a store that works.
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Profile>()), 0)
        container.mainContext.insert(Profile(name: "New", emoji: "🐢", role: .parent))
        try container.mainContext.save()
    }

    func testReadableStoreIsNeverMovedAside() throws {
        let store = try fixtureCopy(4)
        let defaults = try scratchDefaults()
        let container = Persistence.makeContainer(at: store, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: Persistence.movedAsideKey))
        try assertSurvived(version: 4, in: container)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .contains { $0.contains("unreadable") })
    }
}

/// Stands in for a model a later version of the app adds.
@Model
final class FutureModel {
    var name: String
    init(name: String) { self.name = name }
}
