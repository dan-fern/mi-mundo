import CoreGraphics
import Foundation
import MiMundoCore
import SwiftData

/// Where the parent stats look (requirements §5.2): one of the quiz
/// editor's regions, a whole continent, or everywhere.
enum StatsPlace: Hashable {
    case everywhere
    case continent(String)
    case region(String)

    var name: String {
        switch self {
        case .everywhere: "Everywhere"
        case .continent(let name): "All of \(name)"
        case .region(let name): name
        }
    }
}

/// The places to pick from, and the countries in each.
struct StatsPlaces {
    let regions: [QuizRegion]

    init(regions: [QuizRegion]) { self.regions = regions }
    init(atlas: Atlas) { self.init(regions: QuizRegion.all(in: atlas)) }

    /// The continents, in the quiz editor's order.
    var continents: [String] {
        regions.reduce(into: []) { if !$0.contains($1.continent) { $0.append($1.continent) } }
    }

    func regions(on continent: String) -> [QuizRegion] {
        regions.filter { $0.continent == continent }
    }

    func members(of place: StatsPlace) -> [AtlasCountry] {
        switch place {
        case .everywhere: regions.flatMap(\.countries)
        case .continent(let name): regions(on: name).flatMap(\.countries)
        case .region(let name): regions.first { $0.name == name }?.countries ?? []
        }
    }

    /// The place's countries as `kid_stats` takes them. Which territories
    /// are listed is its rule.
    func countries(in place: StatsPlace) -> [StatsCountry] {
        members(of: place).map { StatsCountry(id: $0.meta.id, independent: $0.facts?.independent == true) }
    }

    /// The region the kid answered in most recently (`stats_latest_region`),
    /// or everywhere if they haven't answered anything.
    func latest(for answers: [StatsAnswer]) -> StatsPlace {
        let ids = regions.map { $0.countries.map(\.meta.id) }
        return statsLatestRegion(answers: answers, regions: ids).map { .region(regions[Int($0)].name) } ?? .everywhere
    }

    /// The part of the map to show: nil for the whole world.
    func mapRect(of place: StatsPlace) -> CGRect? {
        guard place != .everywhere else { return nil }
        let all = members(of: place)
        let independent = all.filter { $0.facts?.independent == true }
        return (independent.isEmpty ? all : independent).map(\.mainBounds)
            .reduce(nil) { $0?.union($1) ?? $1 }
    }
}

/// One kid's stored rows as the plain records the Rust core's stats take
/// (core/src/stats.rs: `kid_stats`, `stats_points`). Every rule and number
/// is there; this only fetches. Only this kid's rows are read.
struct KidStatsData: Equatable {
    var answers: [StatsAnswer] = []
    var earned: [EarnedPoints] = []
    var spent: [SpentPoints] = []
    var visitDays: [Int32] = []

    /// What a drawing adds to the answer it belongs to.
    struct Drawn: Equatable {
        var creditPercent: Int
        /// The colour hint, for answers that didn't record it themselves.
        var coloursShown: Bool
    }

    @MainActor
    static func load(kidID: UUID, in context: ModelContext) throws -> KidStatsData {
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(predicate: Board.answers(of: kidID)))
        let attempts = try context.fetch(FetchDescriptor<QuizAttempt>(
            predicate: #Predicate { $0.profileID == kidID }))
        let redemptions = try context.fetch(FetchDescriptor<Redemption>(
            predicate: #Predicate { $0.profileID == kidID }))
        let visits = try context.fetch(FetchDescriptor<Visit>(predicate: Board.visits(of: kidID)))
        let drawn = try drawings(kidID: kidID, answers: answers, in: context)
        return KidStatsData(
            answers: records(answers: answers, attempts: attempts, drawn: drawn),
            earned: answers.map { EarnedPoints(points: Int64($0.pointsAwarded), at: seconds($0.answeredAt)) },
            spent: redemptions.map {
                SpentPoints(purchase: Purchase(cost: Int64($0.cost), cancelled: $0.isCancelled),
                            at: seconds($0.redeemedAt))
            },
            visitDays: visits.map(\.day))
    }

    /// The kid's drawings, by answer. The drawing itself (its strokes) is
    /// only read for an answer from before version 8, where it's the one
    /// record of the colour hint. A drawing never changes once it's saved, so
    /// that's read once and kept while the app is open.
    @MainActor
    private static func drawings(kidID: UUID, answers: [QuizAnswer], in context: ModelContext) throws -> [UUID: Drawn] {
        var descriptor = FetchDescriptor<FlagDrawing>(predicate: #Predicate { $0.profileID == kidID })
        descriptor.propertiesToFetch = [\.id, \.answerID, \.autoCorrect, \.autoCreditPercent, \.parentVerdict]
        let recorded = Set(answers.filter { $0.colourHintShown != nil }.map(\.id))
        return try context.fetch(descriptor).reduce(into: [:]) { drawn, drawing in
            let known = recorded.contains(drawing.answerID)
            drawn[drawing.answerID] = Drawn(creditPercent: drawing.creditPercent,
                                            coloursShown: known ? false : colourHint(of: drawing))
        }
    }

    /// Colour hints already read, by drawing.
    @MainActor private static var colourHints: [UUID: Bool] = [:]

    @MainActor
    private static func colourHint(of drawing: FlagDrawing) -> Bool {
        if let read = colourHints[drawing.id] { return read }
        let shown = drawing.usedColourHint
        colourHints[drawing.id] = shown
        return shown
    }

    /// The answers as `StatsAnswer` records. An answer whose sitting is gone
    /// counts as a round of its own.
    static func records(answers: [QuizAnswer], attempts: [QuizAttempt], drawn: [UUID: Drawn]) -> [StatsAnswer] {
        let rounds = Dictionary(attempts.map { ($0.id, "\($0.quizSetID.uuidString)#\($0.run)") },
                                uniquingKeysWith: { a, _ in a })
        return answers.compactMap { answer in
            guard let kind = answer.kind else { return nil }
            let drawing = drawn[answer.id]
            return StatsAnswer(
                countryId: answer.countryID, kind: kind.askedAbout,
                round: rounds[answer.attemptID] ?? answer.attemptID.uuidString,
                attemptNumber: UInt32(clamping: max(answer.attemptNumber, 0)),
                right: answer.correct,
                soClose: !answer.correct && (drawing?.creditPercent ?? 0) > 0,
                pickedCountryId: answer.chosenCountryID,
                pickedFromFour: kind == .flag && answer.usedMultipleChoice,
                coloursShown: kind == .flag ? answer.colourHintShown ?? drawing?.coloursShown : nil,
                // Before version 8 the pad's tracing outline wasn't saved,
                // so a "no" can't be told from "not recorded". Drawings
                // known to be on one are left out too: counted alone they'd
                // read as "always".
                outlineShown: kind == .flag ? answer.outlineShown : nil,
                answeredAt: seconds(answer.answeredAt))
        }
    }

    private static func seconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970.rounded(.down)) }

    // MARK: The Rust core's answers

    func stats(in place: StatsPlace, of places: StatsPlaces, window: StatsWindow, today: Int32) -> KidStats {
        kidStats(answers: answers, countries: places.countries(in: place), window: window, today: today)
    }

    func points(window: StatsWindow, today: Int32) -> RewardBalance {
        statsPoints(earned: earned, spent: spent, window: window, today: today)
    }

    func streak(today: Int32) -> BoardStreak {
        BoardStreak(now: dayStreak(visitDays: visitDays, today: today),
                    best: bestDayStreak(visitDays: visitDays, today: today))
    }
}
