import Foundation
import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// The parent stats' wiring (§5.2): how stored rows become the Rust core's
/// records. The rules themselves are tested in core/src/stats.rs.
@MainActor
final class KidStatsDataTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }
    private let now = TestSupport.morning
    private let seconds = Int64(TestSupport.morning.timeIntervalSince1970)

    override func setUp() async throws {
        family = try Family()
    }

    private func sitting(_ profile: Profile? = nil, quiz: QuizSet? = nil, run: Int = 1,
                         number: Int = 1) -> QuizAttempt {
        let quiz = quiz ?? family.fetchAll(QuizSet.self).first ?? family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: profile ?? family.kid, quiz: quiz, run: run,
                                  day: Attendance.today(now: now), number: number,
                                  startedAt: now, targets: [])
        context.insert(attempt)
        return attempt
    }

    /// Saves one answer; `credit` 100 is right, 0 wrong, in between so close.
    @discardableResult
    private func answer(_ attempt: QuizAttempt, _ country: String = "FRA", kind: QuestionKind = .name,
                        credit: Int = 100, picked: String? = nil, multipleChoice: Bool = false,
                        colourHint: Bool = false, outlineShown: Bool = false) -> QuizAnswer {
        let answer = QuizAnswer(attempt: attempt, countryID: country, kind: kind, chosen: "x",
                                chosenCountryID: picked, correctAnswer: "y", choices: [],
                                basePoints: 20, multipleChoice: multipleChoice, creditPercent: credit,
                                colourHint: colourHint, outlineShown: outlineShown,
                                askedAt: nil, answeredAt: now)
        context.insert(answer)
        return answer
    }

    private func addDrawing(for answer: QuizAnswer, _ content: FlagDrawingContent = .freehand(FlagSketch()),
                         credit: Int = 0) -> FlagDrawing {
        let drawing = FlagDrawing(answerID: answer.id, profileID: answer.profileID,
                                  countryID: answer.countryID, content: content, scorePercent: 60,
                                  autoCorrect: false, autoCreditPercent: credit, drawnAt: now)
        context.insert(drawing)
        return drawing
    }

    private func load() throws -> KidStatsData {
        try context.save()
        return try KidStatsData.load(kidID: family.kid.id, in: context)
    }

    // MARK: - Records

    func testRecordsCarryEveryField() throws {
        let attempt = sitting(number: 2)
        let flag = answer(attempt, kind: .flag, credit: 0, picked: "ESP", multipleChoice: true,
                          colourHint: true, outlineShown: true)
        let records = KidStatsData.records(answers: [flag], attempts: [attempt], drawn: [:])
        XCTAssertEqual(records, [
            StatsAnswer(countryId: "FRA", kind: .flag, round: "\(attempt.quizSetID.uuidString)#1",
                        attemptNumber: 2, right: false, soClose: false, pickedCountryId: "ESP",
                        pickedFromFour: true, coloursShown: true, outlineShown: true, answeredAt: seconds),
        ])
    }

    func testNameAndCapitalRecordsHaveNoFlagHelp() {
        let attempt = sitting()
        let answers = [answer(attempt), answer(attempt, kind: .capital)]
        let drawn = KidStatsData.Drawn(creditPercent: 100, coloursShown: true)
        let byAnswer = [answers[0].id: drawn, answers[1].id: drawn]
        let records = KidStatsData.records(answers: answers, attempts: [attempt], drawn: byAnswer)
        XCTAssertEqual(records.map(\.kind), [.name, .capital])
        XCTAssertEqual(records.map(\.right), [true, true])
        XCTAssertEqual(records.map(\.pickedFromFour), [false, false])
        XCTAssertEqual(records.map(\.coloursShown), [nil, nil])
        XCTAssertEqual(records.map(\.outlineShown), [nil, nil])
    }

    func testSittingsOfOneQuizInOneRunShareARound() {
        let europe = family.addQuiz("Europe")
        let other = family.addQuiz("Other")
        let attempts = [sitting(quiz: europe), sitting(quiz: europe, number: 2),
                        sitting(quiz: europe, run: 2), sitting(quiz: other)]
        let answers = attempts.map { answer($0) }
        let rounds = KidStatsData.records(answers: answers, attempts: attempts, drawn: [:]).map(\.round)
        XCTAssertEqual(rounds[0], rounds[1])
        XCTAssertEqual(Set(rounds).count, 3, "another run or quiz is another round")
    }

    func testAnAnswerWithNoSittingIsARoundOfItsOwn() {
        let attempt = sitting()
        let orphan = answer(attempt)
        let records = KidStatsData.records(answers: [orphan], attempts: [], drawn: [:])
        XCTAssertEqual(records.map(\.round), [attempt.id.uuidString])
    }

    func testUnknownKindsAreSkipped() {
        let attempt = sitting()
        let unknown = answer(attempt)
        unknown.kindRaw = "river"
        let known = answer(attempt, "ESP")
        let records = KidStatsData.records(answers: [unknown, known], attempts: [attempt], drawn: [:])
        XCTAssertEqual(records.map(\.countryId), ["ESP"])
    }

    func testSoCloseIsAPartlyRightDrawingThatIsNotRight() {
        let attempt = sitting()
        let part = answer(attempt, "FRA", kind: .flag, credit: 75)
        let none = answer(attempt, "ESP", kind: .flag, credit: 0)
        let right = answer(attempt, "DEU", kind: .flag)
        let partly = KidStatsData.Drawn(creditPercent: 75, coloursShown: false)
        let wrong = KidStatsData.Drawn(creditPercent: 0, coloursShown: false)
        let drawn = [part.id: partly, none.id: wrong, right.id: partly]
        let records = KidStatsData.records(answers: [part, none, right], attempts: [attempt], drawn: drawn)
        XCTAssertEqual(records.map(\.soClose), [true, false, false])
        XCTAssertEqual(records.map(\.right), [false, false, true])
    }

    func testRecordedHelpWinsOverTheDrawings() {
        let attempt = sitting()
        let flag = answer(attempt, kind: .flag)
        let drawn = KidStatsData.Drawn(creditPercent: 100, coloursShown: true)
        let records = KidStatsData.records(answers: [flag], attempts: [attempt], drawn: [flag.id: drawn])
        XCTAssertEqual(records.map(\.coloursShown), [false])
        XCTAssertEqual(records.map(\.outlineShown), [false])
    }

    func testAnOldPickedFromFourFlagHasUnknownHelpNotNone() {
        let attempt = sitting()
        let flag = answer(attempt, kind: .flag, multipleChoice: true)
        flag.colourHintShown = nil
        flag.outlineShown = nil
        let records = KidStatsData.records(answers: [flag], attempts: [attempt], drawn: [:])
        XCTAssertEqual(records.map(\.pickedFromFour), [true])
        XCTAssertEqual(records.map(\.coloursShown), [nil])
        XCTAssertEqual(records.map(\.outlineShown), [nil])
    }

    // MARK: - Loading

    func testLoadReadsOnlyThisKidsRows() throws {
        let sibling = Profile(name: "Sib", emoji: "🐸", role: .child)
        context.insert(sibling)
        let mine = answer(sitting())
        answer(sitting(sibling), "DEU")
        answer(sitting(family.parent), "ESP")
        let reward = Reward(name: "Sticker", emoji: "🎁", cost: 30, createdAt: now)
        context.insert(reward)
        let undone = Redemption(profileID: family.kid.id, reward: reward, redeemedAt: now)
        undone.cancelledAt = now
        context.insert(Redemption(profileID: family.kid.id, reward: reward, redeemedAt: now))
        context.insert(undone)
        context.insert(Redemption(profileID: sibling.id, reward: reward, redeemedAt: now))
        let today = Attendance.today(now: now)
        context.insert(Visit(childID: family.kid.id, day: today, firstOpenedAt: now))
        context.insert(Visit(childID: sibling.id, day: today - 1, firstOpenedAt: now))

        let data = try load()

        XCTAssertEqual(data.answers.map(\.countryId), ["FRA"])
        XCTAssertEqual(data.earned, [EarnedPoints(points: Int64(mine.pointsAwarded), at: seconds)])
        let bought = SpentPoints(purchase: Purchase(cost: 30, cancelled: false), at: seconds)
        let cancelled = SpentPoints(purchase: Purchase(cost: 30, cancelled: true), at: seconds)
        XCTAssertEqual(data.spent.count, 2)
        XCTAssertEqual(Set(data.spent), [bought, cancelled])
        XCTAssertEqual(data.visitDays, [today])
    }

    func testAParentsVerdictChangesRightAndSoClose() throws {
        let flag = answer(sitting(), kind: .flag, credit: 75)
        let drawing = addDrawing(for: flag, credit: 75)

        var record = try XCTUnwrap(try load().answers.first)
        XCTAssertFalse(record.right)
        XCTAssertTrue(record.soClose)

        XCTAssertTrue(DrawingReview.setVerdict(true, on: drawing, in: context))
        record = try XCTUnwrap(try load().answers.first)
        XCTAssertTrue(record.right)
        XCTAssertFalse(record.soClose)

        XCTAssertTrue(DrawingReview.setVerdict(false, on: drawing, in: context))
        record = try XCTUnwrap(try load().answers.first)
        XCTAssertFalse(record.right)
        XCTAssertFalse(record.soClose)
    }

    /// Answers from before version 8: the drawing is the only record of the
    /// colour hint, and nothing says when the outline wasn't used, so it's
    /// never counted (one "yes" alone would read as "always").
    func testOldDrawingsSayWhatHelpWasShown() throws {
        let attempt = sitting()
        let hinted = answer(attempt, "FRA", kind: .flag)
        let traced = answer(attempt, "ESP", kind: .flag)
        for old in [hinted, traced] {
            old.colourHintShown = nil
            old.outlineShown = nil
        }
        var sketch = FlagSketch()
        sketch.colourHint = true
        _ = addDrawing(for: hinted, .freehand(sketch))
        _ = addDrawing(for: traced, .outline(layout: "v3", painted: [], strokes: []))

        let records = try load().answers.sorted { $0.countryId < $1.countryId }

        XCTAssertEqual(records.map(\.countryId), ["ESP", "FRA"])
        XCTAssertEqual(records.map(\.coloursShown), [false, true])
        XCTAssertEqual(records.map(\.outlineShown), [nil, nil])
    }

    /// The quick look at the colour hint agrees with decoding the drawing.
    func testTheColourHintIsReadFromTheSavedDrawing() throws {
        let attempt = sitting()
        var hinted = FlagSketch(strokes: [FlagStroke(color: "red", points: [.zero])], widths: [0.03])
        hinted.colourHint = true
        let contents: [(FlagDrawingContent, Bool)] = [
            (.freehand(hinted), true), (.freehand(FlagSketch()), false),
            (.outline(layout: "v3", painted: [], strokes: []), false),
        ]
        for (content, shown) in contents {
            let drawing = addDrawing(for: answer(attempt, kind: .flag), content)
            XCTAssertEqual(drawing.decoded, content)
            XCTAssertEqual(drawing.usedColourHint, shown)
        }
        // From before the colour hint, and one that can't be read.
        let old = addDrawing(for: answer(attempt, kind: .flag))
        old.content = Data(#"{"freehand":{"_0":{"strokes":[]}}}"#.utf8)
        XCTAssertNotNil(old.decoded)
        XCTAssertFalse(old.usedColourHint)
        old.content = Data()
        XCTAssertFalse(old.usedColourHint)
    }

    // MARK: - Playing

    func testFlagAnswersRecordTheHelpShownAndOthersDoNot() async throws {
        let atlas = try await TestSupport.atlas()
        let france = try XCTUnwrap(atlas.countries.first { $0.meta.id == "FRA" })
        let spain = try XCTUnwrap(atlas.countries.first { $0.meta.id == "ESP" })
        let quiz = family.addQuiz("Two", ["FRA", "ESP"], flag: true)
        let attempt = sitting(quiz: quiz)
        func record(_ kind: QuestionKind, _ country: AtlasCountry, multipleChoice: Bool = false,
                    outline: Bool) throws -> QuizAnswer {
            try XCTUnwrap(QuizPlay.record("x", correctAnswer: "y", kind: kind, country: country,
                                          chosenCountry: nil, choices: [], multipleChoice: multipleChoice,
                                          colourHint: true, outlineShown: outline, quiz: quiz,
                                          attempt: attempt, askedAt: nil, in: context, now: now))
        }

        let drawn = try record(.flag, france, outline: true)
        let picked = try record(.flag, spain, multipleChoice: true, outline: false)
        XCTAssertEqual(drawn.colourHintShown, true)
        XCTAssertEqual(drawn.outlineShown, true)
        XCTAssertEqual(picked.colourHintShown, true)
        XCTAssertEqual(picked.outlineShown, false)

        for kind in [QuestionKind.name, .capital] {
            let other = try record(kind, france, outline: true)
            XCTAssertNil(other.colourHintShown, kind.rawValue)
            XCTAssertNil(other.outlineShown, kind.rawValue)
        }
    }

    func testMissedThenRightIsPickedUpOnTryTwo() async throws {
        let atlas = try await TestSupport.atlas()
        let france = try XCTUnwrap(atlas.countries.first { $0.meta.id == "FRA" })
        let quiz = family.addQuiz("France")
        let targets = QuizTarget.all(for: quiz, in: atlas)
        for (chosen, time) in [("Spain", now), ("France", now.addingTimeInterval(60))] {
            let attempt = try XCTUnwrap(QuizPlay.begin(quiz, targets: targets, for: family.kid,
                                                       in: context, now: time))
            XCTAssertNotNil(QuizPlay.record(chosen, correctAnswer: "France", kind: .name, country: france,
                                            chosenCountry: nil, choices: [], quiz: quiz, attempt: attempt,
                                            askedAt: nil, in: context, now: time))
            QuizPlay.finish(attempt, in: context, now: time)
        }

        let stats = try load().stats(in: .everywhere, of: StatsPlaces(atlas: atlas), window: .allTime,
                                     today: Attendance.today(now: now))

        let country = try XCTUnwrap(stats.countries.first { $0.countryId == "FRA" })
        let rounds = try XCTUnwrap(country.kinds.first).rounds
        XCTAssertEqual(rounds.map(\.tries), [[.missed, .right]])
        XCTAssertEqual(rounds.map(\.label), [.pickedUp(onTry: 2)])
    }

    // MARK: - Places

    private func statsAnswer(_ country: String, at time: Int64) -> StatsAnswer {
        StatsAnswer(countryId: country, kind: .name, round: "r", attemptNumber: 1, right: true,
                    soClose: false, pickedCountryId: nil, pickedFromFour: false, coloursShown: nil,
                    outlineShown: nil, answeredAt: time)
    }

    func testPlacesListContinentsAndTheirCountries() async throws {
        let places = StatsPlaces(atlas: try await TestSupport.atlas())
        XCTAssertEqual(Array(places.continents.prefix(6)),
                       ["Africa", "North America", "South America", "Asia", "Europe", "Oceania"])
        XCTAssertEqual(Set(places.continents).count, places.continents.count)

        let europe = places.regions(on: "Europe").flatMap(\.countries).map(\.meta.id)
        XCTAssertTrue(europe.contains("FRA"))
        XCTAssertEqual(places.countries(in: .continent("Europe")).map(\.id), europe)

        let everywhere = places.countries(in: .everywhere)
        XCTAssertEqual(everywhere.count, places.regions.map(\.countries.count).reduce(0, +))
        XCTAssertTrue(everywhere.contains { $0.id == "FRA" && $0.independent })
        XCTAssertTrue(everywhere.contains { !$0.independent }, "territories are passed too")
    }

    func testPlacesOpenOnTheRegionAnsweredMostRecently() async throws {
        let places = StatsPlaces(atlas: try await TestSupport.atlas())
        let japan = try XCTUnwrap(places.regions.first { $0.countries.contains { $0.meta.id == "JPN" } })
        let answers = [statsAnswer("JPN", at: 200), statsAnswer("FRA", at: 100)]
        XCTAssertEqual(places.latest(for: answers), .region(japan.name))
        XCTAssertEqual(places.latest(for: []), .everywhere)
    }

    func testTheMapShowsThePlaceAndTheWholeWorldForEverywhere() async throws {
        let atlas = try await TestSupport.atlas()
        let places = StatsPlaces(atlas: atlas)
        let france = try XCTUnwrap(atlas.countries.first { $0.meta.id == "FRA" })
        XCTAssertNil(places.mapRect(of: .everywhere))
        let europe = try XCTUnwrap(places.mapRect(of: .continent("Europe")))
        XCTAssertTrue(europe.insetBy(dx: -0.01, dy: -0.01).contains(france.mainBounds))
    }
}
