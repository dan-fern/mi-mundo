import MiMundoCore
import XCTest
@testable import MiMundo

/// One call per function the Rust core exports, checking the answer comes
/// back through the generated bindings intact (types, strings, byte buffers,
/// records, optionals and errors). The Rust tests cover the logic; this only
/// catches a bindings change drifting silently.
final class UniFFISmokeTests: XCTestCase {
    private func resource(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: ext))
        return try Data(contentsOf: url)
    }

    func testCoreVersion() {
        XCTAssertFalse(coreVersion().isEmpty)
    }

    func testAttendance() {
        XCTAssertGreaterThan(attendanceMax(), 0)
        XCTAssertEqual(attendanceLevel(daysOpenedLast7: 0), 0)
        let days: [Int32] = [98, 99, 100]
        XCTAssertEqual(daysPlayedLast7(visitDays: days, today: 100), 3)
        XCTAssertEqual(dayStreak(visitDays: days, today: 100), 3)
        XCTAssertEqual(attendanceLevelFor(visitDays: days, today: 100), attendanceLevel(daysOpenedLast7: 3))
        let summary = attendanceSummary(visitDays: days, today: 100)
        XCTAssertEqual(summary.daysPlayedLast7, 3)
        XCTAssertEqual(summary.streak, 3)
        XCTAssertEqual(summary.maxLevel, attendanceMax())
        XCTAssertEqual(summary.level, attendanceLevelFor(visitDays: days, today: 100))
    }

    func testPersonalBoard() {
        XCTAssertEqual(bestDayStreak(visitDays: [90, 91, 92, 98, 100], today: 100), 3)
        let answer = BoardAnswer(countryId: "FRA", area: "Western Europe", continent: "Europe",
                                 creditPercent: 100, attemptNumber: 1, points: 10,
                                 answeredAt: 1_768_392_000)
        let board = personalBoard(answers: Array(repeating: answer, count: 3), visitDays: [],
                                  today: gameDay(unixSeconds: 1_768_392_000))
        XCTAssertEqual(board.pointsEver, 30)
        XCTAssertEqual(board.strongestCountries.first?.key, "FRA")
        XCTAssertEqual(board.strongestCountries.first?.stars, 3)
    }

    func testGameDays() {
        // Wednesday 14 Jan 2026, 7 am ET; 11 pm ET that night starts the next game day.
        let day = gameDay(unixSeconds: 1_768_392_000)
        XCTAssertEqual(gameDayLabel(day: day), "2026-01-14")
        XCTAssertEqual(gameDay(unixSeconds: 1_768_392_000 + 16 * 3600), day + 1)
        XCTAssertEqual(gameDayLabel(day: 0), "1970-01-01")
    }

    func testFlagOutlineFunctions() {
        XCTAssertEqual(flagLayoutRegions(layout: "v3"), 3)
        XCTAssertEqual(flagLayoutRegions(layout: "nope"), 0)
        XCTAssertEqual(flagPalette().first, "red")
        XCTAssertTrue(flagColoursMatch(expected: "blue", painted: "lightblue"))
        XCTAssertFalse(flagColoursMatch(expected: "green", painted: "red"))
        let choices = flagLayoutChoices(correct: "v3", seed: 7)
        XCTAssertEqual(choices.count, 6)
        XCTAssertTrue(choices.contains("v3"))
        XCTAssertEqual(choices, flagLayoutChoices(correct: "v3", seed: 7))
        let grade = gradeFlagOutline(layout: "v3", colors: ["blue", "white", "red"],
                                     chosenLayout: "v3", painted: ["blue", "white", "blue"])
        XCTAssertTrue(grade.layoutRight)
        XCTAssertFalse(grade.correct)
        XCTAssertEqual(grade.regionsRight, [true, true, false])
    }

    func testFreehandFunctions() {
        let rgba = Data([255, 255, 255, 255, 0, 0, 0, 255, 9, 9, 9, 0])
        let classified = classifyPixels(rgba: rgba)
        XCTAssertEqual(classified.count, 3)
        XCTAssertEqual(classified.last, 255) // transparent: blank
        let flag = Data([6, 6, 7, 7, 0, 0, 6, 6, 7, 7, 0, 0])
        let good = gradeFreehand(flag: "fr", reference: flag, mainColours: flagMainColours(picture: flag),
                                 drawing: flag, outline: Data(), width: 6, height: 2)
        XCTAssertTrue(good.correct)
        XCTAssertEqual(good.scorePercent, 100)
        XCTAssertEqual(good.wrongCells.count, 12)
        let blank = gradeFreehand(flag: "fr", reference: flag, mainColours: flagMainColours(picture: flag),
                                  drawing: Data(repeating: 255, count: 12),
                                  outline: Data(), width: 6, height: 2)
        XCTAssertFalse(blank.correct)
    }

    func testMapFunctions() throws {
        let origin = project(lonDeg: 0, latDeg: 0)
        XCTAssertTrue(origin.x.isFinite && origin.y.isFinite)
        XCTAssertFalse(worldOutline().isEmpty)
        let features = try loadFeatures(bytes: try resource("Features", "bin"))
        XCTAssertFalse(features.isEmpty)
        XCTAssertThrowsError(try loadFeatures(bytes: Data([1, 2, 3])))
    }

    func testWorldObject() throws {
        let world = try World(bytes: try resource("World", "bin"))
        let countries = world.countries()
        XCTAssertGreaterThan(countries.count, 100)
        XCTAssertEqual(world.shapes(detail: .coarse).count, countries.count)
        XCTAssertNil(world.countryAt(x: -1e6, y: -1e6, tolerance: 0))
        XCTAssertThrowsError(try World(bytes: Data()))
    }

    func testQueueFunctions() {
        XCTAssertEqual(queueMax(), 20)
        var state = queueInitialState(today: 10)
        XCTAssertNil(state.current)
        state = queueStep(state: state, queue: ["a", "b", "c"], once: [], today: 10).state
        XCTAssertEqual(state.current, "a")
        XCTAssertEqual(queueSetToday(state: state, queue: ["a", "b", "c"], id: "c").current, "c")
        XCTAssertEqual(queueFromToday(queue: ["a", "b", "c"], current: "b"), ["b", "c", "a"])
        state.attemptedByKid = true
        let moved = queueStep(state: state, queue: ["a", "b", "c"], once: ["a"], today: 11)
        XCTAssertEqual(moved.state.current, "b")
        XCTAssertEqual(moved.leaves, "a")
    }

    func testQuizAndScoring() {
        XCTAssertEqual(quizStars(correct: 0, total: 10), 0)
        XCTAssertGreaterThan(quizStars(correct: 10, total: 10), 0)
        XCTAssertEqual(pointsForAttempt(basePoints: 100, attempt: 2, usedMultipleChoice: true), 37)
        XCTAssertEqual(pointsForAttempt(basePoints: UInt32.max, attempt: 1, usedMultipleChoice: false), UInt32.max)
        XCTAssertEqual(pointsWithCredit(basePoints: 15, attempt: 1, usedMultipleChoice: false, creditPercent: 75), 11)
        XCTAssertEqual(drawCreditPercent(credit: .mirrored), 75)
        XCTAssertEqual(drawCreditPercent(credit: .colours), 50)
    }

    func testRandomQuizAndShuffle() {
        let candidates = [QuizCandidate(id: "FRA", region: "Western Europe", continent: "Europe"),
                          QuizCandidate(id: "DEU", region: "Western Europe", continent: "Europe"),
                          QuizCandidate(id: "PER", region: "South America", continent: "South America")]
        let quiz = randomQuiz(candidates: candidates, count: 2, scope: .region, seed: 1)
        XCTAssertEqual(quiz.countryIds, ["DEU", "FRA"])
        XCTAssertEqual(quiz.area, "Western Europe")
        XCTAssertNil(randomQuiz(candidates: candidates, count: 1, scope: .world, seed: 1).area)
        XCTAssertEqual(Set(shuffledQueue(ids: ["a", "b", "c"], seed: 9)), ["a", "b", "c"])
    }
}
