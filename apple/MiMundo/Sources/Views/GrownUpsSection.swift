import SwiftData
import SwiftUI

/// Parent home's "Grown-ups" (UX review A3, A4): every parent, you first.
/// Your own row edits your name and avatar; "Change my PIN" asks for the
/// old PIN, then the new one twice. Anyone can add another grown-up, who
/// gets their own PIN (requirements §2: all parents are equal admins).
struct GrownUpsSection: View {
    let me: Profile

    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Profile> { $0.roleRaw == "parent" }, sort: \Profile.createdAt)
    private var parents: [Profile]
    @State private var adding = false
    @State private var editingMe = false
    @State private var changingPIN = false

    var body: some View {
        Section("Grown-ups") {
            ForEach(Profiles.grownUps(parents, me: me)) { parent in
                row(parent)
            }
            Button {
                changingPIN = true
            } label: {
                Label("Change my PIN", systemImage: "lock.rotation")
            }
            Button {
                adding = true
            } label: {
                Label("Add a grown-up", systemImage: "person.badge.plus")
            }
        }
        .sheet(isPresented: $adding) {
            FirstRunView(addingGrownUp: true, onCancel: { adding = false }) { _ in adding = false }
        }
        .sheet(isPresented: $editingMe) {
            KidEditor(title: "Edit your profile", saveTitle: "Save", name: me.name, emoji: me.emoji,
                      namePrompt: "Your name") { name, emoji in
                me.name = name
                me.emoji = emoji
                context.saveOrRollback("edit parent")
            }
        }
        .sheet(isPresented: $changingPIN) {
            ChangePINView(parent: me) { changingPIN = false }
        }
    }

    @ViewBuilder
    private func row(_ parent: Profile) -> some View {
        if parent.id == me.id {
            Button {
                editingMe = true
            } label: {
                GrownUpRow(parent: parent, isMe: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit your name and avatar")
        } else {
            GrownUpRow(parent: parent, isMe: false)
        }
    }
}

private struct GrownUpRow: View {
    let parent: Profile
    let isMe: Bool

    var body: some View {
        HStack(spacing: 16) {
            ProfileAvatar(emoji: parent.emoji, size: 40)
            Text(parent.name).font(.headline)
            if isMe {
                Text("You")
                    .font(.footnote.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.15), in: .capsule)
            }
            Spacer()
            if isMe {
                Image(systemName: "pencil")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Old PIN (with the usual lockout), then the new PIN twice.
struct ChangePINView: View {
    let parent: Profile
    let onDone: () -> Void

    private enum Step: Equatable {
        case old
        case new
        case confirm(String)
    }

    @Environment(\.modelContext) private var context
    @State private var step = Step.old

    var body: some View {
        switch step {
        case .old:
            PinPadView(title: "Change your PIN", subtitle: "First, your PIN now",
                       lockedUntil: parent.pinLockedUntil, onCancel: onDone,
                       onComplete: checkOld)
                .id("old")
        case .new:
            PinPadView(title: "Choose a new PIN", subtitle: "4 digits", onCancel: onDone) { pin in
                step = .confirm(pin)
                return .accepted
            }
            .id("new")
        case .confirm(let first):
            PinPadView(title: "Enter it again", subtitle: "Just to be sure",
                       onCancel: { step = .new }) { pin in
                saveNew(pin, first: first)
            }
            .id("confirm")
        }
    }

    private func checkOld(_ pin: String) -> PinVerdict {
        switch PIN.attempt(pin, for: parent, in: context) {
        case .accepted:
            step = .new
            return .accepted
        case .wrong:
            return .rejected(PIN.wrongMessage(afterFailures: parent.failedPINAttempts))
        case .locked:
            return .rejected(nil)
        }
    }

    private func saveNew(_ pin: String, first: String) -> PinVerdict {
        guard pin == first else { return .rejected(PIN.mismatchMessage) }
        PIN.set(pin, on: parent)
        guard context.saveOrRollback("change PIN") else { return .rejected("That didn't save. Please try again.") }
        onDone()
        return .accepted
    }
}
