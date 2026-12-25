import MiMundoCore
import SwiftUI

/// One country as VoiceOver (and Switch Control, Voice Control) meets it:
/// the map is a drawing, so each country on screen gets an invisible
/// element laid over it.
struct MapElement: Identifiable, Equatable {
    let id: UInt32
    let label: String
    /// Where it stands: "To do", "Chosen"… (empty when nothing to say).
    let value: String
    /// In the map view's coordinates, inside the area below the top bar.
    let frame: CGRect
    let isSelected: Bool
}

/// What the countries on the map mean right now: the same facts the
/// drawing uses, so what VoiceOver says matches what a sighted kid sees.
struct MapAccessibilityRules {
    enum Mode: Equatable {
        /// Tap a country to open its card.
        case explore
        /// Parents building a quiz: tap to add or remove.
        case picking
        /// Tap a country still to find.
        case quiz
        /// Parent stats: tap a country to see its questions.
        case stats
    }

    var mode: Mode = .explore
    var marks: [UInt32: QuizMark] = [:]
    /// Quiz: countries still to answer.
    var quizTargets: Set<UInt32> = []
    /// Quiz: all the quiz's countries in the quiz's own order, so each
    /// secret one keeps its number wherever the camera is (falls back to
    /// id order when empty).
    var quizOrder: [UInt32] = []
    /// Quiz: countries whose own name the map draws. `nil` draws none.
    var namedCountries: Set<UInt32>?
    var chosen: Set<UInt32> = []
    /// Stats: how well each country is known, in words.
    var states: [UInt32: String] = [:]
    var selected: UInt32?
    /// Quiz: the country a wrong answer picked, in the quiz or not.
    var picked: UInt32?

    /// A quiz never reads out a country it is asking about: the name is
    /// spoken only where the map draws it (requirements §3.2), by the same
    /// rule the drawing uses.
    func nameIsShown(_ id: UInt32) -> Bool {
        mode != .quiz || countryNameShown(id, showsAll: false, named: namedCountries)
    }

    /// Whether a country is one to reach: in a quiz only its own, and in
    /// the stats only those of the place shown (a tap on others does
    /// nothing).
    func lists(_ id: UInt32) -> Bool {
        switch mode {
        case .quiz: marks[id] != nil || id == picked
        case .stats: states[id] != nil
        case .explore, .picking: true
        }
    }

    /// Listed however small they are on screen: in a quiz the ones still to
    /// do, and both countries of a wrong answer.
    var alwaysListed: [UInt32] {
        guard mode == .quiz else { return [] }
        guard let picked else { return Array(quizTargets) }
        return Array(quizTargets.union([picked, selected ?? picked]))
    }

    /// The number of a secret country among all the quiz's, and how many
    /// there are; fixed for the whole quiz.
    func number(of id: UInt32) -> (n: Int, of: Int)? {
        let order = quizOrder.isEmpty ? marks.keys.sorted() : quizOrder
        return order.firstIndex(of: id).map { ($0 + 1, order.count) }
    }

    func state(of id: UInt32) -> String {
        switch mode {
        case .explore:
            return ""
        case .picking:
            return chosen.contains(id) ? "Chosen" : "Not chosen"
        case .stats:
            return states[id] ?? ""
        case .quiz:
            if id == picked { return "Your answer" }
            // The same words as the results map's key (`QuizResult.word`).
            switch marks[id] {
            case .todo: return "To do"
            case .done(let result): return "Answered: \(result.word.lowercased())"
            case .mastery, nil: return ""
            }
        }
    }
}

/// Whether the map shows a country's own name: in a quiz only the ones
/// named (`named`; none when it is nil), otherwise all of them if the map
/// shows names. The drawing and VoiceOver both ask this, so what is read
/// out is only ever what is drawn.
func countryNameShown(_ id: UInt32, showsAll: Bool, named: Set<UInt32>?) -> Bool {
    named?.contains(id) ?? showsAll
}

enum MapAccessibility {
    /// The countries VoiceOver can reach at this camera, in reading order.
    /// One transform (`layout.mapToScreen`) and one call to the Rust core's
    /// `listed_countries`, which decides which are worth listing and where
    /// their elements go; this only names them.
    static func elements(atlas: Atlas, layout: MapLayout, camera: MapCamera,
                         rules: MapAccessibilityRules) -> [MapElement] {
        let toScreen = layout.mapToScreen(camera)
        let onScreen = layout.visibleMapRect(camera)
        let candidates = atlas.countries.filter {
            rules.lists($0.id) && $0.bounds.intersects(onScreen)
        }
        let listed = listedCountries(
            view: layout.viewport,
            countries: candidates.map {
                ScreenTarget(index: $0.id, bounds: MapRect($0.mainBounds.applying(toScreen)))
            },
            always: rules.alwaysListed)
        return listed.compactMap { item in
            guard atlas.countries.indices.contains(Int(item.index)) else { return nil }
            let country = atlas.countries[Int(item.index)]
            // Countries the quiz keeps secret are numbered, so they can be
            // told apart, from the quiz's own order: the number never
            // changes as the camera moves.
            let label: String
            if rules.nameIsShown(item.index) {
                label = country.name
            } else if let number = rules.number(of: item.index) {
                label = "Country \(number.n) of \(number.of)"
            } else {
                label = "Country"
            }
            let f = item.frame
            return MapElement(id: item.index, label: label, value: rules.state(of: item.index),
                              frame: CGRect(x: f.minX, y: f.minY, width: f.maxX - f.minX, height: f.maxY - f.minY),
                              isSelected: rules.selected == item.index)
        }
    }

    /// The map's own label: what it is, and in a quiz how much is left.
    static func label(rules: MapAccessibilityRules) -> String {
        rules.mode == .quiz
            ? "World map, \(countries(rules.quizTargets.count)) to find"
            : "World map"
    }

    /// How far in the map is, which side of the world a turned map faces and
    /// how many countries are listed, spoken again each time one changes.
    static func value(camera: MapCamera, listedCount: Int?) -> String {
        // The whole world is the core's minimum zoom (`camera_zoom_limits`).
        var zoom = camera.zoom < MapCamera.minZoom * 1.05
            ? "Whole world"
            : "Zoomed in \(zoomText(camera.zoom)) times"
        if let side = sideFacing(meridian: camera.meridian) {
            // Zoomed in, the middle of the screen can be somewhere else.
            zoom += camera.zoom < MapCamera.minZoom * 1.05
                ? ", centred on \(side.titleInSentence)"
                : " on a map centred on \(side.titleInSentence)"
        }
        return listedCount.map { "\(zoom), \(countries($0)) in view" } ?? zoom
    }

    /// 4.2 and 12, not 4.20 or 12.0.
    private static func zoomText(_ zoom: CGFloat) -> String {
        let text = String(format: "%.1f", Double(zoom))
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    static func countries(_ n: Int) -> String {
        n == 1 ? "1 country" : "\(n) countries"
    }
}
