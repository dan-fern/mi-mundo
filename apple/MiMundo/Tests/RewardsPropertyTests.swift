import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// A tiny deterministic generator (SplitMix64) so property loops replay
/// exactly from their seed.
private struct PropertyRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Property-style tests of the shop's saved state: random buys, gives and
/// undos from fixed seeds, checked against an independent model. (The
/// balance arithmetic has its own property tests in the Rust core.) A failure
/// message names the seed (and step) so it can be replayed.
@MainActor
final class RewardsPropertyTests: XCTestCase {
    private enum State { case waiting, given, cancelled }
    private struct Bought { var cost: Int; var state: State }

    /// Each answer gets its own made-up country: an answer is unique per
    /// sitting, country and question, so reusing one would replace it.
    private func earn(_ points: Int, family: Family, quiz: QuizSet, attempt: QuizAttempt,
                      country: String = UUID().uuidString) {
        let answer = QuizAnswer(attempt: attempt, countryID: country, kind: .name, chosen: "France",
                                chosenCountryID: country, correctAnswer: "France", choices: [],
                                basePoints: max(points, 0), multipleChoice: false, askedAt: nil,
                                answeredAt: TestSupport.morning)
        // Set directly so the test controls exactly what was earned (even negatives).
        answer.pointsAwarded = points
        family.context.insert(answer)
    }

    private func makeAttempt(_ family: Family) -> (QuizSet, QuizAttempt) {
        let quiz = family.addQuiz("Europe")
        let attempt = QuizAttempt(profile: family.kid, quiz: quiz, run: 1, day: 1, number: 1,
                                  startedAt: TestSupport.morning, targets: [])
        family.context.insert(attempt)
        return (quiz, attempt)
    }

    // MARK: - Random operation sequences

    func testRandomOperationsMatchAnIndependentModelAndNeverOverspend() throws {
        for seed in UInt64(100)...104 {
            var rng = PropertyRNG(seed: seed)
            let family = try Family()
            let (quiz, attempt) = makeAttempt(family)
            var shop: [Reward] = []
            for cost in [1, 3, 5, 8, 13, 21, 34, 55] {
                let reward = Reward(name: "R\(cost)", emoji: "🎁", cost: cost)
                family.context.insert(reward)
                shop.append(reward)
            }
            try family.context.save()

            var earned = 0
            var bought: [Bought] = []
            var records: [Redemption] = []

            func spent() -> Int { bought.reduce(0) { $0 + ($1.state == .cancelled ? 0 : $1.cost) } }

            for step in 0..<120 {
                let ctx = "seed \(seed) step \(step)"
                switch Int.random(in: 0..<100, using: &rng) {
                case 0..<30:
                    let points = Int.random(in: 1...40, using: &rng)
                    earn(points, family: family, quiz: quiz, attempt: attempt)
                    try family.context.save()
                    earned += points
                case 30..<70:
                    let reward = shop.randomElement(using: &rng)!
                    let affordable = reward.cost <= max(earned - spent(), 0)
                    let result = Rewards.redeem(reward, by: family.kid, in: family.context,
                                                now: TestSupport.morning(plusDays: step))
                    switch result {
                    case .success(let redemption):
                        XCTAssertTrue(affordable, "bought something unaffordable: \(ctx)")
                        bought.append(Bought(cost: reward.cost, state: .waiting))
                        records.append(redemption)
                        XCTAssertLessThanOrEqual(spent(), earned, "overspent at purchase: \(ctx)")
                    case .failure(let error):
                        XCTAssertFalse(affordable, "refused an affordable reward (\(error)): \(ctx)")
                        XCTAssertEqual(error, .notEnoughPoints, ctx)
                    }
                case 70..<85:
                    guard !records.isEmpty else { break }
                    let i = Int.random(in: 0..<records.count, using: &rng)
                    let ok = Rewards.markGiven(records[i], in: family.context)
                    XCTAssertEqual(ok, bought[i].state == .waiting, "give result: \(ctx)")
                    if ok { bought[i].state = .given }
                default:
                    guard !records.isEmpty else { break }
                    let i = Int.random(in: 0..<records.count, using: &rng)
                    let ok = Rewards.cancel(records[i], in: family.context)
                    XCTAssertEqual(ok, bought[i].state == .waiting, "cancel result: \(ctx)")
                    if ok { bought[i].state = .cancelled }
                }
                let balance = try! Rewards.balance(for: family.kid.id, in: family.context)
                XCTAssertEqual(balance, PointsBalance(earned: earned, spent: spent()), "balance vs model: \(ctx)")
                XCTAssertLessThanOrEqual(balance.spent, balance.earned, "spent > earned: \(ctx)")
                XCTAssertEqual(balance.available, earned - spent(), ctx)
            }
            XCTAssertEqual(family.fetchAll(Redemption.self).count, bought.count, "seed \(seed)")
        }
    }

    // MARK: - Give / cancel

    func testGiveAndCancelAreIdempotentAndMutuallyExclusive() throws {
        for seed in UInt64(200)...204 {
            var rng = PropertyRNG(seed: seed)
            let family = try Family()
            let (quiz, attempt) = makeAttempt(family)
            earn(1_000, family: family, quiz: quiz, attempt: attempt)
            let reward = Reward(name: "Ice cream", emoji: "🍦", cost: 7)
            family.context.insert(reward)
            try family.context.save()

            for round in 0..<20 {
                let ctx = "seed \(seed) round \(round)"
                let redemption = try Rewards.redeem(reward, by: family.kid, in: family.context).get()
                let spentBefore = try! Rewards.balance(for: family.kid.id, in: family.context).spent
                let ops = (0..<Int.random(in: 2...6, using: &rng)).map { _ in Bool.random(using: &rng) } // true = give
                let firstTime = TestSupport.morning(plusDays: round + 1)
                for (n, give) in ops.enumerated() {
                    let when = n == 0 ? firstTime : TestSupport.morning(plusDays: round + 100 + n)
                    let ok = give
                        ? Rewards.markGiven(redemption, in: family.context, now: when)
                        : Rewards.cancel(redemption, in: family.context, now: when)
                    XCTAssertEqual(ok, n == 0, "only the first op may succeed (op \(n), give \(give)): \(ctx)")
                }
                let firstWasGive = ops[0]
                XCTAssertEqual(redemption.givenAt != nil, firstWasGive, ctx)
                XCTAssertEqual(redemption.cancelledAt != nil, !firstWasGive, ctx)
                XCTAssertFalse(redemption.givenAt != nil && redemption.cancelledAt != nil, "both given and cancelled: \(ctx)")
                XCTAssertEqual(redemption.givenAt ?? redemption.cancelledAt, firstTime, "timestamp changed by a later op: \(ctx)")
                XCTAssertFalse(redemption.isWaiting, ctx)
                let spentAfter = try! Rewards.balance(for: family.kid.id, in: family.context).spent
                XCTAssertEqual(spentAfter, firstWasGive ? spentBefore : spentBefore - reward.cost, ctx)
            }
        }
    }

}
