import MiMundoCore
import SwiftData
import XCTest
@testable import MiMundo

/// The fourth button from far off, against the real map: what the app offers,
/// that leaving a question doesn't re-roll it, and that sittings saved with
/// three neighbours carry on unchanged. The drawing itself is the Rust
/// core's (core/src/choices.rs) and is tested there.
@MainActor
final class RandomFourthTests: XCTestCase {
    private var family: Family!
    private var atlas: Atlas!

    override func setUp() async throws {
        family = try Family()
        atlas = try await TestSupport.atlas()
    }

    private func country(_ id: String) throws -> AtlasCountry {
        try XCTUnwrap(atlas.countries.first { $0.meta.id == id }, id)
    }

    // MARK: - How far is far

    /// Map distance between the countries' anchors, the short way round.
    private func distance(_ a: AtlasCountry, _ b: AtlasCountry) -> Double {
        let (from, to) = (a.choiceCountry(withFlag: false), b.choiceCountry(withFlag: false))
        let across = abs(from.anchorX - to.anchorX)
        let dx = min(across, Double(atlas.bounds.width) - across)
        return hypot(dx, from.anchorY - to.anchorY)
    }

    /// The independent countries beyond `asked`'s area: 0.15 of the map's
    /// width, or half as far again as its 8th nearest, whichever is more.
    private func farCountries(from asked: AtlasCountry) -> [AtlasCountry] {
        let others = atlas.countries.filter { $0.id != asked.id && $0.facts?.independent == true }
        let distances = others.map { distance(asked, $0) }.sorted()
        let eighth = distances[min(8, distances.count) - 1]
        let area = max(0.15 * Double(atlas.bounds.width), 1.5 * eighth)
        return others.filter { distance(asked, $0) > area }
    }

    /// Languages that are only spoken far off: a far country's main one that
    /// is on no card within the area.
    private func farLanguages(from asked: AtlasCountry) -> Set<String> {
        let far = farCountries(from: asked)
        let farIDs = Set(far.map(\.id))
        let near = atlas.countries.filter { $0.facts?.independent == true && !farIDs.contains($0.id) }
        let nearby = Set(near.flatMap { $0.facts?.languages ?? [] })
        return Set(far.compactMap { $0.facts?.languages.first }).subtracting(nearby)
    }

    /// The wrong buttons that belong to a far country.
    private func farButtons(_ countries: [String: AtlasCountry], correct: String,
                            from asked: AtlasCountry) -> [String] {
        let far = Set(farCountries(from: asked).map(\.id))
        return countries.filter { $0.key != correct && far.contains($0.value.id) }.map(\.key)
    }

    // MARK: - Four buttons, one from far off

    func testNameCapitalAndFlagOfferExactlyOneFarCountry() throws {
        for id in ["GNB", "FJI", "BEL"] {
            let asked = try country(id)
            for kind in [QuestionKind.name, .capital, .flag] {
                for seed: UInt64 in 0..<20 {
                    let made = atlas.choices(for: kind, about: asked, seed: seed)
                    let far = farButtons(made.countries, correct: made.correct, from: asked)
                    XCTAssertEqual(made.all.count, 4, "\(id) \(kind)")
                    XCTAssertEqual(Set(made.all).count, 4, "\(id) \(kind)")
                    XCTAssertTrue(made.all.contains(made.correct), "\(id) \(kind)")
                    XCTAssertEqual(far.count, 1, "\(id) \(kind) seed \(seed): \(made.all)")
                }
            }
        }
    }

    /// A neighbour's place can go to a well-known language that is also only
    /// spoken far off, so here it is at least one.
    func testLanguageOffersALanguageFromFarOff() throws {
        for id in ["GNB", "FJI", "BEL"] {
            let asked = try country(id)
            let far = farLanguages(from: asked)
            for seed: UInt64 in 0..<20 {
                let made = atlas.choices(for: .language, about: asked, seed: seed)
                let wrong = Set(made.all).subtracting(made.right)
                XCTAssertEqual(Set(made.all).count, 4, id)
                XCTAssertGreaterThanOrEqual(wrong.count, 2, id)
                XCTAssertFalse(wrong.isDisjoint(with: far), "\(id) seed \(seed): \(made.all)")
            }
        }
    }

    // MARK: - Coming back

