import Foundation
import SwiftData
import XCTest
@testable import MiMundo

/// Rewards and redemptions on a real on-disk store: what survives closing
/// and reopening, opening old stores and then writing rewards, and the
/// "waiting" fetch the parent's screen relies on.
@MainActor
final class RewardsPersistenceTests: XCTestCase {
    private var directory: URL!
    private typealias F = FixtureWriter

    private let kidID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!
    private let created = Date(timeIntervalSince1970: 1_768_392_000)
    private let redeemed = Date(timeIntervalSince1970: 1_768_395_600)
    private let given = Date(timeIntervalSince1970: 1_768_399_200)
    private let cancelled = Date(timeIntervalSince1970: 1_768_402_800)
    private let removed = Date(timeIntervalSince1970: 1_768_406_400)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rewards-persistence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Helpers

    private func fixtureCopy(_ version: Int) throws -> URL {
        let bundle = Bundle(for: RewardsPersistenceTests.self)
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

    private func freshStoreURL() -> URL {
        directory.appendingPathComponent("fresh.store")
    }

    private func waiting(in context: ModelContext) throws -> [Redemption] {
        try context.fetch(FetchDescriptor<Redemption>(
            predicate: #Predicate<Redemption> { $0.givenAt == nil && $0.cancelledAt == nil },
            sortBy: [SortDescriptor(\.rewardName)]))
    }

    // MARK: - Round trip

    func testRewardsAndRedemptionsKeepEveryFieldAfterReopening() throws {
        let store = freshStoreURL()
        var rewardID = UUID()
        var redemptionID = UUID()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            let reward = Reward(name: "Ice cream", emoji: "🍦", cost: 25, createdAt: created)
            reward.removedAt = removed
            context.insert(reward)
            let redemption = Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed)
            redemption.givenAt = given
            redemption.cancelledAt = cancelled
            context.insert(redemption)
            try context.save()
            rewardID = reward.id
            redemptionID = redemption.id
        }
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        let rewards = try context.fetch(FetchDescriptor<Reward>())
        XCTAssertEqual(rewards.count, 1)
        let reward = try XCTUnwrap(rewards.first)
        XCTAssertEqual(reward.id, rewardID)
        XCTAssertEqual(reward.name, "Ice cream")
        XCTAssertEqual(reward.emoji, "🍦")
        XCTAssertEqual(reward.cost, 25)
        XCTAssertEqual(reward.createdAt, created)
        XCTAssertEqual(reward.removedAt, removed)

