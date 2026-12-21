import MiMundoCore
import SwiftUI
import XCTest
@testable import MiMundo

/// The Swift region shapes and the Rust core's layout table are two lists
/// that must agree. `core/tests/fixtures/flag-layout-regions.json` is the
/// shared record: this checks it against the shapes the app draws, and the
/// Rust test `layout_region_counts_match_the_swift_shapes` checks it against
/// the core. (Future work: move the geometry into Rust so there is one list.)
@MainActor
final class FlagLayoutTests: XCTestCase {
    func testEveryLayoutsRegionCountMatchesTheFixture() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("core/tests/fixtures/flag-layout-regions.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path),
                      "Fixture not found at \(fixture.path): the tests find it relative to the source tree")
        let counts = try JSONDecoder().decode([String: Int].self, from: try Data(contentsOf: fixture))
        XCTAssertFalse(counts.isEmpty)
        let rect = CGRect(x: 0, y: 0, width: 300, height: 200)
        for (layout, expected) in counts {
            XCTAssertEqual(FlagLayoutShape.regions(layout, in: rect).count, expected, layout)
        }
    }

    /// The core draws in a box at the origin; the app moves it to the rect.
    func testRegionsAreOffsetByTheRectsOrigin() {
        let size = CGSize(width: 300, height: 200)
        for layout in ["v3", "cross", "disc"] {
            let atOrigin = FlagLayoutShape.regions(layout, in: CGRect(origin: .zero, size: size))
            let moved = FlagLayoutShape.regions(layout, in: CGRect(origin: CGPoint(x: 100, y: 50), size: size))
            XCTAssertEqual(moved.count, atOrigin.count, layout)
            for (a, b) in zip(atOrigin, moved) {
                let (ra, rb) = (a.boundingRect, b.boundingRect)
                XCTAssertEqual(rb.minX, ra.minX + 100, accuracy: 0.01, layout)
                XCTAssertEqual(rb.minY, ra.minY + 50, accuracy: 0.01, layout)
                XCTAssertEqual(rb.width, ra.width, accuracy: 0.01, layout)
                XCTAssertEqual(rb.height, ra.height, accuracy: 0.01, layout)
            }
        }
    }

    /// Painting looks up the region under a finger by the core's table; it
    /// must be the region the app drew there.
    func testTheRegionUnderAPointIsTheOneDrawnThere() {
        let size = CGSize(width: 300, height: 200)
        let paths = FlagLayoutShape.regions("v3", in: CGRect(origin: .zero, size: size))
        for (i, path) in paths.enumerated() {
            let middle = CGPoint(x: path.boundingRect.midX, y: path.boundingRect.midY)
            XCTAssertEqual(FlagOutlineCanvas.region(at: middle, layout: "v3", size: size), i)
        }
        // Later regions sit on top: the middle of a cross is its last region.
        let crossCount = FlagLayoutShape.regions("cross", in: CGRect(origin: .zero, size: size)).count
        XCTAssertEqual(FlagOutlineCanvas.region(at: CGPoint(x: 150, y: 100), layout: "cross", size: size),
                       crossCount - 1)
    }

    /// What grading compares against: the outline rasterised onto the
    /// grading grid. A canton (red box top left on blue) catches a flipped
    /// or offset rasterisation on either axis.
    func testTheOutlineIsRasterisedTheRightWayUpForGrading() throws {
        let cells = FlagGrid.outline(FlagOutlineSpec(layout: "canton", colors: ["blue", "red"], emblem: false))
        XCTAssertEqual(cells.count, FlagGrid.width * FlagGrid.height)
        let palette = flagPalette()
        let red = try XCTUnwrap(palette.firstIndex(of: "red")), blue = try XCTUnwrap(palette.firstIndex(of: "blue"))
        func cell(_ col: Int, _ row: Int) -> Int { Int(cells[row * FlagGrid.width + col]) }
        XCTAssertEqual(cell(5, 5), red, "top left is the canton")
        XCTAssertEqual(cell(FlagGrid.width - 5, 5), blue, "top right")
        XCTAssertEqual(cell(5, FlagGrid.height - 5), blue, "bottom left")
    }
}
