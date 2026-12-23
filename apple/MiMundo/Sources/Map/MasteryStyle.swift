import MiMundoCore
import SwiftUI

/// How the parent stats show each mastery (requirements §5.2): a fill for
/// the map, and a badge with its own shape so nothing relies on colour
/// alone. Which mastery a place has is
/// the Rust core's (`kid_stats`).
extension Mastery {
    /// In the order the key and the list show them: what needs work first.
    static let inOrder: [Mastery] = [.needsPractice, .gettingThere, .strong, .notEnough, .notAsked]

    var symbol: String {
        switch self {
        case .strong: "checkmark.circle.fill"
        case .gettingThere: "arrow.up.right.circle.fill"
        case .needsPractice: "book.circle.fill"
        case .notEnough: "ellipsis.circle.fill"
        case .notAsked: "circle.dashed"
        }
    }

    /// The country's fill on the map, and the badge's colour in lists. A
    /// white badge stands out from each of them (3:1 or better), and the
    /// map's dark names can still be read on them.
    var fill: Color {
        switch self {
        case .strong: Color(red: 0.13, green: 0.52, blue: 0.29)
        case .gettingThere: Color(red: 0.80, green: 0.45, blue: 0.05)
        case .needsPractice: Color(red: 0.72, green: 0.23, blue: 0.38)
        case .notEnough, .notAsked: Color(red: 0.49, green: 0.53, blue: 0.59)
        }
    }
}
