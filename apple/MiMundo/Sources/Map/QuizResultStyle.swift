import MiMundoCore
import SwiftUI

/// A finished quiz country's result, as the map and its legend show it
/// (UX review D3). Which result a country gets is the Rust core's
/// `country_result`; this is only how each one looks and reads.
///
/// The five fills run from green to red. They stand apart by lightness as
/// well as hue (for red-green colour blindness), and are more saturated than
/// the pale land colours; each also has its own badge, so none relies on
/// colour alone.
enum QuizResult: CaseIterable, Sendable {
    case allRight, soClose, someRight, toLearn, allWrong

    init(_ result: CountryResult) {
        switch result {
        case .allRight: self = .allRight
        case .soClose: self = .soClose
        case .someRight: self = .someRight
        case .toLearn: self = .toLearn
        case .allWrong: self = .allWrong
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
        case .allWrong: "All wrong"
        }
    }

    /// The badge on the map and in the legend.
    var symbol: String {
        switch self {
        case .allRight: "checkmark.circle.fill"
        case .soClose: "hand.thumbsup.circle.fill"
        case .someRight: "circle.lefthalf.filled"
        case .toLearn: "book.circle.fill"
        case .allWrong: "xmark.octagon.fill"
        }
    }

    /// The country's fill on the map: green, light yellow-green, yellow,
    /// orange, red.
    var fill: Color {
        switch self {
        case .allRight: Color(red: 0.00, green: 0.47, blue: 0.24)
        case .soClose: Color(red: 0.82, green: 0.97, blue: 0.45)
        case .someRight: Color(red: 0.97, green: 0.73, blue: 0.00)
        case .toLearn: Color(red: 0.89, green: 0.40, blue: 0.05)
        case .allWrong: Color(red: 0.62, green: 0.02, blue: 0.10)
        }
    }

    /// The badge's colour: a darker shade of the fill, for contrast on it.
    var badge: Color {
        switch self {
        case .allRight: Color(red: 0.00, green: 0.24, blue: 0.11)
        case .soClose: Color(red: 0.22, green: 0.36, blue: 0.00)
        case .someRight: Color(red: 0.42, green: 0.28, blue: 0.00)
        case .toLearn: Color(red: 0.45, green: 0.16, blue: 0.00)
        case .allWrong: Color(red: 0.28, green: 0.00, blue: 0.03)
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

/// A small key to the quiz map's results: only the ones on the map. One row
/// if it fits, else two, else a column (five entries at large text sizes).
struct QuizResultLegend: View {
    let results: [QuizResult]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(results)
            VStack(spacing: 8) {
                row(Array(results.prefix(3)))
                row(Array(results.dropFirst(3)))
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(results, id: \.self) { entry($0) }
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        // Bigger than this, a column of five would hide the country asked.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Key: " + results.map(\.word).joined(separator: ", "))
    }

    private func row(_ results: [QuizResult]) -> some View {
        HStack(spacing: 14) {
            ForEach(results, id: \.self) { entry($0) }
        }
    }

    /// The badge on a disc of the fill, as on the map, and the word.
    private func entry(_ result: QuizResult) -> some View {
        HStack(spacing: 6) {
            Image(systemName: result.symbol)
                .foregroundStyle(result.badge)
                .padding(4)
                .background(result.fill, in: .circle)
            Text(result.word).lineLimit(1).fixedSize()
        }
    }
}
