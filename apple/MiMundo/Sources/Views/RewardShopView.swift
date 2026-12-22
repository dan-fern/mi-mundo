import SwiftData
import SwiftUI

/// The kid's points, as a button in their top bar that opens the shop.
/// The sheet itself lives in ChildHomeView: this button exists once per
/// ViewThatFits layout, so state kept here would be lost (closing the shop)
/// whenever the bar switches layout, e.g. when the balance gets shorter.
struct PointsButton: View {
    let kid: Profile
    var compact = false
    let onOpen: () -> Void

    var body: some View {
        WithBalance(profileID: kid.id) { balance in
            Button(action: onOpen) {
                Label {
                    Text(PointsStyle.toSpend(balance.available, compact: compact))
                        .monospacedDigit()
                } icon: {
                    Image(systemName: PointsStyle.spendSymbol).foregroundStyle(.orange)
                }
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(PointsStyle.shopSpoken(balance.available))
            .accessibilityIdentifier("pointsButton")
        }
    }
}

/// Requirements §3.5: spend points on rewards a parent set up.
struct RewardShopView: View {
    let kid: Profile

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Reward> { $0.removedAt == nil }, sort: \Reward.cost) private var rewards: [Reward]
    @Query private var redemptions: [Redemption]
    @State private var bought: Redemption?
    @State private var failure: Rewards.RedeemError?

    init(kid: Profile) {
        self.kid = kid
        let id = kid.id
        _redemptions = Query(filter: #Predicate<Redemption> { $0.profileID == id },
                             sort: \Redemption.redeemedAt, order: .reverse)
    }

    private var waiting: [Redemption] { redemptions.filter(\.isWaiting) }

    var body: some View {
        NavigationStack {
            WithBalance(profileID: kid.id) { balance in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        header(balance)
                        if rewards.isEmpty {
                            ContentUnavailableView("No rewards yet", systemImage: "gift",
                                                   description: Text("Ask a grown-up to add some."))
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
                                ForEach(rewards) { reward in
                                    RewardCard(reward: reward, balance: balance) { buy(reward) }
                                }
                            }
                        }
                        if !waiting.isEmpty { waitingList }
                    }
                    .padding(24)
                }
            }
            .navigationTitle("Rewards shop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Couldn't get that", isPresented: Binding(get: { failure != nil },
                                                            set: { if !$0 { failure = nil } })) {
                Button("OK") {}
            } message: {
                Text(failure.map(Self.message) ?? "")
            }
            .sheet(item: $bought) { redemption in
                BoughtView(redemption: redemption)
            }
        }
    }

    private func header(_ balance: PointsBalance) -> some View {
        HStack(spacing: 16) {
            ProfileAvatar(emoji: kid.emoji, size: 56)
            VStack(alignment: .leading) {
                Text("\(balance.available)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("points to spend").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var waitingList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Waiting for a grown-up").font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            ForEach(waiting) { redemption in
                HStack(spacing: 12) {
                    Text(redemption.rewardEmoji).font(.largeTitle)
                    VStack(alignment: .leading) {
                        Text(redemption.rewardName).font(.headline)
                        Text(redemption.redeemedAt.formatted(date: .abbreviated, time: .omitted))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func buy(_ reward: Reward) {
        switch Rewards.redeem(reward, by: kid, in: context) {
        case .success(let redemption): bought = redemption
        case .failure(let error): failure = error
        }
    }

    static func message(_ error: Rewards.RedeemError) -> String {
        switch error {
        case .notEnoughPoints: "You need a few more points for that one."
        case .notInTheShop: "A grown-up just took that one out of the shop."
        case .notAKid, .couldNotSave: "Something went wrong. Please try again, or ask a grown-up."
        }
    }
}

private struct RewardCard: View {
    let reward: Reward
    let balance: PointsBalance
    let onBuy: () -> Void

    /// Asked here, not by the shop, so on iPad the popover points at this
    /// card.
    @State private var confirming = false

    private var affordable: Bool { balance.canAfford(reward.cost) }

    var body: some View {
        Button { confirming = true } label: {
            VStack(spacing: 10) {
                Text(reward.emoji).font(.system(size: 64))
                Text(reward.name)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Text("\(reward.cost) points")
                    .font(.subheadline.bold())
                    .monospacedDigit()
                if !affordable {
                    Text("\(reward.cost - balance.available) more to go")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 190)
            .padding(12)
            // Disabled already dims it: not out of reach twice over.
            .background(.orange.opacity(affordable ? 0.18 : 0.06), in: .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(!affordable)
        .confirmationDialog("Spend \(reward.cost) points on \(reward.name)?", isPresented: $confirming,
                            titleVisibility: .visible) {
            Button("Yes, get it!", action: onBuy)
            Button("Not now", role: .cancel) {}
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(affordable
            ? "\(reward.name), \(reward.cost) points"
            : "\(reward.name), \(reward.cost) points, \(reward.cost - balance.available) more to go")
    }
}

private struct BoughtView: View {
    let redemption: Redemption
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            Text(redemption.rewardEmoji).font(.system(size: 120))
            Text("You got \(redemption.rewardName)!")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text("Show a grown-up to get it.")
                .font(.title3)
                .foregroundStyle(.secondary)
            Button("Yay!") { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(40)
        .presentationDetents([.medium])
    }
}
