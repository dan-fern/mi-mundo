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
    }

    var mode: Mode = .explore
    var marks: [UInt32: QuizMark] = [:]
    /// Quiz: countries still to answer.
    var quizTargets: Set<UInt32> = []
    /// Quiz: countries whose own name the map draws.
    var namedCountries: Set<UInt32>?
    var chosen: Set<UInt32> = []
    var selected: UInt32?

    /// A quiz never reads out a country it is asking about: the name is
    /// spoken only where the map draws it (requirements §3.2).
    func nameIsShown(_ id: UInt32) -> Bool {
        mode != .quiz || (namedCountries?.contains(id) ?? true)
    }

    func state(of id: UInt32) -> String {
        switch mode {
        case .explore:
            return ""
        case .picking:
            return chosen.contains(id) ? "Chosen" : "Not chosen"
        case .quiz:
            switch marks[id] {
            case .todo: return "To do"
            case .right: return "Answered, all right"
            case .missed: return "Answered, with a mistake"
            case nil: return ""
            }
        }
    }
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
            (rules.mode != .quiz || rules.marks[$0.id] != nil) && $0.bounds.intersects(onScreen)
        }
        let listed = listedCountries(
            view: layout.viewport,
            countries: candidates.map {
                ScreenTarget(index: $0.id, bounds: MapRect($0.mainBounds.applying(toScreen)))
            },
            always: rules.mode == .quiz ? Array(rules.quizTargets) : [])
        // Countries the quiz keeps secret are numbered, so they can be told apart.
        let secret = listed.filter { !rules.nameIsShown($0.index) }.map(\.index)
        return listed.map { item in
            let country = atlas.countries[Int(item.index)]
            let label: String
            if let n = secret.firstIndex(of: item.index) {
                label = "Country \(n + 1) of \(secret.count)"
            } else {
                label = country.name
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

    /// How far in the map is and how many countries are listed, spoken
    /// again each time a zoom action changes it.
    static func value(camera: MapCamera, listedCount: Int) -> String {
        let zoom = camera.zoom < 1.5 ? "Whole world" : "Zoomed in \(Int(camera.zoom.rounded())) times"
        return "\(zoom), \(countries(listedCount)) in view"
    }

    static func countries(_ n: Int) -> String {
        n == 1 ? "1 country" : "\(n) countries"
    }
}