        let redemptions = try context.fetch(FetchDescriptor<Redemption>())
        XCTAssertEqual(redemptions.count, 1)
        let redemption = try XCTUnwrap(redemptions.first)
        XCTAssertEqual(redemption.id, redemptionID)
        XCTAssertEqual(redemption.profileID, kidID)
        XCTAssertEqual(redemption.rewardID, rewardID)
        XCTAssertEqual(redemption.rewardName, "Ice cream")
        XCTAssertEqual(redemption.rewardEmoji, "🍦")
        XCTAssertEqual(redemption.cost, 25)
        XCTAssertEqual(redemption.redeemedAt, redeemed)
        XCTAssertEqual(redemption.givenAt, given)
        XCTAssertEqual(redemption.cancelledAt, cancelled)
    }

    func testOptionalDatesStayNilAfterReopening() throws {
        let store = freshStoreURL()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            let reward = Reward(name: "Cookie", emoji: "🍪", cost: 5, createdAt: created)
            context.insert(reward)
            context.insert(Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed))
            try context.save()
        }
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        let reward = try XCTUnwrap(try context.fetch(FetchDescriptor<Reward>()).first)
        XCTAssertNil(reward.removedAt)
        let redemption = try XCTUnwrap(try context.fetch(FetchDescriptor<Redemption>()).first)
        XCTAssertNil(redemption.givenAt)
        XCTAssertNil(redemption.cancelledAt)
        XCTAssertTrue(redemption.isWaiting)
    }

    // MARK: - Store check

    func testAFreshCurrentStoreChecksAsUsable() throws {
        let store = freshStoreURL()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            context.insert(Reward(name: "Pizza", emoji: "🍕", cost: 40, createdAt: created))
            try context.save()
        }
        XCTAssertEqual(Persistence.check(storeAt: store), .usable)
    }

    // MARK: - Old stores accept rewards

    func testEveryOldStoreAcceptsARewardAndARedemptionAndReopensWithThem() throws {
        for version in [1, 2, 4, 5, 6] {
            let store = try fixtureCopy(version)
            var rewardID = UUID()
            do {
                let container = try openCurrent(store) // keep it: its context traps once it is freed
                let context = container.mainContext
                let reward = Reward(name: "Movie night", emoji: "🎬", cost: 30, createdAt: created)
                context.insert(reward)
                context.insert(Redemption(profileID: F.kidID, reward: reward, redeemedAt: redeemed))
                try context.save()
                rewardID = reward.id
            }
            XCTAssertEqual(Persistence.check(storeAt: store), .usable, "v\(version)")
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            let rewards = try context.fetch(FetchDescriptor<Reward>())
            XCTAssertEqual(rewards.map(\.id), [rewardID], "v\(version)")
            XCTAssertEqual(rewards.first?.name, "Movie night", "v\(version)")
            let redemptions = try context.fetch(FetchDescriptor<Redemption>())
            XCTAssertEqual(redemptions.count, 1, "v\(version)")
            XCTAssertEqual(redemptions.first?.rewardID, rewardID, "v\(version)")
            XCTAssertEqual(redemptions.first?.profileID, F.kidID, "v\(version)")
            XCTAssertEqual(redemptions.first?.cost, 30, "v\(version)")
            // The family's own data is still there beside the new tables.
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<Profile>()), 2, "v\(version)")
            try FileManager.default.removeItem(at: store)
        }
    }

    // MARK: - Snapshots outlive the reward

    func testARedemptionKeepsItsSnapshotWhenTheRewardIsDeletedOutright() throws {
        let store = freshStoreURL()
        var rewardID = UUID()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            let reward = Reward(name: "Lego", emoji: "🧸", cost: 60, createdAt: created)
            context.insert(reward)
            context.insert(Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed))
            try context.save()
            rewardID = reward.id
            context.delete(reward)
            try context.save()
        }
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Reward>()), 0)
        let redemption = try XCTUnwrap(try context.fetch(FetchDescriptor<Redemption>()).first)
        XCTAssertEqual(redemption.rewardID, rewardID)
        XCTAssertEqual(redemption.rewardName, "Lego")
        XCTAssertEqual(redemption.rewardEmoji, "🧸")
        XCTAssertEqual(redemption.cost, 60)
        XCTAssertEqual(redemption.redeemedAt, redeemed)
        XCTAssertTrue(redemption.isWaiting)
    }

    func testARemovedRewardAndItsRedemptionsStayOnDisk() throws {
        let store = freshStoreURL()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            let reward = Reward(name: "Park trip", emoji: "🛝", cost: 15, createdAt: created)
            context.insert(reward)
            context.insert(Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed))
            try context.save()
            reward.removedAt = removed
            try context.save()
        }
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        let reward = try XCTUnwrap(try context.fetch(FetchDescriptor<Reward>()).first)
        XCTAssertEqual(reward.removedAt, removed)
        let redemption = try XCTUnwrap(try context.fetch(FetchDescriptor<Redemption>()).first)
        XCTAssertEqual(redemption.rewardID, reward.id)
        XCTAssertEqual(redemption.rewardName, "Park trip")
    }

    // MARK: - Ids

    func testEveryRewardGetsItsOwnIdAndTheyStayDistinctAfterReopening() throws {
        let store = freshStoreURL()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            for number in 0..<20 {
                context.insert(Reward(name: "Treat \(number)", emoji: "🎁", cost: number + 1, createdAt: created))
            }
            try context.save()
        }
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        let rewards = try context.fetch(FetchDescriptor<Reward>())
        XCTAssertEqual(rewards.count, 20)
        XCTAssertEqual(Set(rewards.map(\.id)).count, 20)
        XCTAssertEqual(Set(rewards.map(\.name)).count, 20)
    }

    func testTwoRewardsWithTheSameIdBecomeOneRecord() throws {
        // `id` is `.unique`: SwiftData upserts rather than keeping two rows.
        let store = freshStoreURL()
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        let first = Reward(name: "Ice cream", emoji: "🍦", cost: 10, createdAt: created)
        context.insert(first)
        try context.save()
        let clash = Reward(name: "Gelato", emoji: "🍦", cost: 12, createdAt: created)
        clash.id = first.id
        context.insert(clash)
        try context.save()
        let rewards = try context.fetch(FetchDescriptor<Reward>())
        XCTAssertEqual(rewards.count, 1)
        XCTAssertEqual(rewards.first?.id, first.id)
    }

    // MARK: - Waiting fetch

    func testTheWaitingFetchReturnsExactlyTheRedemptionsStillWaiting() throws {
        let store = freshStoreURL()
        do {
            let container = try openCurrent(store) // keep it: its context traps once it is freed
            let context = container.mainContext
            let reward = Reward(name: "Template", emoji: "🎁", cost: 1, createdAt: created)
            context.insert(reward)
            func add(_ name: String, given: Date? = nil, cancelled: Date? = nil) {
                reward.name = name
                let redemption = Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed)
                redemption.givenAt = given
                redemption.cancelledAt = cancelled
                context.insert(redemption)
            }
            add("A waiting")
            add("B given", given: given)
            add("C cancelled", cancelled: cancelled)
            add("D waiting")
            add("E given and cancelled", given: given, cancelled: cancelled)
            try context.save()
        }
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Redemption>()), 5)
        XCTAssertEqual(try waiting(in: context).map(\.rewardName), ["A waiting", "D waiting"])
        // The fetch agrees with the model's own idea of waiting.
        let all = try context.fetch(FetchDescriptor<Redemption>())
        XCTAssertEqual(Set(all.filter(\.isWaiting).map(\.rewardName)), ["A waiting", "D waiting"])
    }

    func testAWaitingRedemptionLeavesTheWaitingFetchOnceGivenOrCancelledAndSaved() throws {
        let store = freshStoreURL()
        let container = try openCurrent(store) // keep it: its context traps once it is freed
        let context = container.mainContext
        let reward = Reward(name: "Cookie", emoji: "🍪", cost: 5, createdAt: created)
        context.insert(reward)
        let one = Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed)
        let two = Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed)
        let three = Redemption(profileID: kidID, reward: reward, redeemedAt: redeemed)
        [one, two, three].forEach { context.insert($0) }
        try context.save()
        XCTAssertEqual(try waiting(in: context).count, 3)
        XCTAssertTrue(Rewards.markGiven(one, in: context, now: given))
        XCTAssertTrue(Rewards.cancel(two, in: context, now: cancelled))
        let left = try waiting(in: context)
        XCTAssertEqual(left.map(\.id), [three.id])
    }
}
