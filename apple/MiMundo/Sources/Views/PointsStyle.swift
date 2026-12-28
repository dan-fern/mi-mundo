import SwiftUI

/// The two kinds of points a kid sees, kept apart (UX review D2): points
/// won in a quiz, and points to spend in the shop. Each has its own icon
/// and words, and neither uses the star: stars are a quiz's rating.
enum PointsStyle {
    /// Points won in a quiz.
    static let earnedSymbol = "sparkles"
    /// Points to spend: the shop's bag.
    static let spendSymbol = "bag.fill"
    /// The star rating's symbol, which points never use.
    static let ratingSymbol = "star.fill"

    /// The quiz's top bar: what this sitting has won so far.
    /// Trying the missed ones (`tryOnly`) starts from 0 again.
    static func thisQuiz(_ points: Int, tryOnly: Bool = false) -> String {
        "+\(points) this \(tryOnly ? "try" : "quiz")"
    }
    static func thisQuizSpoken(_ points: Int, tryOnly: Bool = false) -> String {
        "\(points) points this \(tryOnly ? "try" : "quiz")"
    }

    /// The end of a sitting.
    static func earned(_ points: Int) -> String { "+\(points) points" }

    /// The kid's top bar: what's in the bag (just the number when short of room).
    static func toSpend(_ points: Int, compact: Bool) -> String {
        compact ? "\(points)" : "\(points) to spend"
    }

    static func shopSpoken(_ points: Int) -> String { "Rewards shop, \(points) points to spend" }
}
