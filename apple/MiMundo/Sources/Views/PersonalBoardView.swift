import MiMundoCore
import SwiftData
import SwiftUI

/// A kid's own board (requirements §3.6), opened from their avatar in the
/// top bar. Only this kid's answers are fetched: siblings never see each
/// other's scores. Every number comes from one Rust call
/// (`personal_board`, via `Board.board`); this lays it out.
struct PersonalBoardView: View {
    let kid: Profile

    @Environment(\.dismiss) private var dismiss
    @Environment(AtlasStore.self) private var atlasStore
    @Environment(GameDayClock.self) private var clock
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var answers: [QuizAnswer]
    @Query private var drawings: [FlagDrawing]
    @Query private var visits: [Visit]
    @State private var speaker = CardSpeaker()

    init(kid: Profile) {
        self.kid = kid
        let id = kid.id
        _answers = Query(filter: Board.answers(of: id))
        _drawings = Query(filter: Board.drawings(of: id))
        _visits = Query(filter: Board.visits(of: id))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let atlas = atlasStore.atlas {
                    content(atlas: atlas)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(BoardWords.title)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("boardDone")
                }
            }
        }
        // Page-sized, so the tiles get two columns on an iPad mini in
        // portrait instead of one in a narrow form sheet.
        .presentationSizing(.page)
        .onDisappear { speaker.stop() }
    }

    private func content(atlas: Atlas) -> some View {
        let visitDays = visits.map(\.day)
        let board = Board.board(answers: answers, drawings: drawings, visitDays: visitDays,
                                today: clock.today, places: BoardPlaces(atlas: atlas))
        let attendance = attendanceSummary(visitDays: visitDays, today: clock.today)
        let names = CountryNames(atlas: atlas)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !board.hasAnswers {
                    welcome
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    PointsTile(board: board, speaker: speaker)
                    DaysTile(attendance: attendance, streak: board.streak, speaker: speaker)
                    CountriesTile(strengths: board.strongestCountries, names: names, speaker: speaker)
                    ContinentsTile(strengths: board.strongestContinents, speaker: speaker)
                    if !board.mostImproved.isEmpty {
                        ImprovedTile(improvements: board.mostImproved, names: names, speaker: speaker)
                    }
                    // Kid vs. grown-ups (§3.8) will add its "You 42 · Dad 38"
                    // tile here, after the kid's own tiles.
                }
            }
            .padding(20)
        }
        .accessibilityIdentifier("personalBoard")
    }

    /// Two columns on an iPad mini in portrait, three in landscape; one at
    /// the largest text sizes so nothing gets squeezed.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 560 : 320), spacing: 20, alignment: .top)]
    }

    private var welcome: some View {
        Label(BoardWords.welcome, systemImage: "sparkles")
            .font(.title2.bold())
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(.tint.opacity(0.12), in: .rect(cornerRadius: 24))
    }
}

/// Country names and flags by id, for the board's tiles.
struct CountryNames {
    private let byID: [String: AtlasCountry]

    init(atlas: Atlas) {
        byID = Dictionary(atlas.countries.map { ($0.meta.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func name(_ id: String) -> String { byID[id]?.name ?? id }
    func flag(_ id: String) -> String? { byID[id].flatMap { $0.hasFlag ? $0.flagAsset : nil } }

    /// A most-improved place's name: a country's from the map data, an
    /// area's or continent's as it is.
    func name(of improvement: BoardImprovement) -> String {
        improvement.level == .country ? name(improvement.key) : improvement.key
    }
}

// MARK: - Tiles

/// One tile: a title with a read-aloud button, and its content. The tile
/// reads as one VoiceOver element with `spoken` as its label; the button
/// reads the same words aloud for kids who can't read them yet.
private struct BoardTile<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let spoken: String
    let speaker: CardSpeaker
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol)
                    .font(.title3.bold())
                    .foregroundStyle(tint)
                Spacer(minLength: 8)
                Button {
                    speaker.say([spoken])
                } label: {
                    Image(systemName: "speaker.wave.2.circle.fill")
                        .font(.title)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(tint)
                .accessibilityLabel("Read \(title) aloud")
            }
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 24))
    }
}

/// 0–3 stars, the quiz's rating symbol.
private struct BoardStars: View {
    let stars: UInt32
    var size: Font = .title3

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: i < Int(stars) ? PointsStyle.ratingSymbol : "star")
                    .foregroundStyle(i < Int(stars) ? Color.yellow : Color.gray.opacity(0.4))
            }
        }
        .font(size)
        .accessibilityHidden(true)
    }
}

