import Foundation
import MiMundoCore
import XCTest
@testable import MiMundo

/// Which bundled flags the Rust core's thin-stripe grading rule
/// (`flag_stripe_changes`, see `core/src/freehand.rs`) switches on for.
/// The rule is for flags of six or more stripes running one way. A flag
/// with rays, waves, a detailed emblem or stars that happened to count as
/// striped would make a kid's sensible drawing fail, so the list is written
/// down on purpose: a new flag, or a change to the rule that adds or drops
/// one, fails here.
@MainActor
final class FlagStripeTests: XCTestCase {
    /// Flag codes (the asset name without "flag-"): Greece, Liberia,
    /// Malaysia, Uganda, Uruguay, the US and Zimbabwe. Measured on the 48×36
    /// grid; flags with a Union Jack, a cross, rays or an emblem change
    /// colour both ways about equally and are not on the list.
    static let stripeFlags: Set<String> = ["gr", "lr", "my", "ug", "us", "uy", "zw"]

    private func flagCodes() throws -> [String] {
        let assets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Flags.xcassets")
        let names = try FileManager.default.contentsOfDirectory(atPath: assets.path)
        return names.compactMap { name -> String? in
            guard name.hasPrefix("flag-"), name.hasSuffix(".imageset") else { return nil }
            return String(name.dropFirst("flag-".count).dropLast(".imageset".count))
        }.sorted()
    }

    func testTheStripeRuleSwitchesOnForTheWrittenDownFlagsOnly() throws {
        let codes = try flagCodes()
        XCTAssertGreaterThan(codes.count, 150, "the bundled flags were found")
        var needs: [String: UInt32] = [:]
        var report: [String] = []
        for code in codes {
            let c = Self.changes(code)
            if c.drawingNeeds > 0 { needs[code] = c.drawingNeeds }
            if max(c.downColumns, c.alongRows) >= 4 { report.append("\(code)=\(c.downColumns)/\(c.alongRows)") }
        }
        XCTAssertEqual(Set(needs.keys), Self.stripeFlags,
                       "flags with 4+ changes, down/along: \(report.joined(separator: " "))")
    }

    private static func changes(_ code: String) -> StripeChanges {
        let reference = FlagGrid.reference(asset: "flag-\(code)")
        let outline = FlagGrid.outline(FlagOutlines.spec(code: code))
        return flagStripeChanges(flag: code, reference: Data(reference),
                                 mainColours: FlagGrid.mainColours(asset: "flag-\(code)"), outline: Data(outline),
                                 width: UInt32(FlagGrid.width), height: UInt32(FlagGrid.height))
    }

    /// A kid's sensible drawing of the US and Malaysia, from the real
    /// classified flags: the canton as it is, the rest as 5 or 6 clear
    /// stripes. It passes; plain halves with the canton don't.
    func testAKidsFiveOrSixStripesPassForTheRealUSAndMalaysia() throws {
        let palette = flagPalette()
        let red = UInt8(try XCTUnwrap(palette.firstIndex(of: "red")))
        let white = UInt8(try XCTUnwrap(palette.firstIndex(of: "white")))
        let (w, h) = (FlagGrid.width, FlagGrid.height)
        // (flag, canton width and height as shares of the flag)
        let flags: [(String, Double, Double)] = [("us", 0.4, 7.0 / 13.0), ("my", 0.5, 8.0 / 14.0)]
        for (code, cantonW, cantonH) in flags {
            let reference = FlagGrid.reference(asset: "flag-\(code)")
            func drawing(stripes: Int) -> [UInt8] {
                (0..<w * h).map { i in
                    let (x, y) = (i % w, i / w)
                    if Double(x) < cantonW * Double(w), Double(y) < cantonH * Double(h) { return reference[i] }
                    return (y * stripes / h) % 2 == 0 ? red : white
                }
            }
            func grade(_ drawing: [UInt8]) -> FreehandGrade {
                gradeFreehand(flag: code, reference: Data(reference),
                              mainColours: FlagGrid.mainColours(asset: "flag-\(code)"),
                              drawing: Data(drawing), outline: Data(),
                              width: UInt32(w), height: UInt32(h))
            }
            for stripes in [5, 6] {
                let g = grade(drawing(stripes: stripes))
                XCTAssertTrue(g.correct, "\(code) with \(stripes) stripes: \(g.scorePercent)%, missing \(g.missingColours)")
            }
            let halves = grade(drawing(stripes: 2))
            XCTAssertFalse(halves.correct, "\(code) as two halves: \(halves.scorePercent)%")
        }
    }
}
