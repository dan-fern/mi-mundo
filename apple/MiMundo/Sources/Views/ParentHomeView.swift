import MiMundoCore
import SwiftData
import SwiftUI

/// Parent home: manage kids, their attendance and points, and the rewards
/// shop. A kid's row opens their page (stats, Edit, Archive).
struct ParentHomeView: View {
    let parent: Profile
    let onSwitchPlayer: () -> Void

    @Environment(\.modelContext) private var context
    @Query(sort: \Profile.createdAt) private var profiles: [Profile]
    @State private var addingKid = false
    /// The quiz being played: held by the screen, as on kid home, not by its list row.
    @State private var playing: QuizSet?
    @State private var kidToDelete: Profile?
    @State private var showDiagnostics = false
    @Query(filter: Redemption.waiting)
    private var waitingRedemptions: [Redemption]
    @AppStorage(DrawingsLooked.key) private var lastLookedAtDrawings = 0.0
    @State private var movedAside = UserDefaults.standard.object(forKey: Persistence.movedAsideKey) as? Date

    private var kids: [Profile] { profiles.filter { !$0.isParent && !$0.isArchived } }
    private var archivedKids: [Profile] { profiles.filter { !$0.isParent && $0.isArchived } }
    private var rewardsToHandOut: Int { waitingRedemptions.count }

    var body: some View {
        NavigationStack {
            List {
                if let movedAside {
                    Section {
                        Label {
                            Text("On \(movedAside.formatted(date: .abbreviated, time: .shortened)) the app's saved data couldn't be opened, so it started fresh. The old data was kept on this iPad as a backup; ask for help if you need it back.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        Button("Dismiss") {
                            UserDefaults.standard.removeObject(forKey: Persistence.movedAsideKey)
                            self.movedAside = nil
                        }
                    }
                }
                WaitingSection(redemptions: waitingRedemptions, profiles: profiles,
                               lastLooked: lastLookedAtDrawings)

                Section {
                    NavigationLink {
                        ParentMapView(parent: parent)
                    } label: {
                        Label("Explore the world map", systemImage: "globe.americas.fill")
                    }
                }

                QuizOfTheDaySection(parent: parent) { playing = $0 }

                Section {
                    NavigationLink {
                        DrawingReviewView()
                    } label: {
                        Label("Flag drawings", systemImage: "flag.fill")
                    }
                    NavigationLink {
                        RewardsParentView()
                    } label: {
                        Label("Rewards", systemImage: "gift.fill")
                            .badge(rewardsToHandOut)
                    }
                }

                GrownUpsSection(me: parent)

                Section("Kids") {
                    if kids.isEmpty {
                        Text("No kids yet. Add one to get started.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(kids) { kid in
                        // Progress, then Edit and Archive (UX review A5).
                        NavigationLink(value: kid) { KidRow(kid: kid) }
                    }
                    Button {
                        addingKid = true
                    } label: {
                        Label("Add a kid", systemImage: "plus.circle.fill")
                    }
                }

                if !archivedKids.isEmpty {
                    Section {
                        ForEach(archivedKids) { kid in
                            HStack(spacing: 16) {
                                ProfileAvatar(emoji: kid.emoji, size: 40)
                                Text(kid.name).foregroundStyle(.secondary)
                                Spacer()
                                Button("Restore") { restore(kid) }
                                    .buttonStyle(.bordered)
                            }
                            .swipeActions {
                                Button("Delete forever", systemImage: "trash", role: .destructive) {
                                    kidToDelete = kid
                                }
                            }
                        }
                    } header: {
                        Text("Archived")
                    } footer: {
                        Text("Archived kids are hidden from \u{201C}Who's playing?\u{201D} but keep all their progress. Swipe to delete one forever.")
                    }
                }

                Section("About") {
                    LabeledContent("New days start at", value: "11 pm US Eastern")
                    NavigationLink("Credits") { CreditsView() }
                    DisclosureGroup("Diagnostics", isExpanded: $showDiagnostics) {
                        LabeledContent("Today's game day", value: gameDayLabel(day: Attendance.today()))
                        LabeledContent("Rust core", value: coreVersion())
                    }
                    .foregroundStyle(.secondary)
                }
            }
            // By value: the kid page opens countries with its own
            // `navigationDestination`. Under a `NavigationLink { KidPageView }`
            // here, SwiftUI could rebuild the page for ever as one opened,
            // and the app hung.
            .navigationDestination(for: Profile.self) { KidPageView(kid: $0, parent: parent) }
            // By value too: a "Waiting for you" row goes away once its
            // screen has dealt with it, and the screen must stay open.
            .navigationDestination(for: WaitingSection.Destination.self) { destination in
                switch destination {
                case .rewards: RewardsParentView()
                case .drawings: DrawingReviewView()
                }
            }
            .navigationTitle("Hi, \(parent.name)")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onSwitchPlayer) {
                        Label("Switch player", systemImage: "person.2.fill")
                    }
                }
            }
            .fullScreenCover(item: $playing) { QuizPlayView(quiz: $0, profile: parent) }
            .sheet(isPresented: $addingKid) {
                KidEditor(title: "Add a kid", saveTitle: "Add") { name, emoji in
                    context.insert(Profile(name: name, emoji: emoji, role: .child))
                    context.saveOrRollback("add kid")
                }
            }
            .confirmationDialog(
                "Delete \(kidToDelete?.name ?? "") forever?",
                isPresented: Binding(
                    get: { kidToDelete != nil },
                    set: { if !$0 { kidToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete forever", role: .destructive) {
                    if let kidToDelete { deleteForever(kidToDelete) }
                }
            } message: {
                Text("This permanently deletes their profile, attendance, quiz results, rewards and history on this iPad. It can't be undone.")
            }
        }
    }

    private func restore(_ kid: Profile) {
        kid.archivedAt = nil
        context.saveOrRollback("restore kid")
    }

    /// All-or-nothing: if anything fails, nothing is deleted.
    private func deleteForever(_ kid: Profile) {
        Profiles.deleteForever(kid, in: context)
        kidToDelete = nil
    }
}

/// Bought rewards not handed over yet, and drawings no grown-up has looked
/// at (UX review B2). Nothing at all when there's neither.
private struct WaitingSection: View {
    enum Destination: Hashable { case rewards, drawings }