    /// The seed is made again from the sitting, as the quiz screen does.
    func testComingBackToAQuestionGivesTheSameButtons() throws {
        let quiz = family.addQuiz("Mixed", ["GNB", "FJI", "BEL"])
        let sitting = try begin(quiz).id
        for id in ["GNB", "FJI", "BEL"] {
            let asked = try country(id)
            let answered: Set<UInt32> = [try country("BRA").id]
            for kind in QuestionKind.allCases {
                let seed = QuestionSeed.make(attempt: sitting, country: id, kind: kind)
                let first = atlas.choices(for: kind, about: asked, excluding: answered, seed: seed)
                let resumed = try begin(quiz).id
                let sameSeed = QuestionSeed.make(attempt: resumed, country: id, kind: kind)
                let again = atlas.choices(for: kind, about: asked, excluding: answered, seed: sameSeed)
                XCTAssertEqual(again.all, first.all, "\(id) \(kind)")
            }
        }
    }

    /// Answering countries that are on no button, one after another, leaves
    /// every button where it was. (The hardest order: nearest first.)
    func testAnsweringOtherCountriesInBetweenKeepsEveryButton() throws {
        for id in ["GNB", "FJI", "BEL"] {
            let asked = try country(id)
            let nearest = atlas.countries.filter { $0.id != asked.id }
                .sorted { distance(asked, $0) < distance(asked, $1) }
            for kind in [QuestionKind.name, .capital, .flag] {
                let first = atlas.choices(for: kind, about: asked, seed: 11)
                let shown = Set(first.countries.values.map(\.id))
                var answered: Set<UInt32> = []
                for other in nearest.prefix(30) where !shown.contains(other.id) {
                    answered.insert(other.id)
                    let again = atlas.choices(for: kind, about: asked, excluding: answered, seed: 11)
                    XCTAssertEqual(again.all, first.all, "\(id) \(kind) after \(other.name)")
                }
            }
        }
    }

    // MARK: - A sitting half-finished across the update

    private struct Stored: Equatable {
        let chosen: String
        let chosenCountryID: String?
        let choices: [String]
        let correct: Bool
        let points: Int
    }

    private struct Snapshot: Equatable {
        let number: Int
        let startedAt: Date
        let countryIDs: [String]
        let questionCount: Int
        let perfectPoints: Int
    }

    private func stored(_ attempt: QuizAttempt) -> [String: Stored] {
        let rows = family.fetchAll(QuizAnswer.self).filter { $0.attemptID == attempt.id }
        return Dictionary(uniqueKeysWithValues: rows.map {
            ("\($0.countryID) \($0.kindRaw)",
             Stored(chosen: $0.chosen, chosenCountryID: $0.chosenCountryID, choices: $0.choices,
                    correct: $0.correct, points: $0.pointsAwarded))
        })
    }

    private func snapshot(_ attempt: QuizAttempt) -> Snapshot {
        Snapshot(number: attempt.number, startedAt: attempt.startedAt, countryIDs: attempt.quizCountryIDs,
                 questionCount: attempt.questionCount, perfectPoints: attempt.perfectPoints)
    }

    private func begin(_ quiz: QuizSet) throws -> QuizAttempt {
        try XCTUnwrap(QuizPlay.begin(quiz, targets: QuizTarget.all(for: quiz, in: atlas), for: family.kid,
                                     in: family.context, now: TestSupport.morning))
    }

    private func record(_ chosen: String, correct: String, kind: QuestionKind, about id: String,
                        picked: String?, choices: [String], quiz: QuizSet,
                        attempt: QuizAttempt) throws -> QuizAnswer? {
        QuizPlay.record(chosen, correctAnswer: correct, kind: kind, country: try country(id),
                        chosenCountry: try picked.map { try country($0) }, choices: choices, quiz: quiz,
                        attempt: attempt, askedAt: nil, in: family.context, now: TestSupport.morning)
    }

