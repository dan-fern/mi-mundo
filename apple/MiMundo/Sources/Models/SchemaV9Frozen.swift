import Foundation
import SwiftData

/// The quiz model exactly as versions 9 and 10 shipped it. Frozen: never
/// change it. Changes go into the current version's model (SchemaV11,
/// Models/Quiz.swift) with a migration stage.
extension SchemaV9 {
    @Model
    final class QuizSet {
        @Attribute(.unique) var id: UUID
        var title: String
        /// Natural Earth ADM0_A3 codes (`CountryMeta.id`), e.g. "FRA".
        var countryIDs: [String]
        var asksName: Bool
        var asksCapital: Bool
        var asksLanguage: Bool = false
        var asksFlag: Bool
        /// Points for a correct first-attempt answer of each kind.
        var namePoints: Int
        var capitalPoints: Int
        var languagePoints: Int = 5
        var flagPoints: Int
        /// Order in the queue (lowest first). Gaps are fine.
        var position: Int
        var createdBy: UUID?
        var createdAt: Date
        var removedAt: Date?

        init(draft: QuizDraft, position: Int, createdBy: UUID?, createdAt: Date = .now) {
            self.id = UUID()
            self.title = draft.title
            self.countryIDs = draft.countryIDs
            self.asksName = draft.asksName
            self.asksCapital = draft.asksCapital
            self.asksLanguage = draft.asksLanguage
            self.asksFlag = draft.asksFlag
            self.namePoints = draft.namePoints
            self.capitalPoints = draft.capitalPoints
            self.languagePoints = draft.languagePoints
            self.flagPoints = draft.flagPoints
            self.position = position
            self.createdBy = createdBy
            self.createdAt = createdAt
        }
    }
}
