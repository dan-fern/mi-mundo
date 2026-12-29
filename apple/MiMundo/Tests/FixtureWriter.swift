import Foundation
import SQLite3
import SwiftData
import XCTest
@testable import MiMundo

/// Writes the migration fixtures (`Fixtures/v1.store` … `v10.store`): one real
/// store per shipped schema version. They are committed as binaries and
/// never regenerated for an old version, so that editing a model in place
/// (instead of adding a new schema version) makes the migration tests fail
/// the way a real iPad's old store would. Only a NEW version's fixture is
/// ever written: add a `case`, run `testWriteFixtures` once with
///
///     TEST_RUNNER_WRITE_FIXTURES_TO=$PWD/apple/MiMundo/Tests/Fixtures \
///       xcodebuild test -only-testing:MiMundoTests/MigrationTests/testWriteFixtures …
///
/// and commit the new file. (v1–v4 were written from the app's models at
/// the time version 5 was added, which only added a model; v5 when version
/// 6 added part credit to drawings; v6 when version 7 added the rewards
/// shop; v7 when version 8 added the flag help to answers; v8 when version 9
/// added the language question to quizzes; v9 when version 10 added what a
/// sitting asks and the flag help shown in it; v10 when version 11 added
/// quizzes that are played once.)
enum FixtureWriter {
    static let parentID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    static let kidID = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
    static let quizID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    static let attemptID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
    static let drawingIDs = [UUID(uuidString: "00000000-0000-0000-0000-0000000000E1")!,
                             UUID(uuidString: "00000000-0000-0000-0000-0000000000E2")!]
    /// What the version 10 store's unfinished sitting asks.
    static let missedOnes = ["FRA|name", "FRA|capital", "FRA|flag", "ESP|name"]
    static let day: Int32 = 20_000
    static let when = Date(timeIntervalSince1970: 1_768_392_000)

