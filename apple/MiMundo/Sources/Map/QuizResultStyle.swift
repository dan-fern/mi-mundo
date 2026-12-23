import MiMundoCore
import SwiftUI

/// A finished quiz country's result, as the map and its legend show it
/// (UX review D3). Which result a country gets is the Rust core's
/// `country_result`; this is only how each one looks and reads.
///
/// The fills are deep and saturated, so they stand apart by lightness from
/// the pale land colours and from the bright yellow of the country being
/// asked; each also has its own badge, so none relies on colour alone.
enum QuizResult: CaseIterable, Sendable {
    case allRight, soClose, someRight, toLearn

    init(_ result: CountryResult) {
        switch result {
        case .allRight: self = .allRight
        case .soClose: self = .soClose
        case .someRight: self = .someRight
        case .toLearn: self = .toLearn
        }
    }

    /// The result for a country whose answers earned these credits (percent).
    init(credits: [Int]) {
        self.init(countryResult(creditPercents: credits.map { UInt32(clamping: max($0, 0)) }))
    }

    /// The legend's words (and what VoiceOver says).
    var word: String {
        switch self {
        case .allRight: "All right"
        case .soClose: "So close"
        case .someRight: "Some right"
        case .toLearn: "To learn"
        }
    }

    /// The badge on the map and in the legend.
    var symbol: String {
        switch self {
        case .allRight: "checkmark.circle.fill"
        case .soClose: "hand.thumbsup.circle.fill"
        case .someRight: "circle.lefthalf.filled"
        case .toLearn: "book.circle.fill"
        }
    }

    /// The country's fill on the map.
    var fill: Color {
        switch self {
        case .allRight: Color(red: 0.10, green: 0.47, blue: 0.24)
        case .soClose: Color(red: 0.88, green: 0.50, blue: 0.10)
        case .someRight: Color(red: 0.44, green: 0.36, blue: 0.80)
        case .toLearn: Color(red: 0.47, green: 0.52, blue: 0.60)
        }
    }

    /// The badge's colour: a darker shade of the fill, for contrast on it.
    var badge: Color {
        switch self {
        case .allRight: Color(red: 0.04, green: 0.30, blue: 0.13)
        case .soClose: Color(red: 0.58, green: 0.28, blue: 0.0)
        case .someRight: Color(red: 0.26, green: 0.19, blue: 0.56)
        case .toLearn: Color(red: 0.22, green: 0.26, blue: 0.33)
        }
    }

    /// The results on a map, in legend order, each once.
    static func present(in marks: [UInt32: QuizMark]) -> [QuizResult] {
        let shown = Set(marks.values.compactMap(\.result))
        return allCases.filter(shown.contains)
    }
}

extension QuizMark {
    /// A finished country's result, if this is one.
    var result: QuizResult? {
        if case .done(let result) = self { result } else { nil }
    }

    var isMastery: Bool {
        if case .mastery = self { true } else { false }
    }

    /// The badge drawn on the country, if it gets one.
    var badge: (symbol: String, color: Color, halo: Color)? {
        switch self {
        case .done(let result): (result.symbol, result.badge, .white)
        case .mastery(let mastery): (mastery.symbol, .white, .black.opacity(0.4))
        case .todo, .picked: nil
        }
    }
}

/// A small key to the quiz map's results: only the ones on the map.
struct QuizResultLegend: View {
    let results: [QuizResult]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(results, id: \.self) { result in
                Label {
                    Text(result.word)
                } icon: {
                    Image(systemName: result.symbol).foregroundStyle(result.badge)
                }
                .labelStyle(.titleAndIcon)
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Key: " + results.map(\.word).joined(separator: ", "))
    }
}
