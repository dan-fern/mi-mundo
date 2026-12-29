import MiMundoCore
import SwiftData
import SwiftUI

/// A kid's page in parent mode (requirements §5.2): what they know, what
/// they're learning and where they need help, for one place and one stretch
/// of time; then Edit and Archive. Every number and label is the Rust
/// core's `kid_stats` (via `KidStatsData`); this lays it out.
struct KidPageView: View {
    let kid: Profile
    /// The parent looking, who a quiz added here is by.
    let parent: Profile

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AtlasStore.self) private var atlasStore
    @Environment(GameDayClock.self) private var clock
    @State private var data: KidStatsData?
    @State private var setup: StatsSetup?
    @State private var loadFailed = false
    @State private var editing = false
    @State private var confirmingArchive = false
    @State private var changeFailed = false
    @Query(queuedQuizzes) private var quizzes: [QuizSet]
    @Query private var records: [QueueRecord]
    @State private var suggestions: [PracticeSuggestion] = []
    @State private var practising: NewQuiz?
    @State private var addFailed = false
    @State private var addedQuiz: String?

    /// A suggested quiz in the editor.
    private struct NewQuiz: Identifiable {
        let id = UUID()
        let draft: QuizDraft
    }

    /// What the suggestions are worked out from: they change only with these.
    private struct Asked: Equatable {
        let answers: [StatsAnswer]
        let today: Int32
        let current: UUID?
        let queue: [QuizDraft]
        let order: [UUID]
    }

    private var asked: Asked? {
        guard let data, setup != nil else { return nil }
        return Asked(answers: data.answers, today: clock.today, current: records.first?.currentQuizID,
                     queue: quizzes.map(QuizDraft.init), order: quizzes.map(\.id))
    }

    var body: some View {
        Group {
            if let atlas = atlasStore.atlas, let data, let setup {
                KidStatsView(data: data, atlas: atlas, setup: setup, today: clock.today) {
                    PracticeSection(kidName: kid.name, suggestions: suggestions, quizzes: quizzes,
                                    names: setup.names, added: addedQuiz,
                                    onSetUp: { practising = NewQuiz(draft: $0) }, onPlayNext: playNext)
                } actions: { actions }
            } else {
                List {
                    if loadFailed || atlasStore.failed {
                        Text("The stats couldn't be loaded. Go back and try again.")
                    } else {
                        ProgressView()
                    }
                    actions
                }
            }
        }
        .navigationTitle(kid.name)
        .navigationBarTitleDisplayMode(.inline)
        // Also when coming back from a country, or after a verdict changed.
        .onAppear(perform: load)
        .onChange(of: atlasStore.atlas != nil) { prepare() }
        .onChange(of: asked) { _, asked in
            guard let asked, let setup else { return }
            suggestions = Practice.suggestions(answers: asked.answers, countries: setup.practice, quizzes: quizzes,
                                               current: asked.current, today: asked.today)
        }
        .sheet(isPresented: $editing) { editor }
        .alert("That change didn't save", isPresented: $changeFailed) {
            Button("OK", role: .cancel) {}
        }
        .sheet(item: $practising) { quiz in
            QuizEditor(heading: "New quiz", saveTitle: "Add", draft: quiz.draft, isNew: true) { draft in
                if QuizQueue.add(draft, by: parent, in: context) {
                    addedQuiz = draft.title
                    announceAdded(draft.title)
                } else {
                    addFailed = true
                }
            }
        }
        .alert("The quiz wasn't added", isPresented: $addFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(quizzes.count >= Int(queueMax()) ? "The queue is full." : "Please try again.")
        }
    }

    /// Said once the editor is gone: VoiceOver drops it while that closes.
    private func announceAdded(_ title: String) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            AccessibilityNotification.Announcement(PracticeWords.added(title)).post()
        }
    }

    private func playNext(_ quiz: QuizSet) {
        guard QuizQueue.playNext(quiz, in: context) else {
            changeFailed = true
            return
        }
        AccessibilityNotification.Announcement(PracticeWords.movedUp(quiz.title)).post()
    }

    private func load() {
        QuizQueue.refresh(in: context)
        do {
            data = try KidStatsData.load(kidID: kid.id, in: context)
            loadFailed = false
            prepare()
        } catch {
            dataLog.error("Couldn't load a kid's stats: \(error, privacy: .public)")
            loadFailed = true
        }
    }

    /// Once, when both the answers and the map are here.
    private func prepare() {
        guard setup == nil, let data, let atlas = atlasStore.atlas else { return }
        setup = StatsSetup(data: data, atlas: atlas)
    }

    private var actions: some View {
        Section {
            Button("Edit name and picture", systemImage: "pencil") { editing = true }
            Button("Archive \(kid.name)", systemImage: "archivebox") { confirmingArchive = true }
                .tint(.orange)
                .confirmationDialog(KidStatsWords.archiveTitle(kid.name), isPresented: $confirmingArchive,
                                    titleVisibility: .visible) {
                    Button("Archive") { archive() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(KidStatsWords.archiveMessage)
                }
        }
    }

    private var editor: some View {
        KidEditor(title: "Edit \(kid.name)", saveTitle: "Save", name: kid.name, emoji: kid.emoji) { name, emoji in
            kid.name = name
            kid.emoji = emoji
            context.saveOrRollback("edit kid")
        }
    }

    private func archive() {
        kid.archivedAt = .now
        if context.saveOrRollback("archive kid") { dismiss() } else { changeFailed = true }
    }
}