    func testASittingSavedWithThreeNeighboursCarriesOnUnchanged() throws {
        let quiz = family.addQuiz("Europe", ["FRA", "ESP"])
        let attempt = try begin(quiz)
        // As the old rule offered them: all three wrong ones next door.
        let names = ["Belgium", "France", "Switzerland", "Luxembourg"]
        let capitals = ["Paris", "Brussels", "Bern", "Luxembourg"]
        XCTAssertNotNil(try record("France", correct: "France", kind: .name, about: "FRA", picked: "FRA",
                                   choices: names, quiz: quiz, attempt: attempt))
        XCTAssertNotNil(try record("Brussels", correct: "Paris", kind: .capital, about: "FRA", picked: "BEL",
                                   choices: capitals, quiz: quiz, attempt: attempt))
        let before = stored(attempt)
        let shot = snapshot(attempt)
        XCTAssertEqual(before["FRA name"]?.points, 10)
        XCTAssertEqual(before["FRA capital"]?.points, 0)

        let resumed = try begin(quiz)

        XCTAssertEqual(resumed.id, attempt.id)
        XCTAssertNil(resumed.finishedAt)
        XCTAssertEqual(snapshot(resumed), shot)
        XCTAssertEqual(stored(resumed), before)
        XCTAssertNil(try record("Paris", correct: "Paris", kind: .capital, about: "FRA", picked: "FRA",
                                choices: capitals, quiz: quiz, attempt: resumed),
                     "a wrong answer can't be had again")
        XCTAssertEqual(stored(resumed), before)

        // Spain is still to do: it draws new buttons, one from far off.
        let spain = try country("ESP")
        let seed = QuestionSeed.make(attempt: resumed.id, country: "ESP", kind: .name)
        let made = atlas.choices(for: .name, about: spain, excluding: [try country("FRA").id], seed: seed)
        XCTAssertEqual(made.all.count, 4)
        XCTAssertEqual(farButtons(made.countries, correct: made.correct, from: spain).count, 1, "\(made.all)")
        XCTAssertNotNil(try record("Spain", correct: "Spain", kind: .name, about: "ESP", picked: "ESP",
                                   choices: made.all, quiz: quiz, attempt: resumed))
        XCTAssertNotNil(try record("Madrid", correct: "Madrid", kind: .capital, about: "ESP", picked: "ESP",
                                   choices: ["Madrid", "Lisbon"], quiz: quiz, attempt: resumed))
        QuizPlay.finish(resumed, in: family.context, now: TestSupport.morning)

        // Stars and points come from what was recorded.
        let answers = stored(resumed)
        XCTAssertEqual(answers.filter { before[$0.key] != nil }, before)
        XCTAssertEqual(answers.values.reduce(0) { $0 + $1.points }, 30)
        let right = answers.values.count { $0.correct }
        XCTAssertEqual(right, 3)
        XCTAssertEqual(quizStars(correct: UInt32(right), total: UInt32(shot.questionCount)), 2)
        XCTAssertEqual(snapshot(resumed), shot)
    }

    // MARK: - Picking the far one

    func testAWrongFarPickIsRecordedAndMixesUpOnlyTheSecondTime() throws {
        let quiz = family.addQuiz("Guinea-Bissau", ["GNB"])
        let asked = try country("GNB")
        var picked = ""
        for round in 1...2 {
            let attempt = try begin(quiz)
            // The same far country both times, however each sitting draws.
            let made = atlas.choices(for: .name, about: asked, seed: 4)
            let far = try XCTUnwrap(farButtons(made.countries, correct: made.correct, from: asked).first)
            picked = try XCTUnwrap(made.countries[far]).meta.id
            let answer = try XCTUnwrap(try record(far, correct: made.correct, kind: .name, about: "GNB",
                                                  picked: picked, choices: made.all, quiz: quiz,
                                                  attempt: attempt))
            XCTAssertEqual(answer.chosenCountryID, picked)
            XCTAssertFalse(answer.correct)
            XCTAssertEqual(answer.pointsAwarded, 0)
            QuizPlay.finish(attempt, in: family.context, now: TestSupport.morning)

            let data = try KidStatsData.load(kidID: family.kid.id, in: family.context)
            let stats = data.stats(in: .everywhere, of: StatsPlaces(atlas: atlas), window: .allTime,
                                   today: Attendance.today(now: TestSupport.morning))
            XCTAssertEqual(stats.mixUps.count, round == 1 ? 0 : 1, "after round \(round)")
            if round == 2 {
                let mixUp = try XCTUnwrap(stats.mixUps.first)
                XCTAssertEqual(Set([mixUp.countryA, mixUp.countryB]), ["GNB", picked])
            }
        }
    }
}
