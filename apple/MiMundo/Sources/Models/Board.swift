import Foundation
import MiMundoCore
import SwiftData
import SwiftUI

/// The area ("Balkans") and continent of each country, by its id in the
/// map data, for the personal board's strongest and most-improved places.
/// A country's continent is its area's, as the quiz editor lists them
/// (`QuizRegion`): Natural Earth puts the Maldives, Mauritius and the
/// Seychelles in "Seven seas (open ocean)", which a kid shouldn't see,
/// and their answers belong with Asia and Africa.
struct BoardPlaces: Equatable {
    var area: [String: String] = [:]
    var continent: [String: String] = [:]

    init(area: [String: String] = [:], continent: [String: String] = [:]) {
        self.area = area
        self.continent = continent
    }

    init(atlas: Atlas) {
        self.init(regions: QuizRegion.all(in: atlas))
    }

    init(regions: [QuizRegion]) {
        for region in regions {
            for country in region.countries {
                area[country.meta.id] = region.name
                continent[country.meta.id] = region.continent
            }
        }
    }
}

/// The personal board (requirements §3.6). Every number and choice on it
/// is the Rust core's `personal_board` (core/src/board.rs); this turns the
/// kid's stored answers into its records.
enum Board {
    // Only this kid's rows: siblings never see each other's scores. The
    // board view fetches with these, and the tests check them.
    static func answers(of kidID: UUID) -> Predicate<QuizAnswer> { #Predicate { $0.profileID == kidID } }
    static func visits(of kidID: UUID) -> Predicate<Visit> { #Predicate { $0.childID == kidID } }

    /// A kid's answers as `BoardAnswer` records for `personal_board`.
    /// A nearly right drawing counts by its share, which is the drawing's
    /// (`drawn`, from `QuizPlay.drawingCredits`): the answer itself only
    /// keeps right or not, and its points.
    static func records(answers: [QuizAnswer], drawn: [UUID: Int], places: BoardPlaces) -> [BoardAnswer] {
        answers.map { answer in
            BoardAnswer(
                countryId: answer.countryID,
                area: places.area[answer.countryID] ?? "",
                continent: places.continent[answer.countryID] ?? "",
                creditPercent: UInt32(clamping: QuizPlay.credit(of: answer, drawn: drawn)),
                attemptNumber: UInt32(clamping: max(answer.attemptNumber, 0)),
                points: Int64(answer.pointsAwarded),
                answeredAt: Int64(answer.answeredAt.timeIntervalSince1970.rounded(.down)))
        }
    }

    /// A kid's board: calls `personal_board` (core/src/board.rs).
    static func board(answers: [QuizAnswer], drawn: [UUID: Int], visitDays: [Int32], today: Int32,
                      places: BoardPlaces) -> PersonalBoard {
        personalBoard(answers: records(answers: answers, drawn: drawn, places: places), visitDays: visitDays, today: today)
    }
}

/// What the board says, kept apart from the layout so it can be tested.
/// Kids see stars and counts, never percentages (UX review §3.6).
enum BoardWords {
    static let title = "My board"

    // MARK: Points (a trophy: lifetime points, not the shop's bag)

    static let pointsTitle = "My points"
    static let pointsSymbol = "trophy.fill"
    static func points(_ points: Int64) -> String { points.formatted() }
    static func thisWeek(_ points: Int64) -> String { "+\(points.formatted()) this week" }
    static let pointsEmpty = "Play a quiz to win your first points!"
    /// Answers but no points yet (everything to learn so far, or a 4th try).
    static let pointsNoneYet = "Keep playing to win your first points!"
    /// The big number, or nil when words show instead of a 0.
    static func points(_ board: PersonalBoard) -> String? {
        board.pointsEver > 0 ? points(board.pointsEver) : nil
    }
    static func pointsPlaceholder(_ board: PersonalBoard) -> String {
        board.hasAnswers ? pointsNoneYet : pointsEmpty
    }
    static func pointsSpoken(_ board: PersonalBoard) -> String {
        guard board.pointsEver > 0 else { return "\(pointsTitle). \(pointsPlaceholder(board))" }
        let week = board.pointsThisWeek > 0 ? ", \(board.pointsThisWeek.formatted()) this week" : ""
        return "\(pointsTitle): \(board.pointsEver.formatted()) points ever\(week)."
    }

    // MARK: Days

    static let daysTitle = "My days"
    static func daysThisWeek(_ days: UInt32) -> String {
        switch days {
        case 0: "Your first day this week starts now!"
        case 1: "1 day this week"
        default: "\(days) days this week"
        }
    }
    /// "Streak: 3 days · Best: 12 days"; nil when there's no streak yet or now (a broken
    /// streak is never shown as a red 0: the "start one" words show instead).
    static func streak(_ streak: BoardStreak) -> String? {
        guard streak.now > 0 else { return nil }
        return "Streak: \(days(streak.now)) · Best: \(days(streak.best))"
    }
    static func streakStart(_ streak: BoardStreak) -> String {
        streak.best > 0 ? "Best: \(days(streak.best)). Play today to start a new streak!"
            : "Play today to start a streak!"
    }
    static func days(_ n: UInt32) -> String { n == 1 ? "1 day" : "\(n) days" }
    static func daysSpoken(daysThisWeek days: UInt32, streak: BoardStreak) -> String {
        let streakWords = Self.streak(streak).map {
            _ in "Your streak is \(Self.days(streak.now)), and your best is \(Self.days(streak.best))."
        } ?? streakStart(streak)
        return "\(daysTitle): \(daysThisWeek(days)). \(streakWords)"
    }

    // MARK: Places

    static let countriesTitle = "My best countries"
    static let countriesEmpty = "Play a quiz to fill your map!"
    static let continentsTitle = "My continents"
    static let continentsEmpty = "Keep playing to see your best continents."
    static let improvedTitle = "Getting better at"

    static func starsSpoken(_ stars: UInt32) -> String {
        switch stars {
        case 0: "no stars"
        case 1: "1 star"
        default: "\(stars) stars"
        }
    }

    static func placesSpoken(title: String, _ places: [(name: String, stars: UInt32)], empty: String) -> String {
        guard !places.isEmpty else { return "\(title). \(empty)" }
        return "\(title): " + places.map { "\($0.name), \(starsSpoken($0.stars))" }.joined(separator: "; ") + "."
    }

    static func improved(_ name: String) -> String { "You got better at \(name)!" }

    /// Areas the way a kid says them: "the Middle East", and "West Africa"
    /// without the data's "(east)" or "(west)" (only one area is named).
    static func areaName(_ area: String) -> String {
        var name = area
        for suffix in [" (east)", " (west)"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        return areasWithThe.contains(name) ? "the \(name)" : name
    }
    private static let areasWithThe: Set<String> = [
        "Arabian Peninsula", "Balkans", "Caribbean", "Middle East", "Pacific Islands",
    ]
    static func improvedSpoken(_ name: String, before: UInt32, after: UInt32) -> String {
        "\(improved(name)) From \(starsSpoken(before)) to \(starsSpoken(after))."
    }

    // MARK: Empty board

    static let welcome = "Play a quiz to fill your board!"
}

/// The streak in the kid's top bar. It's the same forgiving streak as the
/// board (`day_streak` in core/src/attendance.rs: rest days don't break
/// it), so it says "streak", not "in a row".
enum StreakWords {
    static func short(_ days: UInt32) -> String { "\(days)" }
    static func long(_ days: UInt32) -> String { "\(days)-day streak!" }
    static func spoken(_ days: UInt32) -> String { "\(days) day streak" }
}