/// What the page looks up, and the place it opens on: worked out once, as
/// it goes through the whole map and every answer.
private struct StatsSetup {
    let places: StatsPlaces
    let names: CountryNames
    let opensOn: StatsPlace
    let practice: [PracticeCountry]

    init(data: KidStatsData, atlas: Atlas) {
        places = StatsPlaces(atlas: atlas)
        names = CountryNames(atlas: atlas)
        opensOn = places.latest(for: data.answers)
        practice = Practice.countries(in: places.regions)
    }
}

/// Which try the map and the country list go by.
enum MasteryView: String, CaseIterable, Identifiable {
    case firstTry = "First try"
    case afterPractice = "After practice"
    var id: String { rawValue }

    func score(_ country: CountryStats) -> StatsScore {
        self == .firstTry ? country.firstTry : country.afterPractice
    }
}

/// The map and what goes with it. Side by side when the page is wide, the
/// map on top when it's tall; the map never scrolls away, so dragging it
/// always moves the map and dragging the list always scrolls.
private struct KidStatsView<Suggestions: View, Actions: View>: View {
    let data: KidStatsData
    let atlas: Atlas
    let today: Int32
    @ViewBuilder let practice: Suggestions
    @ViewBuilder let actions: Actions

    /// What the numbers were worked out from: they change only with these.
    private struct Asked: Equatable {
        var place: StatsPlace
        var window: StatsWindow
        var today: Int32
        var data: KidStatsData
    }

    private let places: StatsPlaces
    private let names: CountryNames
    @State private var place: StatsPlace
    @State private var window: StatsWindow = .allTime
    @State private var view: MasteryView = .firstTry
    @State private var stats: KidStats?
    @State private var openCountry: String?

