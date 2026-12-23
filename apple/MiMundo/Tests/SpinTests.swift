import MiMundoCore
import SwiftUI
import XCTest
@testable import MiMundo

/// Spinning the map: the rules are the core's (`map::spin`). These check the
/// app draws, taps and frames the turned map where the core says.
@MainActor
final class SpinTests: XCTestCase {
    private var atlas: Atlas!
    private var layout: MapLayout!

    override func setUp() async throws {
        atlas = try await TestSupport.atlas()
        layout = MapLayout(atlas: atlas, size: CGSize(width: 1133, height: 744), insets: MapInsets(top: 90))
    }

    private func country(_ id: String) throws -> AtlasCountry {
        try XCTUnwrap(atlas.countries.first { $0.meta.id == id })
    }

    func testTheUsualMapIsDrawnAsItIs() {
        XCTAssertTrue(atlas.spun(to: 0) === atlas)
        XCTAssertTrue(atlas.spun(to: 360, moving: true) === atlas)
    }

    func testATurnedMapIsBuiltOnceAtRest() {
        XCTAssertTrue(atlas.spun(to: 100) === atlas.spun(to: 460))
    }

    func testOutlinesLabelsAndTapsTurnTogether() throws {
        for id in ["FRA", "RUS", "AUS", "BRA"] {
            let index = Int(try country(id).id)
            for meridian in [-90.0, 20, 95, 190] {
                let turned = atlas.spun(to: meridian)
                let there = turned.countries[index]
                let label = CGPoint(x: CGFloat(there.meta.labelX), y: CGFloat(there.meta.labelY))
                XCTAssertTrue(there.fine.contains(label, eoFill: true), "\(id) at \(meridian)")
                XCTAssertTrue(there.bounds.contains(label), "\(id) at \(meridian)")
                XCTAssertEqual(atlas.country(at: label, meridian: meridian, tolerance: 0)?.meta.id, id)
            }
        }
    }

    func testCountriesCutAtTheLineAreWholeInTheMiddle() throws {
        let index = Int(try country("FJI").id)
        XCTAssertGreaterThan(atlas.countries[index].bounds.width, 4, "at both edges of the usual map")
        XCTAssertLessThan(atlas.spun(to: 180).countries[index].bounds.width, 0.2)
    }

    /// A tiny country the edge runs through still gets its ring, and a big
    /// one's halves aren't mistaken for something small.
    func testATinyCountryAtTheTurnedEdgeIsStillTiny() throws {
        let fiji = atlas.spun(to: -1.5).countries[Int(try country("FJI").id)]
        XCTAssertGreaterThan(fiji.bounds.width, 4, "the edge at 178.5° cuts it")
        XCTAssertLessThan(fiji.ringBounds.width, 0.2)
        XCTAssertTrue(fiji.bounds.contains(fiji.ringBounds))
        let whole = atlas.spun(to: 180).countries[Int(fiji.id)]
        XCTAssertEqual(whole.ringBounds, whole.bounds)
    }

    func testThePanInAPinchNeverSpins() {
        var from = layout.home()
        from.meridian = 40
        let drift = CGSize(width: -200, height: 0)
        XCTAssertEqual(layout.panned(from, by: drift, spinning: false).meridian, 40)
        XCTAssertGreaterThan(layout.panned(from, by: drift).meridian, 40)
    }

    func testCapitalsPinsAndFeaturesTurnWithTheirCountry() throws {
        let turned = atlas.spun(to: 180)
        let japan = turned.countries[Int(try country("JPN").id)]
        XCTAssertTrue(japan.bounds.insetBy(dx: -0.01, dy: -0.01).contains(try XCTUnwrap(japan.capitals.first)))
        XCTAssertTrue(japan.bounds.insetBy(dx: -0.01, dy: -0.01).contains(try XCTUnwrap(japan.landmarks.first).point))
        // Badges and names are placed from this list (parent stats too).
        XCTAssertEqual(turned.countriesByArea.map(\.id), atlas.countriesByArea.map(\.id))
        XCTAssertEqual(turned.countriesByArea.first { $0.id == japan.id }?.meta.labelX, japan.meta.labelX)
        for (before, after) in zip(atlas.features, turned.features) {
            XCTAssertEqual(before.index, after.index)
            XCTAssertEqual(before.pieces.isEmpty, after.pieces.isEmpty)
            // A river is drawn from its pieces, not its whole path.
            XCTAssertEqual(before.path.isEmpty || before.kind == .river, after.path.isEmpty)
        }
    }

    func testWhileTurningOnlyCoarseOutlinesAreDrawn() throws {
        let index = Int(try country("NOR").id)
        let moving = atlas.spun(to: 33, moving: true, zoom: 5).countries[index]
        let resting = atlas.spun(to: 33, zoom: 5).countries[index]
        XCTAssertEqual(moving.fine, moving.coarse)
        XCTAssertNotEqual(resting.fine, resting.coarse)
    }

