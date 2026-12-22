import Foundation
import SwiftData

enum Role: String, Codable, Sendable {
    case parent
    case child
}

extension SchemaV1 {
    /// A player on this iPad. Parents have a PIN; children don't.
    @Model
    final class Profile {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var roleRaw: String
        /// Salted SHA-256 of the parent's PIN (see `PIN`). Nil for children.
        var pinSalt: Data?
        var pinHash: Data?
        /// Wrong PIN guesses since the last correct one, and the lockout
        /// they triggered (see `PIN.lockout(afterFailures:)`).
        var failedPINAttempts: Int = 0
        var pinLockedUntil: Date?
        /// Set when a parent archives a kid: hidden from "Who's playing?" but
        /// all their data is kept and they can be restored.
        var archivedAt: Date?
        var createdAt: Date

        init(name: String, emoji: String, role: Role, createdAt: Date = .now) {
            self.id = UUID()
            self.name = name
            self.emoji = emoji
            self.roleRaw = role.rawValue
            self.createdAt = createdAt
        }

        var role: Role {
            Role(rawValue: roleRaw) ?? .child
        }

        var isParent: Bool { role == .parent }
        var isArchived: Bool { archivedAt != nil }
    }
}

extension Profile {
    /// Avatar choices offered when creating a profile.
    static let emojiChoices = ["🦊", "🐼", "🦁", "🐸", "🐙", "🦄", "🐢", "🐧", "🦖", "🐬", "🦉", "🐝"]
}

enum Profiles {
    /// A profile name as typed, trimmed; nil when nothing is left.
    static func cleanName(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Adds a grown-up with their own PIN (requirements §2: any parent can
    /// add another; all are equal). Returns nil if the name is empty, the
    /// PIN isn't 4 digits, or it didn't save.
    @MainActor
    static func addParent(name: String, emoji: String, pin: String, in context: ModelContext) -> Profile? {
        guard let name = cleanName(name), PIN.isValid(pin) else { return nil }
        let parent = Profile(name: name, emoji: emoji, role: .parent)
        PIN.set(pin, on: parent)
        context.insert(parent)
        return context.saveOrRollback("add parent") ? parent : nil
    }

    /// The grown-ups, oldest first, with `me` first of all.
    static func grownUps(_ profiles: [Profile], me: Profile) -> [Profile] {
        let parents = profiles.filter { $0.isParent && !$0.isArchived }.sorted { $0.createdAt < $1.createdAt }
        return parents.filter { $0.id == me.id } + parents.filter { $0.id != me.id }
    }

    /// Deletes a kid and everything recorded about them, all or nothing: if
    /// anything fails, nothing is deleted. Returns whether it worked.
    @MainActor
    @discardableResult
    static func deleteForever(_ kid: Profile, in context: ModelContext) -> Bool {
        let kidID = kid.id
        do {
            try context.delete(model: Visit.self, where: #Predicate { $0.childID == kidID })
            try context.delete(model: Session.self, where: #Predicate { $0.profileID == kidID })
            try context.delete(model: QuizAnswer.self, where: #Predicate { $0.profileID == kidID })
            try context.delete(model: QuizAttempt.self, where: #Predicate { $0.profileID == kidID })
            try context.delete(model: FlagDrawing.self, where: #Predicate { $0.profileID == kidID })
            try context.delete(model: Redemption.self, where: #Predicate { $0.profileID == kidID })
            context.delete(kid)
            try context.save()
            // If they were the one who tried today's quiz, the queue
            // mustn't move on tomorrow because of them.
            QuizQueue.recountKidAttempts(in: context)
            return true
        } catch {
            dataLog.error("Delete kid failed: \(error, privacy: .public)")
            context.rollback()
            return false
        }
    }
}
