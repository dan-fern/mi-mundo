import SwiftUI
import XCTest
@testable import MiMundo

/// The camera's rules are the Rust core's (`map::camera`). These check the
/// app's transforms agree with them: what's drawn, what's tapped and where a
/// pinch keeps the map under the fingers.
@MainActor
final class MapLayoutTests: XCTestCase {
    private var layout: MapLayout!
    private var camera: MapCamera!

    override func setUp() async throws {
        let atlas = try await TestSupport.atlas()
        layout = MapLayout(atlas: atlas, size: CGSize(width: 1000, height: 700), insets: MapInsets(top: 80))
        camera = layout.clamped(MapCamera(center: CGPoint(x: atlas.bounds.midX, y: atlas.bounds.midY), zoom: 4))
    }

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 0.01, message, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 0.01, message, line: line)
    }

    func testTheCameraCentreIsTheMiddleOfTheAreaBelowTheTopBar() {
        assertEqual(camera.center.applying(layout.mapToScreen(camera)), CGPoint(x: 500, y: 80 + 620 / 2))
    }

    /// The drawing transform uses the core's scale, and north stays up
    /// (larger map y is lower on screen, larger x further right).
    func testTheTransformUsesTheCoresScaleTheRightWayRound() {
        let toScreen = layout.mapToScreen(camera)
        XCTAssertEqual(toScreen.a, layout.pointsPerUnit(camera), accuracy: 1e-9)
        XCTAssertEqual(toScreen.d, toScreen.a, accuracy: 1e-9, "same scale both ways")
        XCTAssertEqual(toScreen.b, 0)
        XCTAssertEqual(toScreen.c, 0)
        let here = camera.center.applying(toScreen)
        let east = CGPoint(x: camera.center.x + 1, y: camera.center.y).applying(toScreen)
        let below = CGPoint(x: camera.center.x, y: camera.center.y + 1).applying(toScreen)
        XCTAssertEqual(east.x - here.x, layout.pointsPerUnit(camera), accuracy: 0.01)
        XCTAssertEqual(below.y - here.y, layout.pointsPerUnit(camera), accuracy: 0.01)
    }

    func testTappingWhereAPointIsDrawnFindsThatPoint() {
        let point = CGPoint(x: camera.center.x + 3, y: camera.center.y - 2)
        let screen = point.applying(layout.mapToScreen(camera))
        assertEqual(layout.mapPoint(at: screen, camera: camera), point)
    }

    func testZoomingAndPanningKeepTheMapUnderTheFingers() {
        let anchor = CGPoint(x: 620, y: 300)
        let under = layout.mapPoint(at: anchor, camera: camera)
        let zoomed = layout.zoomed(camera, by: 1.5, around: anchor)
        XCTAssertGreaterThan(zoomed.zoom, camera.zoom)
        assertEqual(under.applying(layout.mapToScreen(zoomed)), anchor, "zoom")
        let panned = layout.panned(zoomed, by: CGSize(width: 25, height: -15))
        assertEqual(under.applying(layout.mapToScreen(panned)), CGPoint(x: anchor.x + 25, y: anchor.y - 15), "pan")
    }

    func testFittingARectShowsItInsideTheVisibleArea() {
        let b = layout.atlas.bounds
        let rect = CGRect(x: b.minX + b.width * 0.4, y: b.minY + b.height * 0.4, width: b.width * 0.1, height: b.height * 0.1)
        let fitted = layout.camera(fitting: rect)
        let shown = rect.applying(layout.mapToScreen(fitted))
        XCTAssertTrue(CGRect(x: 0, y: 80, width: 1000, height: 620).contains(shown), "\(shown)")
    }

    /// With the real world's shape, on an iPad mini: portrait starts with the
    /// world filling the height below the top bar; landscape with all of it.
    func testHomeFillsAPortraitIPadAndShowsTheWholeWorldInLandscape() {
        let atlas = layout.atlas
        let portrait = MapLayout(atlas: atlas, size: CGSize(width: 744, height: 1133), insets: MapInsets(top: 90))
        let home = portrait.home()
        XCTAssertGreaterThan(home.zoom, 2, "a portrait band would be about a third of the height")
        let shown = atlas.bounds.applying(portrait.mapToScreen(home))
        XCTAssertEqual(shown.minY, 90, accuracy: 0.5)
        XCTAssertEqual(shown.maxY, 1133, accuracy: 0.5)
        XCTAssertEqual(portrait.clamped(home), home)

        let landscape = MapLayout(atlas: atlas, size: CGSize(width: 1133, height: 744), insets: MapInsets(top: 90))
        XCTAssertEqual(landscape.home().zoom, 1)
    }
}
