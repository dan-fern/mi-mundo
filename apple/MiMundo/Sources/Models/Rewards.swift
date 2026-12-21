import Foundation
import SwiftData
import SwiftUI

/// Version 7 adds the rewards shop (requirements §3.5): rewards a parent
/// sets up and the kids' redemptions. It only adds models, so V6 stores open
/// with a lightweight migration.
enum SchemaV7: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV6.models + [SchemaV7.Reward.self, SchemaV7.Redemption.self]
    }
}

extension SchemaV7 {
    /// Something a kid can spend points on, set up by a parent (often a
    /// real-world treat, e.g. ice cream).
    @Model
    final class Reward {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var cost: Int
        var createdAt: Date
        /// Taken out of the shop. Kept, so the history still makes sense.
        var removedAt: Date?

        init(name: String, emoji: String, cost: Int, createdAt: Date = .now) {
            self.id = UUID()
            self.name = name
            self.emoji = emoji
            self.cost = cost
            self.createdAt = createdAt
        }
    }

    /// A kid spending points on a reward. It keeps its own copy of the
    /// reward's name, emoji and cost, so editing or removing the reward later
    /// doesn't change what was bought or what it cost.
    @Model
    final class Redemption {
        @Attribute(.unique) var id: UUID
        var profileID: UUID
        var rewardID: UUID
        var rewardName: String
        var rewardEmoji: String
        var cost: Int
        var redeemedAt: Date
        /// A parent handed it over.
        var givenAt: Date?
        /// A parent undid it (tapped by mistake, say): the points go back.
        var cancelledAt: Date?

        init(profileID: UUID, reward: Reward, redeemedAt: Date) {
            self.id = UUID()
            self.profileID = profileID
            self.rewardID = reward.id
            self.rewardName = reward.name
            self.rewardEmoji = reward.emoji
            self.cost = reward.cost
            self.redeemedAt = redeemedAt
        }

        var isCancelled: Bool { cancelledAt != nil }
        var isWaiting: Bool { givenAt == nil && cancelledAt == nil }
    }
}

extension Reward {
    static let costRange = 1...10_000
    /// Long enough for "Pick the movie on Friday", short enough to fit a card.
    static let maxNameLength = 40
    static let emojiChoices = ["🍦", "🍪", "🍕", "🎬", "🎮", "📚", "🧸", "🎨", "⚽️", "🛝", "🌙", "🎁"]
}

/// A kid's points: everything their answers earned, less what they've spent.
struct PointsBalance: Equatable {
    var earned: Int
    var spent: Int

    /// The real balance. It can go below zero (§5.3): a parent marking a
    /// flag drawing wrong after its points were spent takes earned below
    /// spent, and later points pay that back first. Parents see this.
    var net: Int { earned - spent }

    /// What's left to spend, as the kid sees it: never below zero, so a kid
    /// never sees a debt.
    var available: Int { max(net, 0) }

    func canAfford(_ cost: Int) -> Bool { cost > 0 && cost <= available }
}

enum Rewards {
    /// Parents have no balance (§3.8): their points are only for comparing.
    static func balance(answers: [QuizAnswer], redemptions: [Redemption]) -> PointsBalance {
        PointsBalance(
            earned: answers.reduce(0) { $0 + max($1.pointsAwarded, 0) },
            spent: redemptions.reduce(0) { $0 + ($1.isCancelled ? 0 : $1.cost) })
    }

    /// Throws if either fetch fails, rather than guessing: a failed fetch of
    /// redemptions read as "nothing spent" would let a kid overspend.
    @MainActor
    static func balance(for profileID: UUID, in context: ModelContext) throws -> PointsBalance {
        let answers = try context.fetch(FetchDescriptor<QuizAnswer>(
            predicate: #Predicate { $0.profileID == profileID }))
        let redemptions = try context.fetch(FetchDescriptor<Redemption>(
            predicate: #Predicate { $0.profileID == profileID }))
        return balance(answers: answers, redemptions: redemptions)
    }

    enum RedeemError: Error, Equatable {
        case notAKid
        case notInTheShop
        case notEnoughPoints
        case couldNotSave
    }

    /// Spends a kid's points on a reward. The balance is checked against
    /// the store, not what a screen last showed, so two quick taps can't
    /// overspend.
    @MainActor
    @discardableResult
    static func redeem(_ reward: Reward, by kid: Profile, in context: ModelContext,
                       now: Date = .now) -> Result<Redemption, RedeemError> {
        guard !kid.isParent else { return .failure(.notAKid) }
        guard reward.removedAt == nil else { return .failure(.notInTheShop) }
        guard let balance = try? balance(for: kid.id, in: context) else { return .failure(.couldNotSave) }
        guard balance.canAfford(reward.cost) else { return .failure(.notEnoughPoints) }
        let redemption = Redemption(profileID: kid.id, reward: reward, redeemedAt: now)
        context.insert(redemption)
        return context.saveOrRollback("redeem reward") ? .success(redemption) : .failure(.couldNotSave)
    }

    @MainActor
    @discardableResult
    static func markGiven(_ redemption: Redemption, in context: ModelContext, now: Date = .now) -> Bool {
        guard redemption.isWaiting else { return false }
        redemption.givenAt = now
        return context.saveOrRollback("give reward")
    }

    /// Puts a redemption marked given by mistake back on the to-hand-out
    /// list. The points stay spent.
    @MainActor
    @discardableResult
    static func markNotGiven(_ redemption: Redemption, in context: ModelContext) -> Bool {
        guard redemption.givenAt != nil, redemption.cancelledAt == nil else { return false }
        redemption.givenAt = nil
        return context.saveOrRollback("ungive reward")
    }

    /// Undoes a redemption that hasn't been handed over: the points go back.
    @MainActor
    @discardableResult
    static func cancel(_ redemption: Redemption, in context: ModelContext, now: Date = .now) -> Bool {
        guard redemption.isWaiting else { return false }
        redemption.cancelledAt = now
        return context.saveOrRollback("cancel reward")
    }

    /// The trimmed name and a cost inside `Reward.costRange`, or nil if the
    /// form can't be saved yet.
    static func validated(name: String, cost: Int) -> (name: String, cost: Int)? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Reward.maxNameLength, Reward.costRange.contains(cost) else { return nil }
        return (trimmed, cost)
    }

    /// The same, for the cost as typed: digits only (spaces around are
    /// fine), so "", "12a" or "-5" can't be saved.
    static func validated(name: String, costText: String) -> (name: String, cost: Int)? {
        let digits = costText.trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
              let cost = Int(digits) else { return nil }
        return validated(name: name, cost: cost)
    }
}

/// Hands its content a kid's live balance (it updates as answers are saved
/// or a parent changes a verdict).
struct WithBalance<Content: View>: View {
    @Query private var answers: [QuizAnswer]
    @Query private var redemptions: [Redemption]
    private let content: (PointsBalance) -> Content

    init(profileID: UUID, @ViewBuilder content: @escaping (PointsBalance) -> Content) {
        _answers = Query(filter: #Predicate<QuizAnswer> { $0.profileID == profileID })
        _redemptions = Query(filter: #Predicate<Redemption> { $0.profileID == profileID })
        self.content = content
    }

    var body: some View {
        content(Rewards.balance(answers: answers, redemptions: redemptions))
    }
}
