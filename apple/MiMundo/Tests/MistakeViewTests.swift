import MiMundoCore
import SwiftUI
import XCTest
@testable import MiMundo

/// Showing a wrong answer on the quiz map. The rule is the core's
/// (`map::reveal`); these check that the app hands it the right screen, and
/// that the map goes back to where the kid was.
@MainActor
final class MistakeViewTests: XCTestCase {
    private var atlas: Atlas!
    private let landscape = CGSize(width: 1133, height: 744)
    private let portrait = CGSize(width: 744, height: 1133)

    override func setUp() async throws {
        atlas = try await TestSupport.atlas()
    }

    private func country(_ id: String) throws -> AtlasCountry {
        try XCTUnwrap(atlas.countries.first { $0.meta.id == id })
    }

    /// An answered question's card, on either side.
    private func card(in size: CGSize, leading: Bool) -> CGRect {
        CGRect(x: leading ? 100 : size.width - 440, y: size.height - 560, width: 420, height: 520)
    }

    private func layout(_ size: CGSize, card: CGRect? = nil) -> MapLayout {
        MapLayout(atlas: atlas, size: size, insets: MapInsets(top: 104, avoid: card.map { [$0] } ?? []))
    }

    /// Where a country's name goes, on screen.
    private func label(_ country: AtlasCountry, _ layout: MapLayout, _ camera: MapCamera) -> CGPoint {
        let meta = atlas.spun(to: camera.meridian).countries[Int(country.id)].meta
        return CGPoint(x: CGFloat(meta.labelX), y: CGFloat(meta.labelY)).applying(layout.mapToScreen(camera))
    }

    func testBothCountriesShowBesideTheCardAndClearOfTheButtons() throws {
        for (askedID, pickedID) in [("GNB", "URY"), ("FJI", "WSM"), ("ESP", "NZL"), ("NRU", "MLT")] {
            let asked = try country(askedID), picked = try country(pickedID)
            for size in [landscape, portrait] {
                for leading in [true, false] {
                    let card = card(in: size, leading: leading)
                    let layout = layout(size, card: card)
                    let what = "\(askedID)/\(pickedID) \(size) \(leading)"
                    let box = asked.mainBounds.insetBy(dx: -0.2, dy: -0.2)
                    let from = layout.camera(fitting: box)
                    let to = try XCTUnwrap(layout.camera(showing: MapMistake(asked: asked.id, picked: picked.id),
                                                         from: from), what)
                    let covered = [card, WorldMapView.controlsRect(in: size)]
                    let open = CGRect(x: 0, y: 104, width: size.width, height: size.height - 104)
                    for country in [asked, picked] {
                        let at = label(country, layout, to)
                        XCTAssertTrue(open.contains(at), "\(what): \(country.name) at \(at)")
                        XCTAssertFalse(covered.contains { $0.contains(at) }, "\(what): \(country.name) at \(at)")
                    }
                }
            }
        }
    }

    func testTheMapStaysStillWhenThePickedCountryIsInTheOpen() throws {
        let france = try country("FRA"), spain = try country("ESP")
        let both = france.mainBounds.union(spain.mainBounds)
        let mistake = MapMistake(asked: france.id, picked: spain.id)
        let open = layout(landscape)
        let camera = open.camera(fitting: both)
        XCTAssertNil(open.camera(showing: mistake, from: camera))
        // The same view with the card on top of Spain.
        let covered = layout(landscape, card: spain.mainBounds.applying(open.mapToScreen(camera)))
        XCTAssertNotNil(covered.camera(showing: mistake, from: camera))
    }

    func testASmallPickedCountryGetsARingAroundIt() throws {
        for side in [0.5, 17, 20, 35] {
            let box = CGRect(x: 100, y: 200, width: side, height: side / 2)
            let ring = try XCTUnwrap(MapCanvas.pickedRing(box))
            XCTAssertTrue(ring.insetBy(dx: 4, dy: 4).contains(box), "\(side)")
            XCTAssertGreaterThanOrEqual(ring.width, 34)
        }
        XCTAssertNil(MapCanvas.pickedRing(CGRect(x: 0, y: 0, width: 36, height: 10)))
    }

    func testGoingBackIsExactUnlessTheIPadTurned() throws {
        let wide = layout(landscape), tall = layout(portrait)
        let france = MapFit(rect: try country("FRA").mainBounds)
        let fitted = wide.camera(for: france, from: MapCamera())
        // The card came and went, the key to the results appeared: no change.
        let later = MapLayout(atlas: atlas, size: landscape, insets: MapInsets(top: 150))
        XCTAssertEqual(later.carried(fitted, from: wide, fit: france), fitted)
        // Turned: fitted again, home again, or as near as the limits allow.
        XCTAssertEqual(tall.carried(fitted, from: wide, fit: france), tall.camera(for: france, from: fitted))
        XCTAssertEqual(tall.carried(wide.home(meridian: 95), from: wide, fit: france), tall.home(meridian: 95))
        let panned = wide.panned(fitted, by: CGSize(width: 90, height: 40))
        XCTAssertEqual(tall.carried(panned, from: wide, fit: france), tall.clamped(panned))
        XCTAssertEqual(tall.carried(panned, from: wide, fit: nil), tall.clamped(panned))
    }
}
