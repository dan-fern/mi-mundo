import MiMundoCore
import SwiftUI

// The sections of a kid's page (KidPageView). Each lays out one part of the
// Rust core's `KidStats`; the words are `KidStatsWords`.

/// The whole place: first tries, after practice, and the 30-day trend.
struct SummarySection: View {
    let place: StatsPlace
    let stats: KidStats
    let window: StatsWindow

    var body: some View {
        Section(place.name) {
            ScoreRow(title: MasteryView.firstTry.rawValue, score: stats.firstTry, window: window)
            ScoreRow(title: MasteryView.afterPractice.rawValue, score: stats.afterPractice, window: window)
            LabeledContent {
                Text(KidStatsWords.trend(stats.trend))
            } label: {
                Text("First tries, last 30 days")
                Text("Compared with the 30 days before")
            }
        }
    }
}

private struct ScoreRow: View {
    let title: String
    let score: StatsScore
    let window: StatsWindow

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                if let percent = KidStatsWords.percent(score) {
                    Text(percent).font(.title3.bold()).foregroundStyle(.primary)
                }
                MasteryLabel(mastery: score.mastery, window: window)
                    .font(.subheadline)
            }
        } label: {
            Text(title)
            if score.tally.answered > 0 { Text(KidStatsWords.count(score.tally)) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Learning

/// How questions go over repeat tries: how many went each way, then the
/// ones worth knowing about.
struct LearningSections: View {
    let learning: Learning
    let names: CountryNames
    let open: (String) -> Void

    var body: some View {
        Section {
            if isEmpty {
                Text("Nothing here yet. This fills in as quizzes are played.")
                    .foregroundStyle(.secondary)
            } else {
                counts
            }
        } header: {
            Text("Learning")
        } footer: {
            if !isEmpty {
                Text("Each name, capital, language or flag, by how its tries went the last time it came up. Wobbly means right at first, then missed: the first may have been a guess.")
            }
        }
        QuestionsSection(title: "Takes longest", note: "Missed on two tries or more.",
                         questions: learning.slow, names: names, open: open)
        QuestionsSection(title: "Picks up quickly", note: "Missed once, then right on the second try.",
                         questions: learning.quick, names: names, open: open)
        QuestionsSection(title: "It stuck", note: "Picked up, and right first time when it last came back on a later day.",
                         questions: learning.stuck, names: names, open: open)
        QuestionsSection(title: "It slipped", note: "Picked up, but missed at first when it last came back on a later day.",
                         questions: learning.slipped, names: names, open: open)
    }

    private var isEmpty: Bool {
        let c = learning.counts
        return c.knewIt + c.pickedUp + c.stillLearning + c.wobbly + c.missedOnce == 0
    }

    @ViewBuilder private var counts: some View {
        let c = learning.counts
        LabeledContent("Knew it", value: "\(c.knewIt)")
        LabeledContent("Picked it up", value: "\(c.pickedUp)")
        LabeledContent("Still learning", value: "\(c.stillLearning)")
        LabeledContent("Wobbly", value: "\(c.wobbly)")
        LabeledContent("Missed once", value: "\(c.missedOnce)")
    }
}

/// One learning list: the first few, and the rest on request. Hidden when
/// it's empty.
private struct QuestionsSection: View {
    let title: String
    let note: String
    let questions: [LearningQuestion]
    let names: CountryNames
    let open: (String) -> Void

    private static let few = 5
    @State private var showsAll = false

    var body: some View {
        if !questions.isEmpty {
            Section {
                ForEach(showsAll ? questions : Array(questions.prefix(Self.few)), id: \.id) { question in
                    Button { open(question.countryId) } label: { row(question) }
                        .buttonStyle(.plain)
                }
                if questions.count > Self.few, !showsAll {
                    Button("Show all \(questions.count)") { showsAll = true }
                }
            } header: {
                Text(title)
            } footer: {
                Text(note)
            }
        }
    }

    private func row(_ question: LearningQuestion) -> some View {
        StatsRow(flag: names.flag(question.countryId),
                 title: KidStatsWords.question(question.kind, country: names.name(question.countryId))) {
            ShownRounds(question: question)
        }
    }
}

/// The few times a question came up that the core picked for its row, oldest
/// first, with "…" where some are left out: in a row, or one under another
/// when that's too wide.
private struct ShownRounds: View {
    let question: LearningQuestion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { marks }
            VStack(alignment: .leading, spacing: 4) { marks }
        }
    }

    private var marks: some View {
        ForEach(question.shown, id: \.self) { index in
            if index > 0, question.shown.contains(where: { $0 < index }), !question.shown.contains(index - 1) {
                Text("…").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            if question.rounds.indices.contains(Int(index)) {
                TryMarks(tries: question.rounds[Int(index)].tries)
            }
        }
    }
}

/// A flag, a title and a detail that opens a country. At the largest text
/// sizes the detail goes under the title, so neither is squeezed.
private struct StatsRow<Detail: View>: View {
    let flag: String?
    let title: String
    @ViewBuilder let detail: Detail
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            FlagThumbnail(asset: flag)
            layout {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                detail
            }
            Image(systemName: "chevron.right")
                .font(.footnote.bold())
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension LearningQuestion {
    /// One question: a country and a kind.
    var id: String { "\(countryId)-\(kind)" }
}

/// ✗ ✗ ✓: each try's own shape as well as colour, and words for VoiceOver.
struct TryMarks: View {
    let tries: [TryMark]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(tries.enumerated()), id: \.offset) { _, mark in
                Image(systemName: mark.symbol).foregroundStyle(mark.tint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(KidStatsWords.triesSpoken(tries))
    }
}

private extension TryMark {
    var symbol: String {
        switch self {
        case .right: "checkmark.circle.fill"
        case .soClose: "hand.thumbsup.circle"
        case .missed: "xmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .right: .green
        case .soClose: .orange
        case .missed: .pink
        }
    }
}

struct FlagThumbnail: View {
    let asset: String?

    var body: some View {
        if let asset {
            Image(asset)
                .resizable()
                .scaledToFit()
                .frame(width: 42, height: 28)
                .clipShape(.rect(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(.black.opacity(0.15)))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Countries

/// The map in words: every country by mastery, what needs work first.
struct CountriesSection: View {
    let countries: [CountryStats]
    let view: MasteryView
    let window: StatsWindow
    let names: CountryNames
    let open: (String) -> Void

    var body: some View {
        ForEach(Mastery.inOrder, id: \.self) { mastery in
            let group = countries.filter { view.score($0).mastery == mastery }
                .sorted { names.name($0.countryId) < names.name($1.countryId) }
            if !group.isEmpty {
                Section {
                    // Often most of the world, so closed to start with.
                    if mastery == .notAsked {
                        DisclosureGroup("\(MapAccessibility.countries(group.count))") { rows(group) }
                    } else {
                        rows(group)
                    }
                } header: {
                    MasteryLabel(mastery: mastery, window: window)
                }
            }
        }
    }

    private func rows(_ group: [CountryStats]) -> some View {
        ForEach(group, id: \.countryId) { country in
            Button { open(country.countryId) } label: { row(country) }
                .buttonStyle(.plain)
        }
    }

    private func row(_ country: CountryStats) -> some View {
        let score = view.score(country)
        return StatsRow(flag: names.flag(country.countryId), title: names.name(country.countryId)) {
            if score.tally.answered > 0 {
                Text(KidStatsWords.count(score.tally)).foregroundStyle(.secondary)
            }
        }
        .accessibilityValue(KidStatsWords.mastery(score.mastery, window: window))
    }
}

// MARK: - Mix-ups, help, days and points

struct MixUpsSection: View {
    let mixUps: [MixUp]
    let names: CountryNames

    var body: some View {
        Section {
            if mixUps.isEmpty {
                Text("None so far.").foregroundStyle(.secondary)
            }
            ForEach(mixUps, id: \.id) { mixUp in
                LabeledContent {
                    Text(KidStatsWords.mixUp(mixUp))
                } label: {
                    Text("\(names.name(mixUp.countryA)) ↔ \(names.name(mixUp.countryB))")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(names.name(mixUp.countryA)) and \(names.name(mixUp.countryB)). \(KidStatsWords.mixUp(mixUp))")
            }
        } header: {
            Text("Mixes up")
        } footer: {
            Text("Two countries confused at least twice, on any try. Drawn flags aren't counted: a drawing doesn't say which flag was meant. Nor are languages: many countries share one.")
        }
    }
}

extension MixUp {
    var id: String { "\(countryA)-\(countryB)" }
}

struct FlagHelpSection: View {
    let help: FlagHelp

    private var allRecorded: Bool {
        help.colours.known == help.answered && help.outline.known == help.answered
    }

    var body: some View {
        if help.answered > 0 {
            Section {
                LabeledContent("Picked from four", value: "\(help.pickedFromFour) of \(help.answered)")
                LabeledContent("Colours shown", value: KidStatsWords.help(help.colours, of: help.answered))
                LabeledContent("Tracing outline", value: KidStatsWords.help(help.outline, of: help.answered))
            } header: {
                Text("Help with flags")
            } footer: {
                Text(allRecorded ? "Counts every try."
                     : "Counts every try. Older answers didn't record all the help used.")
            }
        }
    }
}

struct DaysAndPointsSection: View {
    let streak: BoardStreak
    let points: RewardBalance
    let window: StatsWindow

    var body: some View {
        Section {
            LabeledContent("Streak", value: KidStatsWords.streak(streak))
            LabeledContent("Points earned", value: points.earned.formatted())
            LabeledContent("Points spent", value: points.spent.formatted())
        } header: {
            Text("Days and points")
        } footer: {
            Text(window == .allTime ? "Everywhere, all time." : "Everywhere. Points are for the last 30 days.")
        }
    }
}

// MARK: - One country

/// One country's questions, try by try, each time they came up.
struct CountryStatsView: View {
    let country: CountryStats
    let names: CountryNames
    let window: StatsWindow
    let today: Int32

    var body: some View {
        List {
            Section {
                ScoreRow(title: MasteryView.firstTry.rawValue, score: country.firstTry, window: window)
                ScoreRow(title: MasteryView.afterPractice.rawValue, score: country.afterPractice, window: window)
                Text(KidStatsWords.lastAsked(country.lastAsked, today: today))
                    .foregroundStyle(.secondary)
            }
            ForEach(country.kinds, id: \.kind) { kind in
                Section {
                    ForEach(Array(kind.rounds.reversed().enumerated()), id: \.offset) { _, round in
                        RoundRow(round: round, today: today)
                    }
                } header: {
                    Text(KidStatsWords.kind(kind.kind))
                } footer: {
                    Text("First tries: \(KidStatsWords.count(kind.firstTry)). After practice: \(KidStatsWords.count(kind.afterPractice)).")
                }
            }
        }
        .navigationTitle(names.name(country.countryId))
        .accessibilityIdentifier("countryStats")
    }
}

private struct RoundRow: View {
    let round: QuestionRound
    let today: Int32

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 4) {
                TryMarks(tries: round.tries)
                Text(KidStatsWords.outcome(round))
            }
        } label: {
            Text(KidStatsWords.day(round.day, today: today))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(KidStatsWords.roundSpoken(round, today: today))
    }
}
