import MiMundoCore
import SwiftUI

/// Outlines or lines that can be drawn around any meridian. The Rust core
/// (`map::spin`) joins the ones cut at ±180° and says how far each slides;
/// what's left for each point is one multiplication, done here so a frame
/// never copies every outline through the core.
struct SpinShapes: Sendable {
    private struct Ring {
        let points: [CGPoint]
        /// The world's width at each point: a whole turn slides it that far.
        let widths: [CGFloat]
        /// Which country or feature it belongs to.
        let owner: Int
    }

    private let rings: [Ring]
    private let spans: [LonSpan]

    /// `shapes[i]` are the rings or lines of owner `i`.
    init(_ shapes: [[SpinRing]]) {
        var rings: [Ring] = []
        var spans: [LonSpan] = []
        for (owner, shape) in shapes.enumerated() {
            for ring in shape {
                let points = ring.widths.indices.map {
                    CGPoint(x: CGFloat(ring.points[2 * $0]), y: CGFloat(ring.points[2 * $0 + 1]))
                }
                rings.append(Ring(points: points, widths: ring.widths.map { CGFloat($0) }, owner: owner))
                spans.append(ring.span)
            }
        }
        self.rings = rings
        self.spans = spans
    }

    /// Calls `draw` with each outline slid to where it goes on the map
    /// centred on `meridian`: twice for one that crosses the map's edge, the
    /// more visible first (`spin_copies`).
    func forEach(meridian: Double, where wanted: (Int) -> Bool = { _ in true },
                 _ draw: (_ owner: Int, _ points: [CGPoint], _ box: CGRect) -> Void) {
        for copy in spinCopies(spans: spans, meridian: meridian) {
            let ring = rings[Int(copy.index)]
            guard wanted(ring.owner) else { continue }
            let turns = CGFloat(copy.turns)
            var (minX, minY) = (CGFloat.infinity, CGFloat.infinity)
            var (maxX, maxY) = (-CGFloat.infinity, -CGFloat.infinity)
            let points = [CGPoint](unsafeUninitializedCapacity: ring.points.count) { buffer, count in
                for i in ring.points.indices {
                    let y = ring.points[i].y
                    let x = ring.points[i].x + turns * ring.widths[i]
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                    buffer.initializeElement(at: i, to: CGPoint(x: x, y: y))
                }
                count = ring.points.count
            }
            draw(ring.owner, points, CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
    }
}

/// Everything `Atlas.spun` slides, prepared once when the map loads.
struct SpinSource: Sendable {
    let coarse: SpinShapes
    let fine: SpinShapes
    /// In `Atlas.features` order. Rivers are cut into short runs, as there.
    let features: SpinShapes
    /// Every 30°, including the ±180° line the usual map has at its edges.
    let meridians: SpinShapes
    let cache = SpinCache()

    init(coarse: [CountryShape], fine: [CountryShape], features: [PhysicalFeature]) {
        self.coarse = SpinShapes(coarse.map { spinRings(rings: $0.rings) })
        self.fine = SpinShapes(fine.map { spinRings(rings: $0.rings) })
        self.features = SpinShapes(features.map { feature in
            switch feature.kind {
            case .river: spinLines(lines: feature.parts.flatMap(Self.runs))
            case .peak: []
            case .lake, .desert, .range: spinRings(rings: feature.parts)
            }
        })
        let lines = stride(from: -180.0, to: 180.0, by: 30.0).map { lon in
            stride(from: 90.0, through: -90.0, by: -2.0).flatMap { lat in
                let p = project(lonDeg: lon, latDeg: lat)
                return [p.x, p.y]
            }
        }
        meridians = SpinShapes([spinLines(lines: lines)])
    }

    /// A river's line in runs of up to 32 points, sharing their end points.
    private static func runs(_ line: [Float]) -> [[Float]] {
        let count = line.count / 2
        return stride(from: 0, to: max(count - 1, 0), by: 32).map { start in
            Array(line[(2 * start)..<(2 * min(start + 33, count))])
        }
    }
}

/// The last map drawn at rest and the last one drawn while turning.
final class SpinCache: @unchecked Sendable {
    struct Key: Equatable {
        let meridian: Double
        let moving: Bool
        let fine: Bool
        /// While turning, only features this zoom shows are slid.
        let zoom: CGFloat
    }
    // Only touched on the main thread: by the map view and its Canvas.
    fileprivate var resting: (key: Key, atlas: Atlas)?
    fileprivate var turning: (key: Key, atlas: Atlas)?
}

extension Atlas {
    /// This map centred on `meridian`: the same places, slid sideways, so
    /// everything that draws or reads a map works on it unchanged. The usual
    /// map (0°) is returned as it is. While `moving`, countries have only
    /// their coarse outlines; at rest, the fine ones too if `zoom` shows them.
    func spun(to meridian: Double, moving: Bool = false, zoom: CGFloat = MapCamera.maxZoom) -> Atlas {
        assert(self.meridian == 0, "turn the usual map, not one already turned")
        let turned = meridianWrapped(meridian: meridian)
        guard turned != self.meridian else { return self }
        let key = SpinCache.Key(meridian: turned, moving: moving,
                                fine: !moving && zoom >= MapCamera.fineDetailZoom, zoom: moving ? zoom : 0)
        let cached = moving ? spin.cache.turning : spin.cache.resting
        if let cached, cached.key == key { return cached.atlas }
        let atlas = slid(key)
        if moving { spin.cache.turning = (key, atlas) } else { spin.cache.resting = (key, atlas) }
        return atlas
    }

    private func slid(_ key: SpinCache.Key) -> Atlas {
        var grid = Path()
        spin.meridians.forEach(meridian: key.meridian) { _, points, _ in grid.addLines(points) }
        for lat in stride(from: -60.0, through: 60.0, by: 30.0) {
            let east = project(lonDeg: 180, latDeg: lat)
            grid.move(to: CGPoint(x: -CGFloat(east.x), y: CGFloat(east.y)))
            grid.addLine(to: CGPoint(x: CGFloat(east.x), y: CGFloat(east.y)))
        }
        // While turning, a feature too small for this zoom isn't drawn, so
        // it's left out rather than slid.
        let shown = features.map { !key.moving || $0.minZoom <= key.zoom }
        var places = slidPlaces(key.meridian, features: shown)
        let countries = slidCountries(key, &places)
        let pins = landmarks.map { places.pin($0) }
        return Atlas(self, meridian: key.meridian, countries: countries, graticule: grid,
                     features: slidFeatures(key, shown: shown, &places), landmarks: pins)
    }

    /// Every label, capital and pin, slid in one call to the core
    /// (`spin_points`) and then handed out in the order they were put in.
    private struct Places {
        private let points: [MapPoint]
        private var next = 0

        init(_ points: [MapPoint], meridian: Double) {
            self.points = spinPoints(points: points, meridian: meridian)
        }

        mutating func take() -> CGPoint {
            defer { next += 1 }
            return CGPoint(x: CGFloat(points[next].x), y: CGFloat(points[next].y))
        }

        mutating func pin(_ pin: LandmarkPin) -> LandmarkPin {
            var pin = pin
            pin.point = take()
            return pin
        }
    }

    /// In the order `slid` takes them: each country's label, capitals and
    /// pins, then all the landmarks, then the features' labels.
    private func slidPlaces(_ meridian: Double, features shown: [Bool]) -> Places {
        func place(_ point: CGPoint) -> MapPoint { MapPoint(x: Float(point.x), y: Float(point.y)) }
        var points: [MapPoint] = []
        for country in countries {
            points.append(MapPoint(x: country.meta.labelX, y: country.meta.labelY))
            for capital in country.capitals { points.append(place(capital)) }
            for pin in country.landmarks { points.append(place(pin.point)) }
        }
        for pin in landmarks { points.append(place(pin.point)) }
        for i in features.indices where shown[i] { points.append(place(features[i].label)) }
        return Places(points, meridian: meridian)
    }

    private func slidCountries(_ key: SpinCache.Key, _ places: inout Places) -> [AtlasCountry] {
        let coarse = outlines(spin.coarse, key.meridian)
        let fine = key.fine ? outlines(spin.fine, key.meridian) : coarse
        return countries.indices.map { i in
            var country = countries[i]
            country.coarse = coarse[i].path
            country.fine = fine[i].path
            country.meta.minX = Float(fine[i].box.minX)
            country.meta.maxX = Float(fine[i].box.maxX)
            country.meta.labelX = Float(places.take().x)
            country.mainSideBounds = fine[i].mainSide(across: bounds.width)
            country.mainBounds = fine[i].main.intersection(bounds)
            country.capitals = country.capitals.map { _ in places.take() }
            country.landmarks = country.landmarks.map { places.pin($0) }
            return country
        }
    }

    private struct Outline {
        var path = Path()
        var box = CGRect.null
        /// The largest landmass, where most of it shows.
        var main = CGRect.null
        var mainArea: CGFloat = -1
        /// Around what's left and right of the middle of the map.
        var left = CGRect.null
        var right = CGRect.null

        /// The side with the main landmass, if the two sides are far apart:
        /// at opposite edges of a map this wide.
        func mainSide(across width: CGFloat) -> CGRect? {
            guard !left.isNull, !right.isNull, right.minX - left.maxX > width / 2 else { return nil }
            return main.midX < 0 ? left : right
        }

        mutating func include(_ part: CGRect) {
            box = box.union(part)
            if part.midX < 0 { left = left.union(part) } else { right = right.union(part) }
        }
    }

    private func outlines(_ shapes: SpinShapes, _ meridian: Double) -> [Outline] {
        var outlines = [Outline](repeating: Outline(), count: countries.count)
        shapes.forEach(meridian: meridian) { owner, points, box in
            outlines[owner].path.addLines(points)
            outlines[owner].path.closeSubpath()
            outlines[owner].include(box)
            let area = Self.area(points)
            // A little over: a second copy of the same ring never replaces
            // the first, more visible one through rounding.
            if area > outlines[owner].mainArea * 1.001 {
                outlines[owner].main = box
                outlines[owner].mainArea = area
            }
        }
        return outlines
    }

    private static func area(_ points: [CGPoint]) -> CGFloat {
        guard var last = points.last else { return 0 }
        var twice: CGFloat = 0
        for point in points {
            twice += last.x * point.y - point.x * last.y
            last = point
        }
        return abs(twice) / 2
    }

    private func slidFeatures(_ key: SpinCache.Key, shown: [Bool], _ places: inout Places) -> [MapFeature] {
        var slid: [MapFeature] = []
        /// Where each of `features` is in `slid`.
        var position = [Int](repeating: -1, count: features.count)
        for i in features.indices where shown[i] {
            var feature = features[i]
            feature.label = places.take()
            feature.path = Path()
            feature.pieces = []
            feature.bounds = feature.kind == .peak ? CGRect(origin: feature.label, size: .zero) : .null
            position[i] = slid.count
            slid.append(feature)
        }
        spin.features.forEach(meridian: key.meridian, where: { shown[$0] }) { owner, points, box in
            let i = position[owner]
            slid[i].bounds = slid[i].bounds.union(box)
            var path = Path()
            path.addLines(points)
            if slid[i].kind == .river {
                // Only its pieces are drawn, never the whole path.
                slid[i].pieces.append((path, box))
            } else {
                path.closeSubpath()
                slid[i].path.addPath(path)
            }
        }
        return slid
    }
}

extension WorldSide {
    static let all: [WorldSide] = [.americas, .europeAfrica, .asia, .pacific]

    var title: String {
        switch self {
        case .americas: "The Americas"
        case .europeAfrica: "Europe and Africa"
        case .asia: "Asia"
        case .pacific: "The Pacific"
        }
    }

    /// "the Americas", "Asia"…
    var titleInSentence: String {
        title.replacingOccurrences(of: "The ", with: "the ")
    }

    var symbol: String {
        switch self {
        case .americas: "globe.americas.fill"
        case .europeAfrica: "globe.europe.africa.fill"
        case .asia: "globe.asia.australia.fill"
        case .pacific: "water.waves"
        }
    }
}
