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
        XCTAssertEqual(QuizResult(credits: [100, 0, 0]), .toLearn)
        XCTAssertEqual(QuizResult(credits: [0, 0]), .allWrong)
        XCTAssertEqual(QuizResult(credits: [-5]), .allWrong)
    }

    func testEveryResultHasItsOwnWordBadgeAndFill() {
        let all = QuizResult.allCases
        XCTAssertEqual(all.map(\.word), ["All right", "So close", "Some right", "To learn", "All wrong"])
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count)
        XCTAssertFalse(all.contains { $0.symbol.hasPrefix("star") || $0.symbol.hasPrefix("questionmark") })
        XCTAssertEqual(Set(all.map { "\($0.fill)" }).count, all.count)
    }

    /// Green to red is hard with red-green colour blindness, where hue says
    /// little: each fill is a clear step of lightness from the others.
    func testFillsStepApartInLightness() {
        let steps = QuizResult.allCases.map { lightness($0.fill) }.sorted()
        for (darker, lighter) in zip(steps, steps.dropFirst()) {
            XCTAssertGreaterThan(lighter - darker, 0.07)
        }
    }

    /// The country being asked is white, lighter than every fill, and each
    /// badge is darker than the fill it sits on.
    func testFillsAreDarkerThanTheAskedWhiteAndBadgesDarkerStill() {
        for result in QuizResult.allCases {
            XCTAssertLessThan(lightness(result.fill), 0.95, result.word)
            XCTAssertLessThan(lightness(result.badge), lightness(result.fill), result.word)
        }
    }

    /// Relative luminance's weights on the sRGB parts: enough to compare.
    private func lightness(_ color: Color) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    func testTheLegendListsOnlyTheResultsOnTheMapInOrder() {
        let marks: [UInt32: QuizMark] = [
            1: .done(.toLearn), 2: .todo, 3: .done(.allRight), 4: .done(.allRight), 5: .picked, 6: .done(.allWrong),
        ]
        XCTAssertEqual(QuizResult.present(in: marks), [.allRight, .toLearn, .allWrong])
        XCTAssertEqual(QuizResult.present(in: [1: .todo, 2: .picked]), [])
    }
}
