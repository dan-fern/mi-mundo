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
    /// Room for a name of about ten letters.
    private let nameRoom = NameSize(width: 100, height: 26)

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
                                                         from: from, name: nameRoom), what)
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
        XCTAssertNil(open.camera(showing: mistake, from: camera, name: nameRoom))
        // The same view with the card on top of Spain.
        let covered = layout(landscape, card: spain.mainBounds.applying(open.mapToScreen(camera)))
        XCTAssertNotNil(covered.camera(showing: mistake, from: camera, name: nameRoom))
    }

    func testASmallCountryOfAMistakeGetsARingAroundIt() throws {
        for side in [0.5, 17, 20, 35] {
            let box = CGRect(x: 100, y: 200, width: side, height: side / 2)
            let ring = try XCTUnwrap(MapCanvas.mistakeRing(box))
            XCTAssertTrue(ring.insetBy(dx: 4, dy: 4).contains(box), "\(side)")
            XCTAssertGreaterThanOrEqual(ring.width, 34)
        }
        XCTAssertNil(MapCanvas.mistakeRing(CGRect(x: 0, y: 0, width: 36, height: 10)))
    }

    /// Its name moves sideways, clear of the edge and the card, rather than
    /// being left out.
    func testALongNameSlidesIntoTheOpen() throws {
        let size = MapCanvas.nameRoom("São Tomé and Príncipe", typeSize: .xxxLarge)
        let room = CGSize(width: size.width, height: size.height)
        XCTAssertGreaterThan(room.width, 200)
        let screen = CGRect(x: 0, y: 104, width: 744, height: 1029)
        func spot(_ center: CGPoint, blocked: [CGRect] = []) throws -> CGRect {
            let ring = CGRect(x: center.x - 17, y: center.y - 17, width: 34, height: 34)
            let at = try XCTUnwrap(MapCanvas.mistakeNameSpot(room: room, label: center, ring: ring, screen: screen,
                                                             blocked: blocked) { nil })
            let rect = CGRect(x: at.x - room.width / 2, y: at.y - room.height / 2, width: room.width, height: room.height)
            XCTAssertTrue(screen.contains(rect), "\(rect)")
            XCTAssertFalse(blocked.contains { $0.intersects(rect) }, "\(rect)")
            XCTAssertFalse(rect.intersects(ring), "\(rect)")
            XCTAssertTrue(rect.minX <= center.x && center.x <= rect.maxX, "still over or under its ring")
            return rect
        }
        // With room, under the ring's middle; near an edge or the card, slid.
        XCTAssertEqual(try spot(CGPoint(x: 370, y: 500)).midX, 370)
        XCTAssertEqual(try spot(CGPoint(x: 60, y: 500)).minX, 0, accuracy: 0.01)
        XCTAssertEqual(try spot(CGPoint(x: 700, y: 500)).maxX, 744, accuracy: 0.01)
        let card = CGRect(x: 304, y: 400, width: 420, height: 700)
        XCTAssertEqual(try spot(CGPoint(x: 280, y: 500), blocked: [card]).maxX, 304, accuracy: 0.01)
        // No room under it: over it.
        XCTAssertLessThan(try spot(CGPoint(x: 370, y: 1100)).maxY, 1100)
    }

    /// Russia beside Estonia: the map stays still, and the name goes on the
    /// part of Russia that shows.
    func testABigNeighbourInViewIsNamedWhereItShows() throws {
        let estonia = try country("EST"), russia = try country("RUS")
        for size in [landscape, portrait] {
            for leading in [true, false] {
                let card = card(in: size, leading: leading)
                let layout = layout(size, card: card)
                let box = estonia.mainBounds
                let camera = layout.camera(fitting: box.insetBy(dx: -box.width * 0.3, dy: -box.width * 0.3))
                let mistake = MapMistake(asked: estonia.id, picked: russia.id)
                XCTAssertNil(layout.camera(showing: mistake, from: camera, name: nameRoom))
                let room = CGSize(width: nameRoom.width, height: nameRoom.height)
                let at = try XCTUnwrap(layout.nameSpot(for: russia.id, camera: camera, room: room, blocked: [card]))
                XCTAssertFalse(card.contains(at))
                let there = atlas.country(at: layout.mapPoint(at: at, camera: camera), meridian: 0, tolerance: 0)
                XCTAssertEqual(there?.id, russia.id)
            }
        }
    }

    private func picture(marks: [UInt32: QuizMark], mistake: MapMistake?) throws -> Data {
        let layout = layout(landscape)
        let france = try country("FRA")
        var canvas = MapCanvas(atlas: atlas, camera: layout.camera(fitting: france.mainBounds.insetBy(dx: -0.1, dy: -0.1)),
                               selection: france, layout: layout)
        canvas.quizHighlight = true
        canvas.namedCountries = Set([mistake?.picked].compactMap { $0 })
        canvas.marks = marks
        canvas.mistake = mistake
        let view = canvas.frame(width: landscape.width, height: landscape.height)
        return try XCTUnwrap(ImageRenderer(content: view).uiImage?.pngData())
    }

    /// A wrong pick still to do in the same quiz looks like any wrong pick,
    /// not like one more country to do.
    func testAWrongPickThatIsInTheQuizIsMarkedAsOne() throws {
        for id in ["ESP", "AND"] {
            let picked = try country(id).id
            let mistake = MapMistake(asked: try country("FRA").id, picked: picked)
            let marked = try picture(marks: [picked: .todo], mistake: mistake)
            XCTAssertEqual(marked, try picture(marks: [:], mistake: mistake), id)
            XCTAssertNotEqual(marked, try picture(marks: [picked: .todo], mistake: nil), id)
        }
    }

    func testGoingBackTurnsTheWorldTheShortWay() {
        var kids = MapCamera(center: CGPoint(x: 1, y: 0.5), zoom: 4)
        kids.meridian = 20
        var now = kids
        now.meridian = 190
        XCTAssertEqual(kids.turnedShortWay(from: now), kids, "already the short way: exactly the same")
        now.meridian = 340
        XCTAssertEqual(kids.turnedShortWay(from: now).meridian, 380, accuracy: 1e-9)
        now.meridian = -700
        XCTAssertEqual(kids.turnedShortWay(from: now).meridian, -700, accuracy: 1e-9)
        XCTAssertEqual(kids.turnedShortWay(from: now).center, kids.center)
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
