import CoreData
import Foundation
import SwiftData
import os

let dataLog = Logger(subsystem: "com.danfern.mimundo", category: "data")

/// Version 1 of the on-device data model. When a model changes, add
/// `SchemaV2` (copying the models), point the typealiases at it, and add a
/// migration stage to `MiMundoMigrationPlan`, so data on the iPad survives.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Profile.self, Visit.self, Session.self]
    }
}

/// Version 2 adds the family quiz queue (`QuizSet`, `QueueRecord`). The
/// version 1 models are unchanged, so they are reused as they are and the
/// migration is lightweight (new, empty tables).
enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV1.models + [SchemaV2.QuizSet.self, SchemaV2.QueueRecord.self]
    }
}

/// Version 3 adds quiz sittings (`QuizAttempt`, `QuizAnswer`). Earlier
/// models are unchanged; the migration is lightweight.
enum SchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV2.models + [SchemaV3.QuizAttempt.self, SchemaV3.QuizAnswer.self]
    }
}

/// Version 4 adds stats fields to quiz sittings and answers (what was
/// offered and picked, when it was asked, a snapshot of the quiz) and makes
/// an answer unique per sitting, country and question. SchemaV3's quiz
/// models are frozen copies in SchemaV3Frozen.swift, and this version's
/// sitting model (used up to version 9) and answer model (up to version 7)
/// in SchemaV4Frozen.swift.
enum SchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV2.models + [SchemaV4.QuizAttempt.self, SchemaV4.QuizAnswer.self]
    }
}

/// Version 8 records on each flag answer whether the tracing outline and the
/// colour hint were shown, for the parent stats (§5.2). Both new fields are
/// optional (older answers didn't record them), so version 7 stores open
/// with a lightweight migration.
enum SchemaV8: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV2.models + [SchemaV4.QuizAttempt.self, SchemaV8.QuizAnswer.self, SchemaV6.FlagDrawing.self,
                           SchemaV7.Reward.self, SchemaV7.Redemption.self]
    }
}

/// Version 9 adds the language question to quizzes (a switch, off for
/// saved quizzes, and its points). Both have defaults, so version 8 stores
/// open with a lightweight migration. The quiz model as versions 2 to 8
/// shipped it is frozen in SchemaV2Frozen.swift.
enum SchemaV9: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(9, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV1.models + [SchemaV9.QuizSet.self, SchemaV2.QueueRecord.self, SchemaV4.QuizAttempt.self,
                           SchemaV8.QuizAnswer.self, SchemaV6.FlagDrawing.self, SchemaV7.Reward.self,
                           SchemaV7.Redemption.self]
    }
}

/// Version 10 records what a sitting asks, for "Try the missed ones", and
/// the flag help shown in it, so stopping the quiz doesn't forget either.
/// The new fields are lists that start empty (the whole quiz, no help), so
/// version 9 stores open with a lightweight migration.
enum SchemaV10: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(10, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV1.models + [SchemaV9.QuizSet.self, SchemaV2.QueueRecord.self, SchemaV10.QuizAttempt.self,
                           SchemaV8.QuizAnswer.self, SchemaV6.FlagDrawing.self, SchemaV7.Reward.self,
                           SchemaV7.Redemption.self]
    }
}

/// Version 11 adds "play it once" to quizzes, for practice suggestions (a
/// switch, off for saved quizzes, so they keep coming round). It has a
/// default, so version 10 stores open with a lightweight migration. The quiz
/// model as versions 9 and 10 shipped it is frozen in SchemaV9Frozen.swift.
enum SchemaV11: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(11, 0, 0) }
    static var models: [any PersistentModel.Type] {
        SchemaV1.models + [SchemaV11.QuizSet.self, SchemaV2.QueueRecord.self, SchemaV10.QuizAttempt.self,
                           SchemaV8.QuizAnswer.self, SchemaV6.FlagDrawing.self, SchemaV7.Reward.self,
                           SchemaV7.Redemption.self]
    }
}

/// The version this build reads and writes.
typealias CurrentSchema = SchemaV11

typealias Profile = SchemaV1.Profile
typealias Visit = SchemaV1.Visit
typealias Session = SchemaV1.Session
typealias QuizSet = SchemaV11.QuizSet
typealias QueueRecord = SchemaV2.QueueRecord
typealias QuizAttempt = SchemaV10.QuizAttempt
typealias QuizAnswer = SchemaV8.QuizAnswer
typealias FlagDrawing = SchemaV6.FlagDrawing
typealias Reward = SchemaV7.Reward
typealias Redemption = SchemaV7.Redemption

enum MiMundoMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self, SchemaV5.self, SchemaV6.self,
                                                       SchemaV7.self, SchemaV8.self, SchemaV9.self, SchemaV10.self, SchemaV11.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
         .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
         .custom(fromVersion: SchemaV3.self, toVersion: SchemaV4.self,
                 willMigrate: dropDuplicateV3Answers, didMigrate: nil),
         .lightweight(fromVersion: SchemaV4.self, toVersion: SchemaV5.self),
         .lightweight(fromVersion: SchemaV5.self, toVersion: SchemaV6.self),
         .lightweight(fromVersion: SchemaV6.self, toVersion: SchemaV7.self),
         .lightweight(fromVersion: SchemaV7.self, toVersion: SchemaV8.self),
         .lightweight(fromVersion: SchemaV8.self, toVersion: SchemaV9.self),
         .lightweight(fromVersion: SchemaV9.self, toVersion: SchemaV10.self),
         .lightweight(fromVersion: SchemaV10.self, toVersion: SchemaV11.self)]
    }
}

