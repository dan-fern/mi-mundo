import SwiftData
import SwiftUI

/// Parent side of the rewards shop (requirements §3.5): set up rewards, see
/// what the kids have bought, and mark each one given.
struct RewardsParentView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Reward.cost) private var allRewards: [Reward]
    @Query(sort: \Redemption.redeemedAt, order: .reverse) private var redemptions: [Redemption]
    @Query(sort: \Profile.createdAt) private var profiles: [Profile]
    @State private var adding = false
    @State private var editing: Reward?

    private var rewards: [Reward] { allRewards.filter { $0.removedAt == nil } }
    private var waiting: [Redemption] { redemptions.filter(\.isWaiting) }
    private var history: [Redemption] { redemptions.filter { !$0.isWaiting } }

    private func kidName(_ id: UUID) -> String {
        profiles.first { $0.id == id }?.name ?? "A kid"
    }

    var body: some View {
        List {
            Section {
                if waiting.isEmpty {
                    Text("Nothing to hand out right now.").foregroundStyle(.secondary)
                }
                ForEach(waiting) { redemption in
                    HStack {
                        RedemptionRow(redemption: redemption, kidName: kidName(redemption.profileID))
                        Spacer()
                        Button("Given") { Rewards.markGiven(redemption, in: context) }
                            .buttonStyle(.borderedProminent)
                    }
                    .swipeActions {
                        Button("Undo, give points back", systemImage: "arrow.uturn.backward") {
                            Rewards.cancel(redemption, in: context)
                        }
                        .tint(.orange)
                    }
                }
            } header: {
                Text("To hand out")
            } footer: {
                if !waiting.isEmpty {
                    Text("Swipe one to undo it and give the points back.")
                }
            }

            Section("Rewards in the shop") {
                if rewards.isEmpty {
                    Text("No rewards yet. Add one so the kids have something to spend points on.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rewards) { reward in
                    Button {
                        editing = reward
                    } label: {
                        HStack(spacing: 12) {
                            Text(reward.emoji).font(.title)
                            Text(reward.name)
                            Spacer()
                            Text("\(reward.cost) points").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            reward.removedAt = .now
                            context.saveOrRollback("remove reward")
                        }
                    }
                }
                Button {
                    adding = true
                } label: {
                    Label("Add a reward", systemImage: "plus.circle.fill")
                }
            }

            if !history.isEmpty {
                Section("History") {
                    ForEach(history) { redemption in
                        HStack {
                            RedemptionRow(redemption: redemption, kidName: kidName(redemption.profileID))
                            Spacer()
                            if let givenAt = redemption.givenAt {
                                Text("Given \(givenAt.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                Text("Undone, points back").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Rewards")
        .sheet(isPresented: $adding) {
            RewardEditor(title: "Add a reward", saveTitle: "Add") { name, emoji, cost in
                context.insert(Reward(name: name, emoji: emoji, cost: cost))
                context.saveOrRollback("add reward")
            }
        }
        .sheet(item: $editing) { reward in
            RewardEditor(title: "Edit reward", saveTitle: "Save", name: reward.name, emoji: reward.emoji,
                         cost: reward.cost) { name, emoji, cost in
                // Past redemptions keep their own copy, so this changes
                // only what the shop shows from now on.
                reward.name = name
                reward.emoji = emoji
                reward.cost = cost
                context.saveOrRollback("edit reward")
            }
        }
    }
}

private struct RedemptionRow: View {
    let redemption: Redemption
    let kidName: String

    var body: some View {
        HStack(spacing: 12) {
            Text(redemption.rewardEmoji).font(.title)
            VStack(alignment: .leading) {
                Text("\(kidName): \(redemption.rewardName)").font(.headline)
                Text("\(redemption.cost) points · \(redemption.redeemedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RewardEditor: View {
    let title: String
    let saveTitle: String
    let onSave: (String, String, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var cost: Int

    init(title: String, saveTitle: String, name: String = "", emoji: String = Reward.emojiChoices[0],
         cost: Int = 100, onSave: @escaping (String, String, Int) -> Void) {
        self.title = title
        self.saveTitle = saveTitle
        self.onSave = onSave
        _name = State(initialValue: name)
        _emoji = State(initialValue: emoji)
        _cost = State(initialValue: cost)
    }

    private var valid: (name: String, cost: Int)? { Rewards.validated(name: name, cost: cost) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Reward") {
                    TextField("e.g. Ice cream", text: $name)
                        .accessibilityIdentifier("rewardName")
                    LabeledContent("Points") {
                        TextField("Points", value: $cost, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("rewardCost")
                    }
                }
                Section("Picture") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 56))], spacing: 12) {
                        ForEach(Reward.emojiChoices, id: \.self) { choice in
                            Button {
                                emoji = choice
                            } label: {
                                Text(choice)
                                    .font(.largeTitle)
                                    .frame(width: 56, height: 56)
                                    .background(emoji == choice ? Color.accentColor.opacity(0.25) : .clear,
                                                in: .rect(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(emoji == choice ? .isSelected : [])
                        }
                    }
                }
                Section {
                } footer: {
                    Text("For a sense of scale: a right first-try answer is worth 10 points by default, a drawn flag 15.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle) {
                        if let valid { onSave(valid.name, emoji, valid.cost) }
                        dismiss()
                    }
                    .disabled(valid == nil)
                }
            }
        }
    }
}
