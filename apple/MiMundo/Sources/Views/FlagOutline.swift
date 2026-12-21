import MiMundoCore
import SwiftUI

/// A flag described as a layout and region colours (requirements §3.3),
/// from FlagLayouts.json (written by tools/check-flag-layouts.py, checked
/// against the flag pictures).
struct FlagOutlineSpec: Decodable, Equatable {
    let layout: String
    let colors: [String]
    /// The flag has an emblem, stars or other detail beyond its regions.
    /// The kid may draw it; it's never graded.
    let emblem: Bool
}

enum FlagOutlines {
    private static let all: [String: FlagOutlineSpec] = {
        guard let url = Bundle.main.url(forResource: "FlagLayouts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: FlagOutlineSpec].self, from: data)
        else { return [:] }
        return decoded
    }()

    /// The country's flag as an outline, if it can be drawn as one.
    static func spec(for country: AtlasCountry) -> FlagOutlineSpec? {
        guard country.hasFlag else { return nil }
        return all[country.meta.iso2.lowercased()]
    }

    /// By flag code ("fr").
    static func spec(code: String) -> FlagOutlineSpec? { all[code] }

    /// What's recorded as a drawn flag's answer: "v3:blue,white,red".
    static func summary(layout: String, colors: [String]) -> String {
        "\(layout):\(colors.joined(separator: ","))"
    }
}

/// The paint box (core `flag_palette`), as flag colours.
enum FlagPaint {
    static let names: [String] = flagPalette()

    static func color(_ name: String) -> Color {
        switch name {
        case "red": Color(red: 0.81, green: 0.07, blue: 0.15)
        case "maroon": Color(red: 0.54, green: 0.09, blue: 0.22)
        case "orange": Color(red: 1.0, green: 0.51, blue: 0.0)
        case "yellow": Color(red: 0.99, green: 0.82, blue: 0.09)
        case "green": Color(red: 0.0, green: 0.55, blue: 0.27)
        case "lightblue": Color(red: 0.42, green: 0.71, blue: 0.91)
        case "blue": Color(red: 0.0, green: 0.22, blue: 0.58)
        case "white": .white
        case "black": .black
        default: Color(white: 0.92)
        }
    }

    /// Said by VoiceOver and read aloud.
    static func spoken(_ name: String) -> String {
        name == "lightblue" ? "light blue" : name
    }
}

/// The regions of each layout, in the order the data's colours follow, as
/// drawable paths. The shapes are the Rust core's (`flag_layout_shapes`),
/// shared with painting (`flag_region_at`) and grading. Later regions (a
/// cross, a disc, a triangle) sit on top of earlier ones.
enum FlagLayoutShape {
    static func regions(_ layout: String, in r: CGRect) -> [Path] {
        flagLayoutShapes(layout: layout, width: Double(r.width), height: Double(r.height)).map { region in
            var path = Path()
            for part in region.parts {
                switch part {
                case let .polygon(xs, ys):
                    path.addLines(zip(xs, ys).map { CGPoint(x: r.minX + $0, y: r.minY + $1) })
                    path.closeSubpath()
                case let .ellipse(x, y, width, height):
                    path.addEllipse(in: CGRect(x: r.minX + x, y: r.minY + y, width: width, height: height))
                }
            }
            return path
        }
    }

    /// The regions' outlines for tracing: each region's parts merged, so a
    /// cross is one shape (not two bars with a box where they overlap).
    static func guide(_ layout: String, in r: CGRect) -> [Path] {
        regions(layout, in: r).map { Path($0.cgPath.normalized()) }
    }

    /// Spoken name of a layout, for VoiceOver and read-aloud.
    static func spoken(_ layout: String) -> String {
        switch layout {
        case "plain": "One colour"
        case "h2": "Two stripes across"
        case "h3": "Three stripes across"
        case "h4": "Four stripes across"
        case "h5": "Five stripes across"
        case "v2": "Two stripes up and down"
        case "v3": "Three stripes up and down"
        case "nordic": "A cross set to the left"
        case "nordic-bordered": "A cross with a border, set to the left"
        case "cross": "A cross in the middle"
        case "cross-quartered": "A cross with four corners"
        case "quarters": "Four squares"
        case "disc": "A circle in the middle"
        case "h3-disc": "Three stripes with a circle"
        case "tri-h2": "A triangle with two stripes"
        case "tri-h3": "A triangle with three stripes"
        case "tri-h5": "A triangle with five stripes"
        case "bar-h2": "A bar with two stripes"
        case "bar-h3": "A bar with three stripes"
        case "saltire": "A big X"
        case "diagonal": "A diagonal band"
        case "diagonal-down": "A diagonal band the other way"
        case "diagonal-split": "Split corner to corner"
        case "canton": "A box in the corner"
        case "canton-h2": "Two stripes with a corner box"
        case "diamond": "A diamond with a circle"
        default: layout
        }
    }
}

/// A flag outline: each region filled with its painted colour (or a pale
/// grey while still blank), the emblem strokes on top, and a frame.
struct FlagOutlineCanvas: View {
    let layout: String
    var painted: [String?] = []
    var strokes: [FlagStroke] = []
    /// Regions to ring in red after grading (wrong colour).
    var wrongRegions: Set<Int> = []

    var body: some View {
        Canvas { context, size in
            let r = CGRect(origin: .zero, size: size)
            let paths = FlagLayoutShape.regions(layout, in: r)
            for (i, path) in paths.enumerated() {
                let name = i < painted.count ? painted[i] : nil
                context.fill(path, with: .color(name.map(FlagPaint.color) ?? Color(white: 0.9)))
                context.stroke(path, with: .color(.black.opacity(name == nil ? 0.35 : 0.15)), lineWidth: 1)
            }
            for i in wrongRegions where i < paths.count {
                context.stroke(paths[i], with: .color(QuizColor.wrong), style: StrokeStyle(lineWidth: 4, dash: [8, 5]))
            }
            for stroke in strokes {
                var p = Path()
                p.addLines(stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                context.stroke(p, with: .color(FlagPaint.color(stroke.color)),
                               style: StrokeStyle(lineWidth: max(3, size.width / 60), lineCap: .round, lineJoin: .round))
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.black.opacity(0.3), lineWidth: 1))
    }

    /// The topmost region under a point, for painting.
    static func region(at point: CGPoint, layout: String, size: CGSize) -> Int? {
        flagRegionAt(layout: layout, width: Double(size.width), height: Double(size.height),
                     x: Double(point.x), y: Double(point.y)).map(Int.init)
    }
}

/// One line of the emblem, in fractions of the flag's size.
struct FlagStroke: Equatable, Codable {
    var color: String
    var points: [CGPoint]
}
