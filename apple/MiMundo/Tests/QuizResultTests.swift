import SwiftUI
import XCTest
@testable import MiMundo

/// UX review D3: a finished country's result has its own word, badge and
/// fill, and the legend shows only what's on the map.
final class QuizResultTests: XCTestCase {
    func testCreditsGiveTheResultTheRustCoreDecides() {
        XCTAssertEqual(QuizResult(credits: [100, 100, 100]), .allRight)
        XCTAssertEqual(QuizResult(credits: [100, 100, 75]), .soClose)
        XCTAssertEqual(QuizResult(credits: [100, 0, 75]), .someRight)
        XCTAssertEqual(QuizResult(credits: [0, 0]), .toLearn)
        XCTAssertEqual(QuizResult(credits: [-5]), .toLearn)
    }

    func testEveryResultHasItsOwnWordBadgeAndFill() {
        let all = QuizResult.allCases
        XCTAssertEqual(all.map(\.word), ["All right", "So close", "Some right", "To learn"])
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count)
        XCTAssertFalse(all.contains { $0.symbol.hasPrefix("star") || $0.symbol.hasPrefix("questionmark") })
        XCTAssertEqual(Set(all.map { "\($0.fill)" }).count, all.count)
    }

    /// The fills must not be confused with the yellow of the country being
    /// asked, or with the pale land colours: each is clearly darker.
    func testFillsAreDarkerThanTheAskedYellowAndTheLand() {
        func lightness(_ color: Color) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        let askedYellow = lightness(Color(red: 1.0, green: 0.86, blue: 0.30))
        let palestLandIsBrighterThan: CGFloat = 0.8
        for result in QuizResult.allCases {
            XCTAssertLessThan(lightness(result.fill), askedYellow - 0.25, result.word)
            XCTAssertLessThan(lightness(result.fill), palestLandIsBrighterThan - 0.2, result.word)
            XCTAssertLessThan(lightness(result.badge), lightness(result.fill), result.word)
        }
    }

    func testTheLegendListsOnlyTheResultsOnTheMapInOrder() {
        let marks: [UInt32: QuizMark] = [
            1: .done(.toLearn), 2: .todo, 3: .done(.allRight), 4: .done(.allRight), 5: .picked,
        ]
        XCTAssertEqual(QuizResult.present(in: marks), [.allRight, .toLearn])
        XCTAssertEqual(QuizResult.present(in: [1: .todo, 2: .picked]), [])
    }
}
