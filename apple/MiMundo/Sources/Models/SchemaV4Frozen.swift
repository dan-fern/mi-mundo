import Foundation
import SwiftData

/// The answer model exactly as versions 4 to 7 shipped it. Frozen: never
/// change it. Changes go into the current version's model (SchemaV8,
/// Models/QuizPlay.swift) with a migration stage.
extension SchemaV4 {
    @Model
    final class QuizAnswer {
        #Unique<QuizAnswer>([\.attemptID, \.countryID, \.kindRaw])

        @Attribute(.unique) var id: UUID
        var attemptID: UUID
        var profileID: UUID
        var countryID: String
        var kindRaw: String
        var chosen: String
        var correctAnswer: String
        var correct: Bool
        var basePoints: Int
        var attemptNumber: Int
        var usedMultipleChoice: Bool
        var pointsAwarded: Int
        var answeredAt: Date
        var chosenCountryID: String?
        var choices: [String] = []
        var askedAt: Date?

        init(id: UUID = UUID(), attemptID: UUID, profileID: UUID, countryID: String, kindRaw: String,
             chosen: String, chosenCountryID: String?, correctAnswer: String, correct: Bool,
             choices: [String], basePoints: Int, attemptNumber: Int, usedMultipleChoice: Bool,
             pointsAwarded: Int, askedAt: Date?, answeredAt: Date) {
            self.id = id
            self.attemptID = attemptID
            self.profileID = profileID
            self.countryID = countryID
            self.kindRaw = kindRaw
            self.chosen = chosen
            self.chosenCountryID = chosenCountryID
            self.correctAnswer = correctAnswer
            self.correct = correct
            self.choices = choices
            self.basePoints = basePoints
            self.attemptNumber = attemptNumber
            self.usedMultipleChoice = usedMultipleChoice
            self.pointsAwarded = pointsAwarded
            self.askedAt = askedAt
            self.answeredAt = answeredAt
        }
    }
}

/// The sitting model exactly as versions 4 to 9 shipped it. Frozen: never
/// change it. Changes go into the current version's model (SchemaV10,
/// Models/QuizPlay.swift) with a migration stage.
extension SchemaV4 {
    @Model
    final class QuizAttempt {
        @Attribute(.unique) var id: UUID
        var profileID: UUID
        var roleRaw: String
        var quizSetID: UUID
        var run: Int
        var day: Int32
        var number: Int
        var startedAt: Date
        var finishedAt: Date?
        var quizCountryIDs: [String] = []
        var questionCount: Int = 0
        var perfectPoints: Int = 0

        init(id: UUID, profileID: UUID, roleRaw: String, quizSetID: UUID, run: Int, day: Int32, number: Int,
             startedAt: Date, quizCountryIDs: [String], questionCount: Int, perfectPoints: Int) {
            self.id = id
            self.profileID = profileID
            self.roleRaw = roleRaw
            self.quizSetID = quizSetID
            self.run = run
            self.day = day
            self.number = number
            self.startedAt = startedAt
            self.quizCountryIDs = quizCountryIDs
            self.questionCount = questionCount
            self.perfectPoints = perfectPoints
        }
    }
}
