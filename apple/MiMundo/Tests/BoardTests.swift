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

    /// Saves one answer worth up to 10 points; `credit` is the share of them
    /// (100 is right, 0 wrong, in between a so-close drawing).
    @discardableResult
    private func answer(_ country: String, credit: Int = 100, attempt number: Int = 1,
                        by profile: Profile? = nil,
                        at date: Date = TestSupport.morning) throws -> QuizAnswer {
        let quiz = family.fetchAll(QuizSet.self).first ?? family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: profile ?? family.kid, quiz: quiz, run: 1,
                                  day: Attendance.today(now: date),
                                  number: number, startedAt: date, targets: [])
        context.insert(attempt)
        let answer = QuizAnswer(attempt: attempt, countryID: country, kind: .name,
                                chosen: credit == 100 ? "Right" : "Wrong", chosenCountryID: nil,
                                correctAnswer: "Right", choices: [], basePoints: 10,
                                multipleChoice: false, creditPercent: credit,
                                askedAt: nil, answeredAt: date)
        context.insert(answer)
        try context.save()
        return answer
    }

    /// The app's drawing for a flag answer, giving it `credit` percent.
    private func drawing(for answer: QuizAnswer, credit: Int) throws -> FlagDrawing {
        let drawing = FlagDrawing(answerID: answer.id, profileID: answer.profileID,
                                  countryID: answer.countryID, content: .freehand(FlagSketch()),
                                  scorePercent: 60, autoCorrect: false, autoCreditPercent: credit,
                                  drawnAt: answer.answeredAt)
        context.insert(drawing)
        try context.save()
        return drawing
    }

    private func board(_ answers: [QuizAnswer], visitDays: [Int32] = [],
                       now: Date = TestSupport.morning) -> PersonalBoard {
        Board.board(answers: answers, drawn: QuizPlay.drawingCredits(for: answers, in: context),
                    visitDays: visitDays, today: Attendance.today(now: now), places: places)
    }

    // MARK: - Records

    func testRecordsCarryEverythingTheRustCoreNeeds() throws {
        let right = try answer("FRA", attempt: 2)
        let unknown = try answer("XXX", credit: 0)
        let records = Board.records(answers: [right, unknown], drawn: [:], places: places)
        XCTAssertEqual(records, [
            BoardAnswer(countryId: "FRA", area: "Western Europe", continent: "Europe", creditPercent: 100,
                        attemptNumber: 2, points: Int64(right.pointsAwarded),
                        answeredAt: Int64(TestSupport.morning.timeIntervalSince1970)),
            BoardAnswer(countryId: "XXX", area: "", continent: "", creditPercent: 0,
                        attemptNumber: 1, points: 0,
                        answeredAt: Int64(TestSupport.morning.timeIntervalSince1970)),
        ])
    }

    // MARK: - The board

    func testAnEmptyBoardShowsWordsNotZeros() {
        let board = board([])
        XCTAssertFalse(board.hasAnswers)
        XCTAssertEqual(board.strongestCountries, [])
        XCTAssertEqual(board.strongestContinents, [])
        XCTAssertEqual(board.mostImproved, [])
        XCTAssertEqual(BoardWords.pointsSpoken(board), "My points. Play a quiz to win your first points!")
        XCTAssertNil(BoardWords.streak(board.streak))
        XCTAssertEqual(BoardWords.streakStart(board.streak), "Play today to start a streak!")
        XCTAssertEqual(BoardWords.placesSpoken(title: BoardWords.countriesTitle, [],
                                               empty: BoardWords.countriesEmpty),
                       "My best countries. Play a quiz to fill your map!")
    }

    func testOneAnswerGivesPointsButNoPlacesYet() throws {
        let only = try answer("FRA")
        let board = board([only], visitDays: [Attendance.today(now: TestSupport.morning)])
        XCTAssertTrue(board.hasAnswers)
        XCTAssertEqual(board.pointsEver, Int64(only.pointsAwarded))
        XCTAssertEqual(board.streak, BoardStreak(now: 1, best: 1))
        XCTAssertEqual(board.strongestCountries, [])
        XCTAssertEqual(board.strongestContinents, [])
        XCTAssertEqual(board.mostImproved, [])
    }

    func testTheBoardComesFromTheRustCore() throws {
        var answers: [QuizAnswer] = []
        for _ in 0..<3 { answers.append(try answer("FRA")) }
        let today = Attendance.today(now: TestSupport.morning)
        let board = board(answers, visitDays: [today, today - 2])
        XCTAssertEqual(board.strongestCountries.map(\.key), ["FRA"])
        XCTAssertEqual(board.strongestCountries.first?.stars, 3)
        XCTAssertEqual(board.streak, BoardStreak(now: 2, best: 2))
        XCTAssertEqual(board.pointsEver, Int64(answers.map(\.pointsAwarded).reduce(0, +)))
        XCTAssertEqual(board.pointsThisWeek, board.pointsEver)
    }

    func testASoCloseDrawingCountsByItsShareUntilAParentDecides() throws {
        let answers = [try answer("FRA"), try answer("FRA"), try answer("FRA", credit: 75)]
        let soClose = answers[2]
        let drawing = try drawing(for: soClose, credit: 75)
        let fullPoints = Int64(answers[0].pointsAwarded)

        func check(right: UInt32, stars: UInt32, line: UInt = #line) {
            let board = board(answers)
            XCTAssertEqual(board.strongestCountries.first?.stars, stars, line: line)
            XCTAssertEqual(board.strongestCountries.first?.right, right, line: line)
            XCTAssertEqual(board.strongestCountries.first?.answered, 3, line: line)
            XCTAssertEqual(board.pointsEver, 2 * fullPoints + Int64(soClose.pointsAwarded), line: line)
        }

        XCTAssertGreaterThan(soClose.pointsAwarded, 0)
        XCTAssertLessThan(Int64(soClose.pointsAwarded), fullPoints)
        check(right: 2, stars: 3) // 2¾ of 3 is 91.7%

        XCTAssertTrue(DrawingReview.setVerdict(true, on: drawing, in: context))
        XCTAssertEqual(Int64(soClose.pointsAwarded), fullPoints)
        check(right: 3, stars: 3)

        XCTAssertTrue(DrawingReview.setVerdict(false, on: drawing, in: context))
        XCTAssertEqual(soClose.pointsAwarded, 0)
        check(right: 2, stars: 2)
    }

    /// `PersonalBoardView` fetches with `Board`'s predicates: a sibling's
    /// rows stay out.
    func testASiblingsRowsStayOffTheBoard() throws {
        let sibling = Profile(name: "Sib", emoji: "🐸", role: .child)
        context.insert(sibling)
        let mine = try answer("FRA")
        try answer("DEU", by: sibling)
        Attendance.logVisit(for: sibling, in: context, now: TestSupport.morning)

        let id = family.kid.id
        let answers = try context.fetch(FetchDescriptor(predicate: Board.answers(of: id)))
        let visits = try context.fetch(FetchDescriptor(predicate: Board.visits(of: id)))
        let board = board(answers, visitDays: visits.map(\.day))

        XCTAssertEqual(answers.map(\.id), [mine.id])
        XCTAssertEqual(board.pointsEver, Int64(mine.pointsAwarded))
        XCTAssertEqual(board.streak, BoardStreak(now: 0, best: 0))
    }

    // MARK: - Game days across daylight saving

    private func eastern(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        return try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day,
                                                                hour: hour, minute: minute)))
    }

    /// "This week" starts at 11 pm ET on the evening the clocks changed: an
    /// answer a minute earlier is last week's.
    func testTheWeekStartsAtElevenEasternWhenTheClocksChange() throws {
        for (month, change) in [(3, 8), (11, 1)] {
            let before = try answer("FRA", at: eastern(month, change, 22, 59))
            let after = try answer("DEU", at: eastern(month, change, 23, 0))
            XCTAssertEqual(Attendance.today(now: after.answeredAt),
                           Attendance.today(now: before.answeredAt) + 1, "month \(month)")

            // Seven game days, the first of them the one that 11 pm began.
            let board = board([before, after], now: try eastern(month, change + 7, 12, 0))
            XCTAssertEqual(board.pointsThisWeek, Int64(after.pointsAwarded), "month \(month)")
            XCTAssertEqual(board.pointsEver, Int64(before.pointsAwarded + after.pointsAwarded),
                           "month \(month)")
        }
    }

    // MARK: - The map data

    func testPlacesAndNamesComeFromTheMapData() async throws {
        let atlas = try await TestSupport.atlas()
        let real = BoardPlaces(atlas: atlas)
        XCTAssertEqual(real.continent["FRA"], "Europe")
        XCTAssertFalse((real.area["FRA"] ?? "").isEmpty)

        let names = CountryNames(atlas: atlas)
        XCTAssertEqual(names.name("FRA"), "France")
        XCTAssertNotNil(names.flag("FRA"))
        XCTAssertEqual(names.name("XXX"), "XXX")
        XCTAssertNil(names.flag("XXX"))
        XCTAssertEqual(names.name(of: BoardImprovement(level: .country, key: "FRA",
                                                       starsBefore: 1, starsAfter: 2)), "France")
        XCTAssertEqual(names.name(of: BoardImprovement(level: .area, key: "Balkans",
                                                       starsBefore: 1, starsAfter: 2)), "the Balkans")
    }

    /// Every quizzable country is on one of the six continents a kid knows:
    /// the Maldives, Mauritius and the Seychelles go with their area's
    /// continent, not Natural Earth's "Seven seas (open ocean)".
    func testEveryCountryIsOnAContinentAKidKnows() async throws {
        let atlas = try await TestSupport.atlas()
        let places = BoardPlaces(atlas: atlas)
        let known: Set<String> = ["Africa", "Asia", "Europe", "North America", "Oceania", "South America",
                                  "Antarctica"]
        let quizzable = atlas.countries.filter { $0.facts?.independent == true }
        XCTAssertGreaterThan(quizzable.count, 150)
        for country in quizzable {
            let continent = places.continent[country.meta.id]
            XCTAssertTrue(continent.map(known.contains) ?? false,
                          "\(country.name): \(continent ?? "none")")
            XCTAssertNotNil(places.area[country.meta.id], country.name)
        }
        let seychelles = try XCTUnwrap(atlas.countries.first { $0.name == "Seychelles" })
        XCTAssertEqual(places.continent[seychelles.meta.id], "Africa")
    }

    func testAreaNamesReadTheWayAKidSaysThem() {
        XCTAssertEqual(BoardWords.areaName("Middle East"), "the Middle East")
        XCTAssertEqual(BoardWords.areaName("West Africa (east)"), "West Africa")
        XCTAssertEqual(BoardWords.areaName("West Africa (west)"), "West Africa")
        XCTAssertEqual(BoardWords.areaName("East Asia"), "East Asia")
    }

    // MARK: - Words

    func testStreakAndDayWords() {
        XCTAssertEqual(BoardWords.streak(BoardStreak(now: 3, best: 12)), "Streak: 3 days · Best: 12 days")
        XCTAssertEqual(BoardWords.streak(BoardStreak(now: 1, best: 1)), "Streak: 1 day · Best: 1 day")
        XCTAssertEqual(BoardWords.streakStart(BoardStreak(now: 0, best: 4)),
                       "Best: 4 days. Play today to start a new streak!")
        XCTAssertEqual(BoardWords.daysThisWeek(0), "Your first day this week starts now!")
        XCTAssertEqual(BoardWords.daysThisWeek(1), "1 day this week")
        XCTAssertEqual(BoardWords.daysThisWeek(2), "2 days this week")
        XCTAssertEqual(BoardWords.daysSpoken(daysThisWeek: 1, streak: BoardStreak(now: 3, best: 12)),
                       "My days: 1 day this week. Your streak is 3 days, and your best is 12 days.")
        XCTAssertEqual(StreakWords.long(4), "4-day streak!")
        XCTAssertEqual(StreakWords.spoken(4), "4 day streak")
    }

    /// Answers but no points (all to learn) shows words, not a big 0; a
    /// week with no points leaves "this week" out of what's read.
    func testPointsNeverShowOrSayZero() {
        func board(ever: Int64, week: Int64) -> PersonalBoard {
            PersonalBoard(pointsEver: ever, pointsThisWeek: week, streak: BoardStreak(now: 0, best: 0),
                          attendance: attendanceSummary(visitDays: [], today: 0),
                          strongestCountries: [], strongestContinents: [], mostImproved: [], hasAnswers: true)
        }
        XCTAssertNil(BoardWords.points(board(ever: 0, week: 0)))
        XCTAssertEqual(BoardWords.pointsPlaceholder(board(ever: 0, week: 0)), BoardWords.pointsNoneYet)
        XCTAssertEqual(BoardWords.pointsSpoken(board(ever: 0, week: 0)),
                       "My points. Keep playing to win your first points!")
        XCTAssertEqual(BoardWords.pointsSpoken(board(ever: 40, week: 0)), "My points: 40 points ever.")
        XCTAssertEqual(BoardWords.pointsSpoken(board(ever: 40, week: 15)),
                       "My points: 40 points ever, 15 this week.")
    }

    func testPlacesWordsReadStarsNotPercentages() {
        let words = BoardWords.placesSpoken(title: "My continents", [("Europe", 3), ("Africa", 1)],
                                            empty: "None")
        XCTAssertEqual(words, "My continents: Europe, 3 stars; Africa, 1 star.")
        XCTAssertEqual(BoardWords.improvedSpoken("Balkans", before: 1, after: 2),
                       "You got better at Balkans! From 1 star to 2 stars.")
        XCTAssertEqual(BoardWords.improvedSpoken("Asia", before: 0, after: 2),
                       "You got better at Asia! From no stars to 2 stars.")
    }
}