    @MainActor
    static func write(version: Int, to url: URL) throws {
        let schemas: [any VersionedSchema.Type] = [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self,
                                                   SchemaV5.self, SchemaV6.self, SchemaV7.self, SchemaV8.self, SchemaV9.self,
                                                   SchemaV10.self]
        let schema = Schema(versionedSchema: schemas[version - 1])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = container.mainContext
        let parent = Profile(name: "Mama", emoji: "🦊", role: .parent, createdAt: when)
        parent.id = parentID
        parent.pinSalt = Data([1, 2, 3])
        parent.pinHash = Data([4, 5, 6])
        let kid = Profile(name: "Kid", emoji: "🐼", role: .child, createdAt: when)
        kid.id = kidID
        context.insert(parent)
        context.insert(kid)
        context.insert(Visit(childID: kidID, day: day, firstOpenedAt: when))
        context.insert(Session(profile: kid, day: day, startedAt: when))
        if version >= 2 {
            var draft = QuizDraft()
            draft.title = "Europe"
            draft.countryIDs = ["FRA", "ESP"]
            draft.asksFlag = true
            if version >= 9 {
                draft.asksLanguage = true
                draft.languagePoints = 6
                // The quiz model as versions 9 and 10 stored it.
                let quiz = SchemaV9.QuizSet(draft: draft, position: 0, createdBy: parentID, createdAt: when)
                quiz.id = quizID
                context.insert(quiz)
            } else {
                // The quiz model as versions 2 to 8 stored it.
                let quiz = SchemaV2.QuizSet(draft: draft, position: 0, createdBy: parentID, createdAt: when)
                quiz.id = quizID
                context.insert(quiz)
            }
            context.insert(QueueRecord(.init(current: quizID.uuidString, position: 0, run: 3, day: day,
                                             attemptedByKid: true, started: true)))
        }
        if version == 3 {
            context.insert(SchemaV3.QuizAttempt(id: attemptID, profileID: kidID, roleRaw: "child", quizSetID: quizID,
                                                run: 3, day: day, number: 2, startedAt: when))
            func answer(_ chosen: String, correct: Bool, points: Int, at time: Date) -> SchemaV3.QuizAnswer {
                SchemaV3.QuizAnswer(id: UUID(), attemptID: attemptID, profileID: kidID, countryID: "FRA",
                                    kindRaw: "name", chosen: chosen, correctAnswer: "France", correct: correct,
                                    basePoints: 10, attemptNumber: 2, usedMultipleChoice: false,
                                    pointsAwarded: points, answeredAt: time)
            }
            context.insert(answer("France", correct: true, points: 5, at: when))
            // Version 3 had no uniqueness rule, so a store could hold a second
            // answer to the same question (same sitting, country and kind).
            context.insert(answer("Spain", correct: false, points: 0, at: when.addingTimeInterval(30)))
            context.insert(SchemaV3.QuizAnswer(id: UUID(), attemptID: attemptID, profileID: kidID, countryID: "ESP",
                                               kindRaw: "name", chosen: "Spain", correctAnswer: "Spain",
                                               correct: true, basePoints: 10, attemptNumber: 2,
                                               usedMultipleChoice: false, pointsAwarded: 5, answeredAt: when))
        }
        if version >= 8 {
            try writeUnfinishedSitting(version: version, by: kid, in: context)
        }
        if (4...7).contains(version) {
            let attempt = SchemaV4.QuizAttempt(id: attemptID, profileID: kidID, roleRaw: "child", quizSetID: quizID,
                                               run: 3, day: day, number: 2, startedAt: when,
                                               quizCountryIDs: ["FRA", "ESP"], questionCount: 3, perfectPoints: 40)
            attempt.finishedAt = when.addingTimeInterval(120)
            context.insert(attempt)
            context.insert(SchemaV4.QuizAnswer(attemptID: attemptID, profileID: kidID, countryID: "FRA", kindRaw: "name",
                                               chosen: "France", chosenCountryID: "FRA", correctAnswer: "France",
                                               correct: true, choices: ["France", "Spain", "Italy", "Peru"],
                                               basePoints: 10, attemptNumber: 2, usedMultipleChoice: false,
                                               pointsAwarded: 7, askedAt: when, answeredAt: when.addingTimeInterval(7)))
            let flag = SchemaV4.QuizAnswer(attemptID: attemptID, profileID: kidID, countryID: "FRA", kindRaw: "flag",
                                           chosen: "ESP", chosenCountryID: "ESP", correctAnswer: "FRA",
                                           correct: false, choices: ["FRA", "ESP"], basePoints: 20,
                                           attemptNumber: 2, usedMultipleChoice: true, pointsAwarded: 0,
                                           askedAt: when, answeredAt: when.addingTimeInterval(30))
            context.insert(flag)
            if version == 5 {
                // Two drawings: one the app marked right that a parent marked
                // wrong, one the app marked wrong. Version 5 had no part credit.
                let content = try JSONEncoder().encode(FlagDrawingContent.freehand(FlagSketch()))
                let reviewed = SchemaV5.FlagDrawing(id: drawingIDs[0], answerID: flag.id, profileID: kidID,
                                                    countryID: "FRA", methodRaw: "freehand", content: content,
                                                    scorePercent: 88, autoCorrect: true, drawnAt: when)
                reviewed.parentVerdict = false
                reviewed.reviewedAt = when.addingTimeInterval(3600)
                context.insert(reviewed)
                context.insert(SchemaV5.FlagDrawing(id: drawingIDs[1], answerID: UUID(), profileID: kidID,
                                                    countryID: "FRA", methodRaw: "freehand", content: content,
                                                    scorePercent: 20, autoCorrect: false, drawnAt: when))
            }
            if version >= 6 {
                // Version 6 added part credit: a mirror image the app gave
                // three quarters, and a right one a parent marked wrong.
                let content = FlagDrawingContent.freehand(FlagSketch())
                let mirrored = SchemaV6.FlagDrawing(answerID: flag.id, profileID: kidID, countryID: "FRA",
                                                    content: content, scorePercent: 30, autoCorrect: false,
                                                    autoCreditPercent: 75, drawnAt: when)
                mirrored.id = drawingIDs[0]
                context.insert(mirrored)
                let overturned = SchemaV6.FlagDrawing(answerID: UUID(), profileID: kidID, countryID: "FRA",
                                                      content: content, scorePercent: 90, autoCorrect: true,
                                                      autoCreditPercent: 100, drawnAt: when)
                overturned.id = drawingIDs[1]
                overturned.parentVerdict = false
                overturned.reviewedAt = when.addingTimeInterval(3600)
                context.insert(overturned)
            }
            if version == 7 {
                let reward = SchemaV7.Reward(name: "Sticker", emoji: "🎁", cost: 5, createdAt: when)
                context.insert(reward)
                context.insert(SchemaV7.Redemption(profileID: kidID, reward: reward,
                                                   redeemedAt: when.addingTimeInterval(7200)))
            }
        }
        try context.save()
        try checkpoint(url)
    }

