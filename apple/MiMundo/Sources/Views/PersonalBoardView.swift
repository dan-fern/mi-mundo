import MiMundoCore
import SwiftData
import SwiftUI

/// A kid's own board (requirements §3.6), opened from their avatar in the
/// top bar. Only this kid's answers are fetched: siblings never see each
/// other's scores. Every number comes from one Rust call
/// (`personal_board`, via `Board.board`); this lays it out. Kid vs.
/// grown-ups (§3.8) adds a tile only once a grown-up has played a quiz
/// the kid played (`versus_board`, via `Versus.boardTile`).
struct PersonalBoardView: View {
    let kid: Profile

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AtlasStore.self) private var atlasStore
    @Environment(GameDayClock.self) private var clock
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var answers: [QuizAnswer]
    @Query private var visits: [Visit]
    @State private var speaker = CardSpeaker()
    /// Each drawn flag's share of a right answer. Loaded when the board opens,
    /// like the tile below: nobody can play while it's open.
    @State private var drawn: [UUID: Int]?
    @State private var versus: Versus.BoardTile?

    init(kid: Profile) {
        self.kid = kid
        let id = kid.id
        _answers = Query(filter: Board.answers(of: id))
        _visits = Query(filter: Board.visits(of: id))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let atlas = atlasStore.atlas, let drawn {
                    content(atlas: atlas, drawn: drawn)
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
        .onAppear { drawn = QuizPlay.drawingCredits(for: answers, in: context) }
        .task {
            versus = Versus.boardTile(kidID: kid.id, in: context)
        }
    }

    private func content(atlas: Atlas, drawn: [UUID: Int]) -> some View {
        let board = Board.board(answers: answers, drawn: drawn, visitDays: visits.map(\.day),
                                today: clock.today, places: BoardPlaces(atlas: atlas))
        let names = CountryNames(atlas: atlas)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !board.hasAnswers {
                    welcome
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    PointsTile(board: board, speaker: speaker)
                    DaysTile(attendance: board.attendance, streak: board.streak, speaker: speaker)
                    CountriesTile(strengths: board.strongestCountries, names: names, speaker: speaker)
                    ContinentsTile(strengths: board.strongestContinents, speaker: speaker)
                    if !board.mostImproved.isEmpty {
                        ImprovedTile(improvements: board.mostImproved, names: names, speaker: speaker)
                    }
                    // After the kid's own tiles; hidden unless a grown-up played.
                    if let versus {
                        VersusTile(tile: versus, speaker: speaker)
                    }
                }
            }
            .padding(20)
        }
        .accessibilityIdentifier("personalBoard")
    }

    /// Two columns on an iPad mini (either way round), three on a bigger
    /// iPad in landscape; one at the largest text sizes, whatever the width.
    private var columns: [GridItem] {
        typeSize.isAccessibilitySize
            ? [GridItem(.flexible(), alignment: .top)]
            : [GridItem(.adaptive(minimum: 320), spacing: 20, alignment: .top)]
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
        switch improvement.level {
        case .country: name(improvement.key)
        case .area: BoardWords.areaName(improvement.key)
        case .continent: improvement.key
        }
    }
}

// MARK: - Tiles

/// One tile: a title with a read-aloud button, and its content. For
/// VoiceOver the whole tile is one element whose label is `spoken` (which
/// starts with the title), a header, with "Read aloud" as an action; the
/// button reads the same words aloud for kids who can't read them yet. The
/// title is in the primary colour (the tint alone is too pale on white);
/// only its symbol is tinted.
private struct BoardTile<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let spoken: String
    /// What the read-aloud button says, when it differs from VoiceOver's
    /// words (kid vs. grown-ups leaves the percentages out).
    var readAloud: String?
    let speaker: CardSpeaker
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(tint)
                }
                .font(.title3.bold())
                Spacer(minLength: 8)
                Button {
                    speaker.say([readAloud ?? spoken])
                } label: {
                    Image(systemName: "speaker.wave.2.circle.fill")
                        .font(.title)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(tint)
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isHeader)
        .accessibilityAction(named: "Read aloud") { speaker.say([readAloud ?? spoken]) }
    }
}

/// 0–3 stars, the quiz's rating symbol: filled yellow (with an orange
/// outline) as on the quiz's end screen, empty ones as secondary outlines,
/// so shape and not only colour tells them apart. Read as words by the
/// tile, so hidden here.
private struct BoardStars: View {
    let stars: UInt32
    var size: Font = .title3

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                if i < Int(stars) {
                    // Yellow alone is too pale on the light tile: a darker
                    // outline keeps a filled star visible.
                    Image(systemName: PointsStyle.ratingSymbol)
                        .foregroundStyle(.yellow)
                        .overlay { Image(systemName: "star").foregroundStyle(.orange) }
                } else {
                    Image(systemName: "star").foregroundStyle(.secondary)
                }
            }
        }
        .font(size)
        .accessibilityHidden(true)
    }
}

/// Kid vs. grown-ups (§3.8): the latest quiz a grown-up played too, and
/// how many quizzes the kid beat a grown-up on (hidden at 0).
private struct VersusTile: View {
    let tile: Versus.BoardTile
    let speaker: CardSpeaker

    var body: some View {
        BoardTile(title: VersusWords.title, symbol: VersusWords.symbol, tint: .purple,
                  spoken: VersusWords.boardSpoken(tile),
                  readAloud: VersusWords.boardSpoken(tile, percent: false), speaker: speaker) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tile.quizTitle)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                VersusScores(quiz: tile.latest)
                Text(VersusWords.headline(tile.latest))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let won = VersusWords.quizzesWon(tile.board.quizzesWon) {
                    Label {
                        Text(won)
                    } icon: {
                        Image(systemName: "trophy.fill").foregroundStyle(.orange)
                    }
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("versusTile")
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
        PlaceRow(name: names.name(strength.key), stars: strength.stars) {
            if let flag = names.flag(strength.key) {
                Image(flag)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 48, height: 32)
                    .clipShape(.rect(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.black.opacity(0.15)))
            }
        }
    }
}

/// A place and its stars on one line; at the largest text sizes the stars
/// go under the name, so long names ("Bosnia and Herzegovina") wrap rather
/// than being cut off.
private struct PlaceRow<Leading: View>: View {
    let name: String
    let stars: UInt32
    @ViewBuilder var leading: Leading
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                leading
                Text(name)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            BoardStars(stars: stars)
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
                        PlaceRow(name: strength.key, stars: strength.stars) { EmptyView() }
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