private struct Placeholder: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PointsTile: View {
    let board: PersonalBoard
    let speaker: CardSpeaker

    var body: some View {
        BoardTile(title: BoardWords.pointsTitle, symbol: BoardWords.pointsSymbol, tint: .orange,
                  spoken: BoardWords.pointsSpoken(board), speaker: speaker) {
            if let points = BoardWords.points(board) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(points)
                        .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                        .monospacedDigit()
                    if board.pointsThisWeek > 0 {
                        Text(BoardWords.thisWeek(board.pointsThisWeek))
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Placeholder(text: BoardWords.pointsPlaceholder(board))
            }
        }
    }
}

private struct DaysTile: View {
    let attendance: AttendanceSummary
    let streak: BoardStreak
    let speaker: CardSpeaker

    var body: some View {
        BoardTile(title: BoardWords.daysTitle, symbol: "flame.fill", tint: .red,
                  spoken: BoardWords.daysSpoken(daysThisWeek: attendance.daysPlayedLast7, streak: streak),
                  speaker: speaker) {
            VStack(alignment: .leading, spacing: 10) {
                AttendanceGauge(summary: attendance)
                Text(BoardWords.daysThisWeek(attendance.daysPlayedLast7))
                    .font(.headline)
                if let words = BoardWords.streak(streak) {
                    Label {
                        Text(words)
                    } icon: {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }
                    .font(.headline)
                        .monospacedDigit()
                } else {
                    Placeholder(text: BoardWords.streakStart(streak))
                }
            }
        }
    }
}

private struct CountriesTile: View {
    let strengths: [BoardStrength]
    let names: CountryNames
    let speaker: CardSpeaker

    private var spoken: String {
        BoardWords.placesSpoken(title: BoardWords.countriesTitle,
                                strengths.map { (names.name($0.key), $0.stars) },
                                empty: BoardWords.countriesEmpty)
    }

    var body: some View {
        BoardTile(title: BoardWords.countriesTitle, symbol: "flag.fill", tint: .blue,
                  spoken: spoken, speaker: speaker) {
            if strengths.isEmpty {
                Placeholder(text: BoardWords.countriesEmpty)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(strengths, id: \.key) { strength in
                        row(strength)
                    }
                }
            }
        }
    }

    private func row(_ strength: BoardStrength) -> some View {
        HStack(spacing: 12) {
            if let flag = names.flag(strength.key) {
                Image(flag)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 48, height: 32)
                    .clipShape(.rect(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.black.opacity(0.15)))
            }
            Text(names.name(strength.key))
                .font(.headline)
                .lineLimit(2)
            Spacer(minLength: 8)
            BoardStars(stars: strength.stars)
        }
    }
}

private struct ContinentsTile: View {
    let strengths: [BoardStrength]
    let speaker: CardSpeaker

    private var spoken: String {
        BoardWords.placesSpoken(title: BoardWords.continentsTitle,
                                strengths.map { ($0.key, $0.stars) },
                                empty: BoardWords.continentsEmpty)
    }

    var body: some View {
        BoardTile(title: BoardWords.continentsTitle, symbol: "globe.americas.fill", tint: .green,
                  spoken: spoken, speaker: speaker) {
            if strengths.isEmpty {
                Placeholder(text: BoardWords.continentsEmpty)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(strengths, id: \.key) { strength in
                        HStack {
                            Text(strength.key).font(.headline)
                            Spacer(minLength: 8)
                            BoardStars(stars: strength.stars)
                        }
                    }
                }
            }
        }
    }
}

private struct ImprovedTile: View {
    let improvements: [BoardImprovement]
    let names: CountryNames
    let speaker: CardSpeaker

    private var spoken: String {
        let lines = improvements.map {
            BoardWords.improvedSpoken(names.name(of: $0), before: $0.starsBefore, after: $0.starsAfter)
        }
        return "\(BoardWords.improvedTitle): " + lines.joined(separator: " ")
    }

    var body: some View {
        BoardTile(title: BoardWords.improvedTitle, symbol: "chart.line.uptrend.xyaxis", tint: .purple,
                  spoken: spoken, speaker: speaker) {
            VStack(alignment: .leading, spacing: 12) {
                // An area and a continent could share a name: key by position.
                ForEach(Array(improvements.enumerated()), id: \.offset) { _, improvement in
                    row(improvement)
                }
            }
        }
    }

    private func row(_ improvement: BoardImprovement) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(BoardWords.improved(names.name(of: improvement)))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                BoardStars(stars: improvement.starsBefore, size: .body)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                BoardStars(stars: improvement.starsAfter, size: .body)
            }
        }
    }
}