    /// Versions 8 to 10: a kid half-way through a sitting (France answered, Spain
    /// still to do), a nearly right drawing with both kinds of flag help,
    /// and something bought in the shop.
    @MainActor
    private static func writeUnfinishedSitting(version: Int, by kid: Profile, in context: ModelContext) throws {
        if version < 10 {
            context.insert(SchemaV4.QuizAttempt(id: attemptID, profileID: kidID, roleRaw: "child", quizSetID: quizID,
                                                run: 3, day: day, number: 2, startedAt: when,
                                                quizCountryIDs: ["FRA", "ESP"], questionCount: 6, perfectPoints: 70))
        }
        // Answers take their sitting's ids and number from today's model;
        // before version 10 this one is never saved.
        let quiz = QuizSet(draft: QuizDraft(), position: 0, createdBy: nil)
        quiz.id = quizID
        let attempt = QuizAttempt(profile: kid, quiz: quiz, run: 3, day: day, number: 2, startedAt: when, targets: [])
        attempt.id = attemptID
        if version >= 10 {
            // Trying the missed ones, with the flag's colours shown. Here
            // it is saved: version 10's own model.
            attempt.askedQuestions = missedOnes
            attempt.coloursShownFor = ["FRA"]
            attempt.quizCountryIDs = ["FRA", "ESP"]
            attempt.questionCount = 4
            attempt.perfectPoints = 45
            context.insert(attempt)
        }
        context.insert(SchemaV8.QuizAnswer(attempt: attempt, countryID: "FRA", kind: .name, chosen: "France",
                                           chosenCountryID: "FRA", correctAnswer: "France",
                                           choices: ["France", "Spain", "Italy", "Peru"], basePoints: 10,
                                           multipleChoice: false, askedAt: when,
                                           answeredAt: when.addingTimeInterval(7)))
        context.insert(SchemaV8.QuizAnswer(attempt: attempt, countryID: "FRA", kind: .capital, chosen: "Madrid",
                                           chosenCountryID: "ESP", correctAnswer: "Paris",
                                           choices: ["Paris", "Madrid", "Rome", "Lima"], basePoints: 10,
                                           multipleChoice: false, askedAt: when,
                                           answeredAt: when.addingTimeInterval(20)))
        let flag = SchemaV8.QuizAnswer(attempt: attempt, countryID: "FRA", kind: .flag, chosen: "freehand:30%",
                                       chosenCountryID: nil, correctAnswer: "freehand", choices: [],
                                       basePoints: 15, multipleChoice: false, isCorrect: false, creditPercent: 75,
                                       colourHint: true, outlineShown: true, askedAt: when,
                                       answeredAt: when.addingTimeInterval(60))
        context.insert(flag)
        let drawing = SchemaV6.FlagDrawing(answerID: flag.id, profileID: kidID, countryID: "FRA",
                                           content: .freehand(FlagSketch()), scorePercent: 30, autoCorrect: false,
                                           autoCreditPercent: 75, drawnAt: when)
        drawing.id = drawingIDs[0]
        context.insert(drawing)
        let other = SchemaV6.FlagDrawing(answerID: UUID(), profileID: kidID, countryID: "FRA",
                                         content: .freehand(FlagSketch()), scorePercent: 20, autoCorrect: false,
                                         autoCreditPercent: 0, drawnAt: when)
        other.id = drawingIDs[1]
        context.insert(other)
        let reward = SchemaV7.Reward(name: "Sticker", emoji: "🎁", cost: 5, createdAt: when)
        context.insert(reward)
        context.insert(SchemaV7.Redemption(profileID: kidID, reward: reward,
                                           redeemedAt: when.addingTimeInterval(7200)))
    }

    /// Folds the write-ahead log into the main file and removes the side
    /// files, so each fixture is one self-contained file.
    private static func checkpoint(_ url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }
}