/// Version 3 had no uniqueness rule on answers; version 4 makes an answer
/// unique per sitting, country and question, and a store holding two answers
/// to the same question can't migrate (constraint violation): the family's
/// data would be moved aside. So before migrating, keep the earliest answer
/// to each question and drop the later ones (a later one could only have
/// replaced the first, which is what the app now refuses to do too).
private func dropDuplicateV3Answers(_ context: ModelContext) throws {
    // Earliest first; the id breaks a tie, so which one is kept never
    // depends on fetch order.
    let answers = try context.fetch(FetchDescriptor<SchemaV3.QuizAnswer>())
        .sorted { ($0.answeredAt, $0.id.uuidString) < ($1.answeredAt, $1.id.uuidString) }
    var seen = Set<String>()
    for answer in answers {
        let key = "\(answer.attemptID)|\(answer.countryID)|\(answer.kindRaw)"
        if !seen.insert(key).inserted { context.delete(answer) }
    }
    try context.save()
}

enum Persistence {
    /// Set when the store couldn't be opened and was moved aside.
    static let movedAsideKey = "storeMovedAsideAt"

    /// True when the saved data was written by a NEWER version of the app
    /// (an older build installed over it): the data is left as it is, the
    /// app runs on an empty in-memory store, and RootView asks for the newer
    /// version instead of letting anyone set up over it.
    @MainActor static private(set) var savedDataIsNewer = false

    /// What's on disk, judged before anything is moved.
    enum StoreCheck: Equatable {
        /// No store yet, or one this build's migration plan knows.
        case usable
        /// A real store, but from a schema version this build doesn't know:
        /// written by a newer app.
        case newerVersion
        /// Not a readable store at all.
        case unreadable
    }

    static func check(storeAt url: URL) -> StoreCheck {
        guard FileManager.default.fileExists(atPath: url.path) else { return .usable }
        guard let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType, at: url) else { return .unreadable }
        for version in MiMundoMigrationPlan.schemas {
            if let model = NSManagedObjectModel.makeManagedObjectModel(for: version.models),
               model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) {
                return .usable
            }
        }
        return .newerVersion
    }

    /// Opens the on-device store. If it can't be opened (e.g. a test build
    /// from before the versioned schema), the old files are moved aside —
    /// not deleted — and a fresh store is created, so the app still launches.
    /// `url` and `defaults` are for tests (a store somewhere else, and a
    /// scratch `UserDefaults` for the moved-aside flag).
    @MainActor
    static func makeContainer(at url: URL? = nil, defaults: UserDefaults = .standard) -> ModelContainer {
        #if DEBUG
        if url == nil, let container = UITestLaunch.makeContainer() { return container } // UI tests: in-memory store
        #endif
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration = url.map { ModelConfiguration(schema: schema, url: $0) } ?? ModelConfiguration(schema: schema)
        do {
            return try open(schema, configuration)
        } catch {
            // Data from a newer app is never moved aside: an older build
            // (e.g. a test build of an earlier PR) must not make the family
            // look wiped. Leave it and ask for the newer app.
            if check(storeAt: configuration.url) == .newerVersion {
                dataLog.error("Saved data is from a newer app version; leaving it untouched: \(error, privacy: .public)")
                savedDataIsNewer = true
                return inMemory(schema)
            }
            dataLog.error("Couldn't open data store, moving it aside: \(error, privacy: .public)")
            guard moveStoreAside(at: configuration.url) else {
                // Couldn't move it, so reopening would fail the same way:
                // run without saving rather than crash at every launch.
                return inMemory(schema)
            }
            // Tell a parent (parent home shows it) rather than silently
            // starting over: the old files are kept next to the new store.
            defaults.set(Date.now, forKey: Persistence.movedAsideKey)
            do {
                return try open(schema, configuration)
            } catch {
                dataLog.fault("Couldn't create a fresh data store: \(error, privacy: .public)")
                return inMemory(schema)
            }
        }
    }

    private static func inMemory(_ schema: Schema) -> ModelContainer {
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        } catch {
            fatalError("Couldn't create even an in-memory data store: \(error)")
        }
    }

    /// Internal (not private) so tests can open a store at any URL.
    static func open(_ schema: Schema, _ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: schema,
            migrationPlan: MiMundoMigrationPlan.self,
            configurations: configuration
        )
    }

    /// Moves the store's files aside (never deletes them). Returns false if
    /// the main file couldn't be moved.
    @discardableResult
    static func moveStoreAside(at url: URL) -> Bool {
        // A time stamp to read, plus a few random letters so two moves in the
        // same second can't collide.
        let stamp = "\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(6))"
        let fileManager = FileManager.default
        var movedMain = true
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(fileURLWithPath: url.path + suffix)
            guard fileManager.fileExists(atPath: file.path) else { continue }
            let aside = URL(fileURLWithPath: url.path + ".unreadable-\(stamp)" + suffix)
            do {
                try fileManager.moveItem(at: file, to: aside)
            } catch {
                dataLog.error("Couldn't move \(file.lastPathComponent, privacy: .public) aside: \(error, privacy: .public)")
                if suffix.isEmpty { movedMain = false }
            }
        }
        return movedMain
    }
}

extension ModelContext {
    /// Saves; on failure rolls back the pending changes and logs, so one bad
    /// change can't make every later autosave fail. Returns whether it saved.
    @discardableResult
    func saveOrRollback(_ action: String) -> Bool {
        do {
            try save()
            return true
        } catch {
            dataLog.error("Save failed (\(action, privacy: .public)): \(error, privacy: .public)")
            rollback()
            return false
        }
    }
}