    func testDraggingTheWholeWorldSpinsItAndHomeKeepsTheSide() {
        let dragged = layout.panned(layout.home(), by: CGSize(width: -200, height: 0))
        XCTAssertGreaterThan(dragged.meridian, 10)
        XCTAssertEqual(dragged.center, layout.home().center)
        XCTAssertEqual(layout.zoomed(dragged, by: 2, around: .zero).meridian, dragged.meridian)
        XCTAssertEqual(layout.clamped(dragged).meridian, dragged.meridian)
        XCTAssertEqual(layout.home().meridian, 0)
    }

    func testAPacificQuizIsFramedWhole() throws {
        let ids = try ["FJI", "TON", "WSM"].map { try country($0).id }
        let spin = try XCTUnwrap(atlas.world.quizSpin(countries: ids))
        let camera = layout.camera(for: MapFit(rect: CGRect(spin.rect), meridian: spin.meridian), from: MapCamera())
        let toScreen = layout.mapToScreen(camera)
        let below = CGRect(x: 0, y: 90, width: 1133, height: 654)
        for id in ids {
            let box = atlas.spun(to: camera.meridian).countries[Int(id)].mainBounds.applying(toScreen)
            XCTAssertTrue(below.contains(box), "\(id): \(box)")
        }
        XCTAssertNil(atlas.world.quizSpin(countries: [try country("FRA").id]))
    }

    /// VoiceOver's elements sit on the turned countries.
    func testVoiceOverFollowsTheSpin() throws {
        let newZealand = try country("NZL")
        let camera = layout.home(meridian: 180)
        let elements = MapAccessibility.elements(atlas: atlas.spun(to: 180), layout: layout, camera: camera,
                                                 rules: MapAccessibilityRules())
        let element = try XCTUnwrap(elements.first { $0.id == newZealand.id })
        XCTAssertEqual(element.frame.midX, 1133 / 2, accuracy: 60)
    }

    /// Not a check: prints how long a frame's work takes. Run it on an
    /// optimised build with TEST_RUNNER_SPIN_TIMING=1 (see the PR).
    func testFrameTimes() throws {
        guard ProcessInfo.processInfo.environment["SPIN_TIMING"] != nil else { throw XCTSkip("timing only") }
        func time(_ name: String, _ count: Int = 60, _ work: (Double) -> Void) {
            var times = (0..<count).map { i in
                let start = ContinuousClock.now
                work(1.5 + Double(i) * 6.1)
                let took = start.duration(to: .now).components
                return Double(took.seconds) * 1000 + Double(took.attoseconds) / 1e15
            }
            times.sort()
            print(String(format: "SPIN %@: median %.2f ms, p95 %.2f ms, max %.2f ms", name,
                         times[count / 2], times[count * 95 / 100], times[count - 1]))
        }
        func render(_ camera: MapCamera, resting: Double) {
            let canvas = MapCanvas(atlas: atlas, camera: camera, selection: nil, layout: layout,
                                   restingMeridian: resting).frame(width: 1133, height: 744)
            let renderer = ImageRenderer(content: canvas)
            renderer.scale = 2
            // Reading the pixels makes sure they were really drawn.
            XCTAssertNotNil(renderer.cgImage?.dataProvider?.data)
        }
        let coarse = atlas.world.shapes(detail: .coarse), fine = atlas.world.shapes(detail: .fine)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Features", withExtension: "bin"))
        let physical = try loadFeatures(bytes: Data(contentsOf: url))
        time("extra work when the map loads", 10) { _ in
            _ = SpinSource(coarse: coarse, fine: fine, features: physical)
        }
        time("slide coarse, zoom 1") { _ = atlas.spun(to: $0, moving: true, zoom: 1) }
        time("slide coarse, zoom 3") { _ = atlas.spun(to: $0, moving: true, zoom: 3) }
        time("slide fine and all features") { _ = atlas.spun(to: $0, zoom: 3) }
        time("whole frame, usual map, zoom 1", 30) { _ in render(MapCamera(), resting: 0) }
        time("whole frame, turning coarse, zoom 1", 30) { render(MapCamera(meridian: $0), resting: 0) }
        time("whole frame, usual map, zoom 3 fine", 30) { _ in render(MapCamera(zoom: 3), resting: 0) }
        time("whole frame, turning coarse, zoom 3", 30) { render(MapCamera(zoom: 3, meridian: $0), resting: 0) }
        time("whole frame, settling fine, zoom 3", 30) { render(MapCamera(zoom: 3, meridian: $0), resting: $0) }
        render(MapCamera(zoom: 3, meridian: 50), resting: 50)
        time("whole frame, settled fine again, zoom 3", 30) { _ in render(MapCamera(zoom: 3, meridian: 50), resting: 50) }
    }
}
