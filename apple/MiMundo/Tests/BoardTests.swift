import Foundation
import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// The personal board's wiring (§3.6): how stored answers become the Rust
/// core's records. The rules themselves are tested in core/src/board.rs.
@MainActor
final class BoardTests: XCTestCase {
    private var family: Family!
    private var context: ModelContext { family.context }

    override func setUp() async throws {
        family = try Family()
    }

    private let places = BoardPlaces(area: ["FRA": "Western Europe", "DEU": "Western Europe"],
                                     continent: ["FRA": "Europe", "DEU": "Europe"])

    /// Saves one answer by the kid; `correct` decides chosen vs. correct.
    @discardableResult
    private func answer(_ country: String, correct: Bool, attempt number: Int = 1,
                        at date: Date = TestSupport.morning) throws -> QuizAnswer {
        let quiz = family.fetchAll(QuizSet.self).first ?? family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: family.kid, quiz: quiz, run: 1, day: Attendance.today(now: date),
                                  number: number, startedAt: date, targets: [])
        context.insert(attempt)
        let answer = QuizAnswer(attempt: attempt, countryID: country, kind: .name,
                                chosen: correct ? "Right" : "Wrong", chosenCountryID: nil,
                                correctAnswer: "Right", choices: [], basePoints: 10,
                                multipleChoice: false, askedAt: nil, answeredAt: date)
        context.insert(answer)
        try context.save()
        return answer
    }

    func testRecordsCarryEverythingTheRustCoreNeeds() throws {
        let right = try answer("FRA", correct: true, attempt: 2)
        let record = Board.records(answers: [right], drawingCredits: [:], places: places).first
        XCTAssertEqual(record?.countryId, "FRA")
        XCTAssertEqual(record?.area, "Western Europe")
        XCTAssertEqual(record?.continent, "Europe")
        XCTAssertEqual(record?.creditPercent, 100)
        XCTAssertEqual(record?.attemptNumber, 2)
        XCTAssertEqual(record?.points, Int64(right.pointsAwarded))
        XCTAssertEqual(record?.answeredAt, Int64(TestSupport.morning.timeIntervalSince1970))
    }

    func testAWrongAnswerTakesItsDrawingsPartCreditAndUnknownPlacesAreEmpty() throws {
        let wrong = try answer("XXX", correct: false)
        let record = Board.records(answers: [wrong], drawingCredits: [wrong.id: 75], places: places).first
        XCTAssertEqual(record?.creditPercent, 75)
        XCTAssertEqual(record?.area, "")
        XCTAssertEqual(record?.continent, "")
        let plain = Board.records(answers: [wrong], drawingCredits: [:], places: places).first
        XCTAssertEqual(plain?.creditPercent, 0)
    }

    func testTheBoardComesFromTheRustCore() throws {
        var answers: [QuizAnswer] = []
        for _ in 0..<3 { answers.append(try answer("FRA", correct: true)) }
        let today = Attendance.today(now: TestSupport.morning)
        let board = Board.board(answers: answers, drawings: [], visitDays: [today, today - 2],
                                today: today, places: places)
        XCTAssertTrue(board.hasAnswers)
        XCTAssertEqual(board.strongestCountries.map(\.key), ["FRA"])
        XCTAssertEqual(board.strongestCountries.first?.stars, 3)
        XCTAssertEqual(board.streak, BoardStreak(now: 2, best: 2))
        XCTAssertEqual(board.pointsEver, Int64(answers.map(\.pointsAwarded).reduce(0, +)))
        XCTAssertEqual(board.pointsThisWeek, board.pointsEver)
    }

    func testAnEmptyBoardShowsWordsNotZeros() {
        let board = personalBoard(answers: [], visitDays: [], today: 100)
        XCTAssertFalse(board.hasAnswers)
        XCTAssertNil(BoardWords.streak(board.streak))
        XCTAssertEqual(BoardWords.streakStart(board.streak), "Play today to start a streak!")
        XCTAssertFalse(BoardWords.pointsSpoken(board).contains("0"))
    }

    func testStreakWords() {
        XCTAssertEqual(BoardWords.streak(BoardStreak(now: 3, best: 12)), "Now: 3 · Best: 12")
        XCTAssertEqual(BoardWords.streakStart(BoardStreak(now: 0, best: 4)),
                       "Best: 4. Play today to start a new streak!")
        XCTAssertEqual(StreakWords.long(4), "4-day streak!")
        XCTAssertEqual(StreakWords.spoken(4), "4 day streak")
    }

    func testPlacesWordsReadStarsNotPercentages() {
        let words = BoardWords.placesSpoken(title: "My continents", [("Europe", 3), ("Africa", 1)],
                                            empty: "None")
        XCTAssertEqual(words, "My continents: Europe, 3 stars; Africa, 1 star.")
        XCTAssertEqual(BoardWords.placesSpoken(title: "My continents", [], empty: "None"), "My continents. None")
    }
}