    let redemptions: [Redemption]
    let profiles: [Profile]
    let lastLooked: Double

    /// Only those that could be new: each drawing carries all its strokes,
    /// and the history only grows. `new_drawings` is still the rule.
    @Query private var drawings: [FlagDrawing]

    init(redemptions: [Redemption], profiles: [Profile], lastLooked: Double) {
        self.redemptions = redemptions
        self.profiles = profiles
        self.lastLooked = lastLooked
        let since = Date(timeIntervalSinceReferenceDate: lastLooked)
        _drawings = Query(filter: #Predicate<FlagDrawing> { $0.drawnAt > since && $0.parentVerdict == nil })
    }

    private var found: NewDrawings {
        let seen = drawings.map { drawing in
            DrawingSeen(artistId: drawing.profileID.uuidString,
                        drawnAt: drawing.drawnAt.timeIntervalSinceReferenceDate,
                        hasVerdict: drawing.parentVerdict != nil)
        }
        let kids = profiles.filter { !$0.isParent && !$0.isArchived }.map(\.id.uuidString)
        return newDrawings(drawings: seen, kidIds: kids, lastLooked: lastLooked)
    }

    private var oldestFirst: [Redemption] {
        redemptions.sorted { $0.redeemedAt < $1.redeemedAt }
    }

    var body: some View {
        let found = found
        if !redemptions.isEmpty || found.count > 0 {
            Section("Waiting for you") {
                ForEach(oldestFirst) { redemption in
                    NavigationLink(value: Destination.rewards) {
                        WaitingRow(title: "\(name(redemption.profileID.uuidString)) bought \(redemption.rewardName)",
                                   detail: "To hand over · bought \(redemption.redeemedAt.formatted(.dateTime.month(.abbreviated).day()))")
                    }
                }
                if found.count > 0 {
                    NavigationLink(value: Destination.drawings) {
                        let who = found.artistIds.map(name).formatted(.list(type: .and))
                        WaitingRow(title: found.count == 1 ? "1 new flag drawing" : "\(found.count) new flag drawings",
                                   detail: "From \(who) · have a look")
                    }
                }
            }
        }
    }

    private func name(_ id: String) -> String {
        profiles.first { $0.id.uuidString == id }?.name ?? "Someone"
    }
}

private struct WaitingRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct KidRow: View {
    let kid: Profile

    var body: some View {
        HStack(spacing: 16) {
            ProfileAvatar(emoji: kid.emoji, size: 48)
            WithAttendance(childID: kid.id) { summary in
                VStack(alignment: .leading, spacing: 4) {
                    Text(kid.name).font(.headline)
                    WithBalance(profileID: kid.id) { balance in
                        // The real balance: it can be below zero (§5.3).
                        Text("Played \(summary.daysPlayedLast7) of the last 7 days · streak \(summary.streak) · \(balance.net) points")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                AttendanceGauge(summary: summary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}

/// Name + avatar editor for adding or editing a kid (or your own profile).
struct KidEditor: View {
    let title: String
    let saveTitle: String
    let namePrompt: String
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String

    init(
        title: String,
        saveTitle: String,
        name: String = "",
        emoji: String = Profile.emojiChoices[0],
        namePrompt: String = "Kid's name",
        onSave: @escaping (String, String) -> Void
    ) {
        self.title = title
        self.saveTitle = saveTitle
        self.namePrompt = namePrompt
        self.onSave = onSave
        _name = State(initialValue: name)
        _emoji = State(initialValue: emoji)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            ScrollView {
                ProfileDetailsForm(name: $name, emoji: $emoji, namePrompt: namePrompt)
                    .padding(32)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle) {
                        onSave(trimmedName, emoji)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
        }
    }
}

/// Licenses and credits for the bundled map data and flags (the flag-icons
/// MIT notice must ship with the app). Shows THIRD_PARTY_NOTICES.md.
private struct CreditsView: View {
    private let text: String = {
        guard let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "Credits are missing from this build." }
        return text
    }()

    var body: some View {
        ScrollView {
            Text(text)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }
}
