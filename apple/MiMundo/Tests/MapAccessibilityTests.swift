import MiMundoCore
import SwiftUI
import XCTest
@testable import MiMundo

/// What VoiceOver gets from the map: which countries are listed (the Rust
/// core's `listed_countries` decides), and what each is called.
@MainActor
final class MapAccessibilityTests: XCTestCase {
    private var atlas: Atlas!
    private var layout: MapLayout!
    private let size = CGSize(width: 1000, height: 700)

    override func setUp() async throws {
        atlas = try await TestSupport.atlas()
        layout = MapLayout(atlas: atlas, size: size, insets: MapInsets(top: 80))
    }

    private func country(_ name: String) throws -> AtlasCountry {
        try XCTUnwrap(atlas.countries.first { $0.name == name }, name)
    }

    /// Looking at one country, close enough for its neighbours to be big.
    private func camera(on name: String) throws -> MapCamera {
        layout.camera(fitting: try country(name).mainBounds)
    }

    private func inside(_ frame: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let area = CGRect(x: 0, y: 80, width: size.width, height: size.height - 80)
        XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(frame), "\(frame)", file: file, line: line)
    }

    func testExploringListsNamedCountriesWithFramesInsideTheView() throws {
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: MapAccessibilityRules())
        XCTAssertTrue(elements.contains { $0.label == "France" })
        XCTAssertTrue(elements.contains { $0.label == "Germany" })
        XCTAssertFalse(elements.contains { $0.label == "Japan" }, "off screen")
        XCTAssertEqual(Set(elements.map(\.id)).count, elements.count, "each country once")
        for e in elements {
            inside(e.frame)
            XCTAssertGreaterThanOrEqual(e.frame.width, 43.99)
            XCTAssertGreaterThanOrEqual(e.frame.height, 43.99)
            XCTAssertEqual(e.value, "")
        }
    }

    func testTheFrameIsWhereTheCountryIsDrawn() throws {
        let camera = try camera(on: "France")
        let france = try country("France")
        let element = try XCTUnwrap(MapAccessibility.elements(atlas: atlas, layout: layout, camera: camera,
                                                              rules: MapAccessibilityRules())
            .first { $0.id == france.id })
        let drawn = france.mainBounds.applying(layout.mapToScreen(camera))
        XCTAssertTrue(element.frame.insetBy(dx: -0.01, dy: -0.01).contains(drawn.intersection(
            CGRect(x: 0, y: 80, width: size.width, height: size.height - 80))))
    }

    func testZoomedOutOnlyCountriesBigEnoughToSeeAreListed() {
        let whole = MapAccessibility.elements(atlas: atlas, layout: layout, camera: MapCamera(),
                                              rules: MapAccessibilityRules())
        XCTAssertFalse(whole.isEmpty)
        XCTAssertLessThan(whole.count, atlas.countries.count, "specks are left out")
        XCTAssertTrue(whole.contains { $0.label == "Brazil" })
        for e in whole { inside(e.frame) }
    }

    func testZoomingInListsFewerCountriesAndTheOnesLeftAreHere() throws {
        let near = try camera(on: "Luxembourg")
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: near,
                                                 rules: MapAccessibilityRules())
        XCTAssertTrue(elements.contains { $0.label == "Luxembourg" })
        XCTAssertFalse(elements.contains { $0.label == "Brazil" })
        XCTAssertLessThan(elements.count, 25)
    }

    func testTheSelectedCountryIsSelected() throws {
        let france = try country("France")
        var rules = MapAccessibilityRules()
        rules.selected = france.id
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: rules)
        XCTAssertEqual(elements.filter(\.isSelected).map(\.label), ["France"])
    }

    func testQuizOffersOnlyItsCountriesAndNeverReadsOutOnesStillToFind() throws {
        let france = try country("France"), spain = try country("Spain"), germany = try country("Germany")
        let rules = MapAccessibilityRules(
            mode: .quiz,
            marks: [france.id: .todo, spain.id: .done(.allRight), germany.id: .done(.someRight)],
            quizTargets: [france.id], quizOrder: [france.id, spain.id, germany.id],
            namedCountries: [spain.id, germany.id])
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: rules)
        XCTAssertEqual(Set(elements.map(\.id)), [france.id, spain.id, germany.id], "no other country")
        let todo = try XCTUnwrap(elements.first { $0.id == france.id })
        XCTAssertEqual(todo.label, "Country 1 of 3", "the answer stays hidden; numbered among all the quiz's")
        XCTAssertEqual(todo.value, "To do")
        XCTAssertFalse(elements.map(\.label).contains("France"))
        XCTAssertEqual(elements.first { $0.id == spain.id }?.label, "Spain")
        XCTAssertEqual(elements.first { $0.id == spain.id }?.value, "Answered: all right")
        XCTAssertEqual(elements.first { $0.id == germany.id }?.value, "Answered: some right")
    }

    /// However small it is after the map has zoomed out, and whether or not
    /// it's in the quiz too.
    func testAWrongPickIsAlwaysListedAsYourAnswer() throws {
        let france = try country("France"), monaco = try country("Monaco")
        for marks in [[france.id: QuizMark.todo], [france.id: .todo, monaco.id: .todo]] {
            var rules = MapAccessibilityRules(mode: .quiz, marks: marks, quizTargets: Set(marks.keys),
                                              namedCountries: [monaco.id], selected: france.id)
            let world = layout.clamped(MapCamera(center: CGPoint(x: france.mainBounds.midX, y: france.mainBounds.midY), zoom: 2))
            func element() -> MapElement? {
                MapAccessibility.elements(atlas: atlas, layout: layout, camera: world, rules: rules)
                    .first { $0.id == monaco.id }
            }
            XCTAssertNotEqual(element()?.value, "Your answer")
            rules.picked = monaco.id
            XCTAssertEqual(element()?.label, "Monaco")
            XCTAssertEqual(element()?.value, "Your answer")
        }
    }

    func testSecretCountriesAreNumberedSoTheyCanBeToldApart() throws {
        let ids = ["France", "Spain", "Germany"].map { try! country($0).id }
        let rules = MapAccessibilityRules(mode: .quiz, marks: Dictionary(uniqueKeysWithValues: ids.map { ($0, .todo) }),
                                          quizTargets: Set(ids), quizOrder: ids, namedCountries: [])
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: rules)
        XCTAssertEqual(elements.map(\.label).sorted(), ["Country 1 of 3", "Country 2 of 3", "Country 3 of 3"])
    }

    /// "Country 2 of 3" means the same country wherever the camera is, even
    /// when only some of the quiz's countries are on screen.
    func testNumbersStayPutWhenTheCameraMoves() throws {
        let ids = ["France", "Spain", "Germany"].map { try! country($0).id }
        let rules = MapAccessibilityRules(mode: .quiz, marks: Dictionary(uniqueKeysWithValues: ids.map { ($0, .todo) }),
                                          quizTargets: Set(ids), quizOrder: ids, namedCountries: [])
        func labels(_ camera: MapCamera) -> [UInt32: String] {
            Dictionary(uniqueKeysWithValues: MapAccessibility.elements(
                atlas: atlas, layout: layout, camera: camera, rules: rules).map { ($0.id, $0.label) })
        }
        let before = labels(try camera(on: "France"))
        XCTAssertEqual(before.count, 3)
        let panned = labels(layout.panned(try camera(on: "Spain"), by: CGSize(width: 400, height: 0)))
        let zoomedIn = labels(try camera(on: "Germany"))
        for (id, label) in panned.merging(zoomedIn, uniquingKeysWith: { a, _ in a }) {
            XCTAssertEqual(before[id], label, "country \(id) was renumbered")
        }
        XCTAssertEqual(before[ids[1]], "Country 2 of 3")
    }

    /// A quiz that doesn't say which names are drawn (nil) draws none, so
    /// reads none: it must never fail open.
    func testAQuizWithNoNamedSetNeverReadsAnAnswer() throws {
        let france = try country("France"), spain = try country("Spain")
        let rules = MapAccessibilityRules(mode: .quiz, marks: [france.id: .todo, spain.id: .done(.allRight)],
                                          quizTargets: [france.id], namedCountries: nil)
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: rules)
        XCTAssertFalse(elements.isEmpty)
        for e in elements {
            XCTAssertTrue(e.label.hasPrefix("Country "), e.label)
            XCTAssertFalse(e.label.contains("France") || e.label.contains("Spain"))
        }
        // The drawing and the reading share one rule.
        XCTAssertFalse(countryNameShown(france.id, showsAll: false, named: nil))
        XCTAssertTrue(countryNameShown(france.id, showsAll: true, named: nil))
        XCTAssertFalse(countryNameShown(france.id, showsAll: true, named: [spain.id]))
    }

    func testEveryCountryIsAtItsOwnIndex() {
        for (i, c) in atlas.countries.enumerated() { XCTAssertEqual(Int(c.id), i) }
    }

    /// Building the list at world zoom (all ~200 countries) is cheap.
    func testBuildingTheListAtWorldZoomIsCheap() {
        let start = ContinuousClock.now
        for _ in 0..<20 {
            _ = MapAccessibility.elements(atlas: atlas, layout: layout, camera: MapCamera(),
                                          rules: MapAccessibilityRules())
        }
        let each = (ContinuousClock.now - start) / 20
        print("MapAccessibility.elements at world zoom: \(each)")
        XCTAssertLessThan(each, .milliseconds(30))
    }

    func testAQuizTargetTooSmallToSeeIsStillListed() throws {
        let monaco = try country("Monaco")
        let rules = MapAccessibilityRules(mode: .quiz, marks: [monaco.id: .todo], quizTargets: [monaco.id],
                                          namedCountries: [])
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: layout.clamped(MapCamera(
            center: CGPoint(x: monaco.mainBounds.midX, y: monaco.mainBounds.midY), zoom: 1.2)), rules: rules)
        XCTAssertEqual(elements.map(\.id), [monaco.id])
        inside(elements[0].frame)
    }

    func testPickingSaysWhichAreChosen() throws {
        let france = try country("France")
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: MapAccessibilityRules(mode: .picking, chosen: [france.id]))
        XCTAssertEqual(elements.first { $0.id == france.id }?.value, "Chosen")
        XCTAssertEqual(elements.first { $0.label == "Germany" }?.value, "Not chosen")
    }

    func testStatsNamesCountriesAndSaysHowWellTheyAreKnown() throws {
        let france = try country("France")
        let rules = MapAccessibilityRules(mode: .stats, states: [france.id: "Strong"])
        let elements = MapAccessibility.elements(atlas: atlas, layout: layout, camera: try camera(on: "France"),
                                                 rules: rules)
        XCTAssertEqual(elements.first { $0.label == "France" }?.value, "Strong")
        XCTAssertEqual(elements.map(\.label), ["France"], "a neighbour outside the place does nothing when tapped")
        XCTAssertEqual(MapAccessibility.label(rules: rules), "World map")
    }

    func testTheMapSaysWhatItIsAndHowMuchIsLeft() {
        XCTAssertEqual(MapAccessibility.label(rules: MapAccessibilityRules()), "World map")
        let quiz = MapAccessibilityRules(mode: .quiz, quizTargets: [1, 2, 3])
        XCTAssertEqual(MapAccessibility.label(rules: quiz), "World map, 3 countries to find")
        XCTAssertEqual(MapAccessibility.label(rules: MapAccessibilityRules(mode: .quiz, quizTargets: [1])),
                       "World map, 1 country to find")
        XCTAssertEqual(MapAccessibility.value(camera: MapCamera(), listedCount: 40), "Whole world, 40 countries in view")
        XCTAssertEqual(MapAccessibility.value(camera: MapCamera(center: .zero, zoom: 4.2), listedCount: 1),
                       "Zoomed in 4.2 times, 1 country in view")
        XCTAssertEqual(MapAccessibility.value(camera: MapCamera(), listedCount: nil), "Whole world")
        var turned = MapCamera()
        turned.meridian = meridianOfSide(side: .asia)
        XCTAssertEqual(MapAccessibility.value(camera: turned, listedCount: 40),
                       "Whole world, centred on Asia, 40 countries in view")
        turned.meridian = meridianOfSide(side: .pacific)
        turned.zoom = 4
        XCTAssertEqual(MapAccessibility.value(camera: turned, listedCount: nil),
                       "Zoomed in 4 times on a map centred on the Pacific")
    }

    /// Zoom actions use the same camera functions as the buttons.
    func testTheZoomActionsMoveTheCameraWithinTheCoresLimits() throws {
        var camera = layout.clamped(MapCamera())
        let center = CGPoint(x: size.width / 2, y: 80 + (size.height - 80) / 2)
        camera = layout.zoomed(camera, by: 2, around: center)
        XCTAssertEqual(camera.zoom, 2, accuracy: 1e-9)
        camera = layout.zoomed(camera, by: 0.5, around: center)
        camera = layout.zoomed(camera, by: 0.5, around: center)
        XCTAssertEqual(camera.zoom, MapCamera.minZoom, "can't zoom out past the whole world")
    }
}