    init(data: KidStatsData, atlas: Atlas, setup: StatsSetup, today: Int32,
         @ViewBuilder practice: () -> Suggestions, @ViewBuilder actions: () -> Actions) {
        self.data = data
        self.atlas = atlas
        self.today = today
        self.practice = practice()
        self.actions = actions()
        places = setup.places
        names = setup.names
        _place = State(initialValue: setup.opensOn)
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                map
                    .frame(width: wide ? proxy.size.width * 0.5 : nil,
                           height: wide ? nil : proxy.size.height * 0.4)
                list
            }
        }
        .onChange(of: Asked(place: place, window: window, today: today, data: data), initial: true) { _, asked in
            stats = asked.data.stats(in: asked.place, of: places, window: asked.window, today: asked.today)
        }
        .navigationDestination(item: $openCountry) { id in
            if let country = stats?.countries.first(where: { $0.countryId == id }) {
                CountryStatsView(country: country, names: names, window: window, today: today)
            }
        }
    }

    @ViewBuilder private var map: some View {
        if let stats {
            StatsMap(atlas: atlas, countries: stats.countries, view: view, window: window,
                     rect: places.mapRect(of: place)) { openCountry = $0 }
        } else {
            Color.clear
        }
    }

    private var list: some View {
        List {
            Section { filters }
            practice
            if let stats {
                SummarySection(place: place, stats: stats, window: window)
                LearningSections(learning: stats.learning, names: names, open: { openCountry = $0 })
                CountriesSection(countries: stats.countries, view: view, window: window, names: names,
                                 open: { openCountry = $0 })
                MixUpsSection(mixUps: stats.mixUps, names: names)
                FlagHelpSection(help: stats.flagHelp)
                DaysAndPointsSection(streak: data.streak(today: today),
                                     points: data.points(window: window, today: today), window: window)
            }
            actions
        }
        .accessibilityIdentifier("kidStats")
    }

    @ViewBuilder private var filters: some View {
        StatsPlaceMenu(places: places, place: $place)
        Picker("Time", selection: $window) {
            Text("All time").tag(StatsWindow.allTime)
            Text("Last 30 days").tag(StatsWindow.last30Days)
        }
        .pickerStyle(.segmented)
        Picker("Map shows", selection: $view) {
            ForEach(MasteryView.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// Everywhere, a continent, or one of the quiz editor's regions.
private struct StatsPlaceMenu: View {
    let places: StatsPlaces
    @Binding var place: StatsPlace

    var body: some View {
        Menu {
            Picker("Place", selection: $place) {
                Text(StatsPlace.everywhere.name).tag(StatsPlace.everywhere)
            }
            .pickerStyle(.inline)
            ForEach(places.continents, id: \.self) { continent in
                Menu(continent) { choices(on: continent) }
            }
        } label: {
            // The whole row opens it, not just the name.
            HStack(spacing: 6) {
                Text("Place").foregroundStyle(Color.primary)
                Spacer(minLength: 12)
                Text(place.name).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityIdentifier("statsPlace")
    }

    private func choices(on continent: String) -> some View {
        Picker(continent, selection: $place) {
            Text(StatsPlace.continent(continent).name).tag(StatsPlace.continent(continent))
            ForEach(places.regions(on: continent)) { region in
                Text(region.name).tag(StatsPlace.region(region.name))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

/// The place on the map, each country filled and badged by mastery, with a
/// key. The list says the same in words.
private struct StatsMap: View {
    let atlas: Atlas
    let countries: [CountryStats]
    let view: MasteryView
    let window: StatsWindow
    let rect: CGRect?
    let open: (String) -> Void

    @State private var camera = MapCamera()
    @State private var cardSide = false

    var body: some View {
        let index = Dictionary(atlas.countries.map { ($0.meta.id, $0.id) }, uniquingKeysWith: { a, _ in a })
        let shown = Dictionary(countries.compactMap { country in
            index[country.countryId].map { ($0, view.score(country).mastery) }
        }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            WorldMapView(
                atlas: atlas, camera: $camera, selection: .constant(nil), cardOnLeadingSide: $cardSide,
                // No river or mountain names: they'd crowd out the badges.
                labelMode: .quiz(targets: [], revealed: []),
                onPick: { country in if shown[country.id] != nil { open(country.meta.id) } },
                showsCountryNames: true,
                marks: shown.filter { $0.value != .notAsked }.mapValues { .mastery($0) },
                fit: MapFit(rect: rect ?? atlas.bounds),
                countryStates: shown.mapValues { KidStatsWords.mastery($0, window: window) },
                accessibilityHintText: "The list has the same results in words."
            )
            .clipped()
            MasteryKey(masteries: Mastery.inOrder.filter { $0 != .notAsked && shown.values.contains($0) }, window: window)
        }
    }
}

/// The map's key: only what's on it. A country not asked yet keeps its plain
/// land colour, so it has no mark to explain.
private struct MasteryKey: View {
    let masteries: [Mastery]
    let window: StatsWindow

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { labels(masteries[...]) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) { labels(masteries.prefix(2)) }
                HStack(spacing: 16) { labels(masteries.dropFirst(2)) }
            }
            VStack(alignment: .leading, spacing: 6) { labels(masteries[...]) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .font(.footnote.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(masteries.isEmpty ? nothingAsked : "Key: " + words.joined(separator: ", "))
    }

    private var words: [String] { masteries.map { KidStatsWords.mastery($0, window: window) } }
    private var nothingAsked: String { KidStatsWords.mastery(.notAsked, window: window) }

    @ViewBuilder private func labels(_ part: ArraySlice<Mastery>) -> some View {
        if masteries.isEmpty {
            Text(nothingAsked)
        } else {
            ForEach(part, id: \.self) { MasteryLabel(mastery: $0, window: window) }
        }
    }
}

struct MasteryLabel: View {
    let mastery: Mastery
    let window: StatsWindow

    var body: some View {
        Label {
            Text(KidStatsWords.mastery(mastery, window: window))
        } icon: {
            Image(systemName: mastery.symbol).foregroundStyle(mastery.fill)
        }
        .labelStyle(.titleAndIcon)
    }
}
