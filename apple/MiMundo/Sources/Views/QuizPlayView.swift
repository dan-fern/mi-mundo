import MiMundoCore
import SwiftData
import SwiftUI

/// Colours for quiz text and buttons, dark enough for white text and for
/// text on the light material (WCAG AA): plain `.orange` and `.green` aren't.
enum QuizColor {
    static let points = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 1.0, green: 0.72, blue: 0.35, alpha: 1)
            : UIColor(red: 0.70, green: 0.35, blue: 0.0, alpha: 1)
    })
    static let button = Color(red: 0.72, green: 0.36, blue: 0.0)
    static let right = Color(red: 0.08, green: 0.48, blue: 0.20)
    static let wrong = Color(red: 0.76, green: 0.18, blue: 0.14)
    static let coin = Color(red: 1.0, green: 0.79, blue: 0.16)
    static let coinRim = Color(red: 0.55, green: 0.36, blue: 0.0)
    static let cheerPanel = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.07, green: 0.30, blue: 0.14, alpha: 1)
            : UIColor(red: 0.83, green: 0.95, blue: 0.86, alpha: 1)
    })
    static let cheerText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.86, green: 1.0, blue: 0.89, alpha: 1)
            : UIColor(red: 0.03, green: 0.32, blue: 0.12, alpha: 1)
    })
}

/// Playing today's quiz (requirements §3.2): the map zooms to the quiz's
/// countries, the player taps them in any order and answers pick-from-four
/// questions about each. One try per question; the right answer is shown
/// either way. Kids and parents play the same screen.
struct QuizPlayView: View {
    let quiz: QuizSet
    let profile: Profile

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AtlasStore.self) private var atlasStore

    @State private var attempt: QuizAttempt?
    @State private var targets: [QuizTarget] = []
    @State private var nothingToAsk = false
    /// What has been answered: country → kind → the share of its points it
    /// earned, in percent (100 right, 75 or 50 for a nearly right drawing,
    /// 0 to learn). When trying the missed ones it starts with everything
    /// that isn't asked again, so the map and the end screen show the quiz
    /// as it now stands (§3.2).
    @State private var answered: [UInt32: [QuestionKind: Int]] = [:]
    /// Trying the missed ones: how the questions asked again stood before.
    @State private var stoodAt: [QuizQuestion: Int] = [:]
    /// Trying the missed ones: something came out better than before.
    @State private var gotBetter = false
    /// Something has been answered in this sitting itself.
    @State private var hasAnswered = false
    @State private var points = 0
    /// Help shown for each country's flag this sitting, so leaving the
    /// question and coming back doesn't forget it.
    @State private var flagHelp: [UInt32: FlagHelpShown] = [:]
    @State private var question: ActiveQuestion?
    /// After a wrong name or flag: the country that was picked, marked on the
    /// map until Next. If it's off screen or under the card, the map moves to
    /// show both countries, and back again on Next.
    @State private var wrongPick: UInt32?
    @State private var camera = MapCamera()
    @State private var fit: MapFit?
    /// The middle of the map for this quiz: 0 unless its edge would split it.
    @State private var quizMeridian: Double = 0
    @State private var cardOnLeadingSide = false
    /// Card frames by question, so an outgoing card can't leave its frame
    /// behind as the "keep labels away from here" rect.
    @State private var cardFrames: [String: CGRect] = [:]
    @State private var topBarBottom: CGFloat = 96
    @State private var viewSize: CGSize = .zero
    @State private var showingSummary = false
    /// The kid's first try next to the grown-ups' (§3.8); nil unless a
    /// grown-up played this run of the quiz, which is the usual case.
    @State private var versus: VersusQuiz?
    @State private var celebrated = false
    /// The end screen set aside to look at the results map (UX review D10).
    @State private var lookingAtMap = false
    /// The end screen has been read out once; coming back from the map
    /// doesn't read it again.
    @State private var summaryAnnounced = false
    @State private var confirmingStop = false
    @State private var saveFailed = false
    /// "Try the missed ones" was tapped too late: today's quiz has changed.
    @State private var cannotTryMissed = false
    /// The full-screen pad for drawing a flag freehand.
    @State private var drawingPad = false
    /// Once the player uses a read-aloud button, verdicts are read too.
    @State private var readingAloud = false
    @State private var speaker = CardSpeaker()
    /// The last right answer's cheer, so the next one is different.
    @State private var lastCheer: String?
    /// Nothing touched for a while with no question open: say what to do.
    @State private var remindingToTap = false
    /// Taps on the map, so one that picks nothing still isn't idling.
    @State private var mapTaps = 0
    @AccessibilityFocusState private var promptFocused: Bool

    struct FlagHelpShown: Equatable {
        var colours = false
        var outline = false
    }

    /// A question on screen: its buttons, and the pick once made.
    struct ActiveQuestion: Equatable {
        let target: UInt32
        let kind: QuestionKind
        /// The answer to show and store (for languages, the main one).
        let correct: String
        /// Every button that's right: just `correct`, except for languages.
        let right: Set<String>
        /// The languages on the country's card, for a language question.
        var languages: [String] = []
        let choices: [String]
        /// Which country each button stands for (stats: "confused with").
        let countryIDs: [String: String]
        /// Each answer's country name: flag answers are country codes.
        let names: [String: String]
        /// The same inside a sentence: "the Netherlands".
        let namesInSentence: [String: String]
        /// Each answer's flag picture, for flag questions.
        let flags: [String: String]
        /// The flag's outline (§3.3), if it has one: the drawing pad can
        /// lay it over the canvas as a tracing guide, and the grader skips
        /// its emblem.
        var outline: FlagOutlineSpec? = nil
        /// How a flag question is being answered: drawn, or (the help, half
        /// points) picked from four.
        var flagMode: FlagMode = .freehand
        /// The checked drawing, once drawn.
        var freehand: FreehandResult? = nil
        /// The kid asked to see the flag's colours on the drawing pad: a
        /// quarter of the points, however the question is then answered.
        var colourHint = false
        /// The kid had the tracing outline shown (parent stats, §5.2).
        var outlineShown = false
        let askedAt: Date
        /// The side its card opens on, kept with it so the card leaves the
        /// way it came even if the next card opens on the other side.
        let leading: Bool
        var picked: String?
        var earned = 0
        /// "Hooray!", for a right answer.
        var cheer = ""

        var key: String { "\(target)-\(kind.rawValue)" }

        var isFreehand: Bool { kind == .flag && flagMode == .freehand }
        /// Right, by the grader for a drawing, else by the button picked.
        var isRight: Bool { freehand?.grade.correct ?? picked.map(right.contains) ?? false }
        /// A drawing that earned part of the points (a mirror image, or the
        /// right colours), if this is one.
        var partialCredit: DrawCredit? {
            guard let credit = freehand?.grade.credit, credit == .mirrored || credit == .colours else { return nil }
            return credit
        }
        /// The share of the points earned, in percent (the Rust core's
        /// credit for a drawing).
        var creditPercent: Int {
            if isRight { return 100 }
            return partialCredit.map { Int(drawCreditPercent(credit: $0)) } ?? 0
        }
    }

    enum FlagMode: Equatable {
        case freehand, choices
    }

    var body: some View {
        ZStack {
            if let atlas = atlasStore.atlas {
                map(atlas)
            } else {
                ProgressView("Unrolling the map…").font(.title3)
            }

            VStack {
                topArea
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
                        topBarBottom = $0
                    }
                // Under the measured part: it comes and goes, and the map
                // mustn't move each time.
                if let whatToDo {
                    QuizPromptStrip(words: whatToDo) {
                        readingAloud = true
                        speaker.say([whatToDo])
                    }
                    .transition(.opacity)
                }
                Spacer()
            }
            .padding(20)

            if let question, let target = targets.first(where: { $0.id == question.target }) {
                HStack {
                    if !question.leading { Spacer() }
                    VStack {
                        Spacer(minLength: topBarBottom)
                        QuestionCard(
                            country: target.country, question: question,
                            isLastForCountry: pendingKinds(for: target).isEmpty,
                            showsFlag: !quiz.asksFlag, flagPoints: flagPoints(for: question), speaker: speaker, promptFocused: $promptFocused,
                            onSpeak: { readingAloud = true }, onPick: choose, onNext: next,
                            onUseChoices: useChoices, onStartDrawing: { drawingPad = true },
                            // Never taller than the space under the top bar: it scrolls instead.
                            maxHeight: max(240, viewSize.height - topBarBottom - 40)
                        )
                        .id(question.key)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            cardFrames[question.key] = frame
                        }
                        .transition(reduceMotion ? .opacity
                            : .move(edge: question.leading ? .leading : .trailing).combined(with: .opacity))
                    }
                    if question.leading { Spacer() }
                }
                .padding(.vertical, 20)
                .padding(.leading, question.leading ? 100 : 20)
                .padding(.trailing, 20)
                // A card still sized for portrait must not stretch the screen
                // as the iPad turns: the top bar would be pushed up, and the
                // room for the card measured from that, so it stayed too tall.
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .bottom)
            }

            if nothingToAsk {
                NothingToAsk { dismiss() }
            }

            if showingSummary {
                endOfQuiz
            }
        }
        .background(MapCanvas.space)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        .onAppear(perform: start)
        .onChange(of: atlasStore.atlas == nil) { _, _ in start() }
        .onDisappear { speaker.stop() }
        // Its own view, as it reads the camera: read here, this whole screen
        // would be redrawn on every frame of a map drag.
        .background { IdleTimer(running: canRemind, taps: mapTaps, camera: $camera, onIdle: remind) }
        .alert("That answer didn't save", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Please try it again.")
        }
        .alert(QuizSummaryWords.tooLate, isPresented: $cannotTryMissed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Go back to see today's quiz.")
        }
        .fullScreenCover(isPresented: $drawingPad) {
            if let asked = question, let target = targets.first(where: { $0.id == asked.target }) {
                FreehandPad(country: target.country, spec: asked.outline,
                            points: flagPoints(for: asked),
                            colourHint: Binding(get: { question?.colourHint ?? false },
                                                set: { shown in
                                                    if shown { helpShown(\.colours) }
                                                }),
                            outlineShown: Binding(get: { question?.outlineShown ?? false },
                                                  set: { shown in
                                                      if shown { helpShown(\.outline) }
                                                  }),
                            onCheck: drew,
                            onCancel: { drawingPad = false })
            }
        }
    }

    private func flagPoints(for asked: ActiveQuestion) -> FlagPoints {
        FlagPoints(base: quiz.basePoints(for: .flag), attempt: attempt?.number ?? 1, colourHint: asked.colourHint)
    }

    // MARK: What to do (UX review D1)

    /// The map is waiting for the kid to pick a country.
    private var waitingForAPick: Bool { attempt != nil && question == nil && remaining > 0 }

    /// The line under the top bar: how to start, or a reminder after a while.
    private var whatToDo: String? {
        guard waitingForAPick else { return nil }
        if remindingToTap { return QuizPrompts.reminder }
        return hasAnswered ? nil : QuizPrompts.start
    }

    /// Nothing is in the way of the reminder: only time is missing.
    private var canRemind: Bool {
        waitingForAPick && scenePhase == .active && !confirmingStop && !speaker.isSpeaking && !remindingToTap
    }

    private func remind() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { remindingToTap = true }
        // One voice at a time.
        if readingAloud, !UIAccessibility.isVoiceOverRunning {
            speaker.say([QuizPrompts.reminder])
            return
        }
        // Waits its turn: someone exploring by VoiceOver isn't idle.
        var words = AttributedString(QuizPrompts.reminder)
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }

    // MARK: Map

    private func map(_ atlas: Atlas) -> some View {
        let current = question.flatMap { q in targets.first { $0.id == q.target }?.country }
        let avoid = question.flatMap { cardFrames[$0.key] }.map { [$0] } ?? []
        return WorldMapView(
            atlas: atlas, camera: $camera, selection: .constant(current),
            cardOnLeadingSide: $cardOnLeadingSide,
            insets: MapInsets(top: topBarBottom + 8, avoid: avoid),
            labelMode: .quiz(targets: Set(targets.map(\.id)), revealed: revealed),
            onPick: { country in tapped(country) },
            namedCountries: named,
            marks: marks,
            fit: fit,
            mistake: mistake,
            quizTargets: Set(targets.filter { !isDone($0) }.map(\.id)),
            quizOrder: targets.map(\.id),
            quizHighlight: true,
            accessibilityHintText: "A quiz map. Use Find one for me to pick the next country, or tap a country with a blue line."
        )
        .ignoresSafeArea()
    }

    private var mistake: MapMistake? {
        guard let question, let wrongPick else { return nil }
        return MapMistake(asked: question.target, picked: wrongPick)
    }

    private var marks: [UInt32: QuizMark] {
        var marks: [UInt32: QuizMark] = [:]
        for target in targets {
            marks[target.id] = mark(for: target)
        }
        return marks
    }

    private func mark(for target: QuizTarget) -> QuizMark {
        guard isDone(target) else { return .todo }
        let credits: [Int] = Array((answered[target.id] ?? [:]).values)
        return .done(QuizResult(credits: credits))
    }

    /// Countries whose river, lake and landmark names may show: finished,
    /// and named correctly (or never asked for their name).
    private var revealed: Set<UInt32> {
        Set(targets.filter { isDone($0) && namedRight($0) }.map(\.id))
    }

    private func namedRight(_ target: QuizTarget) -> Bool {
        guard let credit = answered[target.id]?[.name] else { return true }
        return credit >= 100
    }

    /// Countries whose own name is drawn: once the name question is behind
    /// them (or straight away if the quiz doesn't ask for names), plus a
    /// wrongly picked country while its mistake is on screen.
    private var named: Set<UInt32> {
        var named = Set(targets.filter { !$0.kinds.contains(.name) || answered[$0.id]?[.name] != nil }.map(\.id))
        if let wrongPick { named.insert(wrongPick) }
        return named
    }

    // MARK: Top bar

    /// The top bar, and under it a key to the results once there are any.
    private var topArea: some View {
        VStack(spacing: 10) {
            topBar
            let results = QuizResult.present(in: marks)
            if !results.isEmpty {
                QuizResultLegend(results: results)
                    .transition(.opacity)
            }
        }
    }

    private var triesMissedOnes: Bool { attempt?.isMissedOnes == true }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                if remaining == 0 { dismiss() } else { confirmingStop = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.bold())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Stop the quiz")
            .confirmationDialog("Stop now?", isPresented: $confirmingStop, titleVisibility: .visible) {
                Button("Stop for now") { dismiss() }
            } message: {
                Text("Your answers are saved. You can finish later.")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(quiz.title).font(.title3.bold()).lineLimit(1)
                Text(remaining == 0 ? "All done!" : "^[\(remaining) country](inflect: true) left")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            Label(PointsStyle.thisQuiz(points, tryOnly: triesMissedOnes), systemImage: PointsStyle.earnedSymbol)
                .font(.title3.bold())
                .foregroundStyle(QuizColor.points)
                .lineLimit(1)
                .contentTransition(.numericText())
                .accessibilityLabel(PointsStyle.thisQuizSpoken(points, tryOnly: triesMissedOnes))

            Spacer(minLength: 8)

            if remaining > 0, question == nil {
                Button(action: findOne) {
                    Label("Find one for me", systemImage: "scope")
                        .font(.headline)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .overlay {
                    if remindingToTap {
                        Capsule().stroke(QuizColor.coin, lineWidth: 5).padding(-5)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityHint("Picks the next country to answer")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: State

    private func pendingKinds(for target: QuizTarget) -> [QuestionKind] {
        target.kinds.filter { answered[target.id]?[$0] == nil }
    }

    private func isDone(_ target: QuizTarget) -> Bool {
        pendingKinds(for: target).isEmpty
    }

    private var remaining: Int { targets.count { !isDone($0) } }
    private var totalQuestions: Int { targets.reduce(0) { $0 + $1.kinds.count } }
    /// Every question's credit as the quiz now stands, in percent.
    private var credits: [UInt32] {
        answered.values.flatMap(\.values).map { UInt32(clamping: $0) }
    }

    /// Something for "Try the missed ones" (`is_missed` in the Rust core).
    private var somethingMissed: Bool {
        credits.contains { (credit: UInt32) -> Bool in isMissed(creditPercent: credit) }
    }

    private func start() {
        guard attempt == nil, !nothingToAsk, let atlas = atlasStore.atlas else { return }
        targets = QuizTarget.all(for: quiz, in: atlas)
        guard !targets.isEmpty else {
            nothingToAsk = true // nothing is created, nothing is locked
            return
        }
        guard let attempt = QuizPlay.begin(quiz, targets: targets, for: profile, in: context) else {
            dismiss() // no longer today's quiz
            return
        }
        play(attempt)
    }

    /// Shows a sitting: what it asks, and what's already answered.
    private func play(_ attempt: QuizAttempt) {
        self.attempt = attempt
        if attempt.isMissedOnes { carryOver(to: attempt) }
        for target in targets {
            let id = target.country.meta.id
            let shown = FlagHelpShown(colours: attempt.coloursShownFor.contains(id),
                                      outline: attempt.outlineShownFor.contains(id))
            if shown != FlagHelpShown() { flagHelp[target.id] = shown }
        }
        // Carry on a sitting that was left part-way.
        let attemptID = attempt.id
        let earlier = (try? context.fetch(FetchDescriptor<QuizAnswer>(
            predicate: #Predicate { $0.attemptID == attemptID }))) ?? []
        let idOf = Dictionary(targets.map { ($0.country.meta.id, $0.id) }, uniquingKeysWith: { a, _ in a })
        let drawingCredit = QuizPlay.drawingCredits(for: earlier, in: context)
        for answer in earlier {
            guard let id = idOf[answer.countryID], let kind = answer.kind else { continue }
            points += answer.pointsAwarded
            // A parent may have taken the question out since.
            guard let target = targets.first(where: { $0.id == id }), target.kinds.contains(kind) else { continue }
            settle(id, answer.question, kind, credit: QuizPlay.credit(of: answer, drawn: drawingCredit))
        }
        fit = wholeQuiz() ?? fit
        if remaining == 0 { finish() }
    }

    /// Trying the missed ones: the rest of the quiz is already done, at the
    /// result it stands at.
    private func carryOver(to attempt: QuizAttempt) {
        let standing = QuizPlay.standing(of: targets, after: QuizPlay.earlierSittings(before: attempt, in: context),
                                         in: context)
        let asked = Set(attempt.askedQuestions)
        for target in targets {
            for kind in target.kinds {
                let question = target.question(kind)
                if asked.contains(question.name) {
                    stoodAt[question] = standing[question]
                } else {
                    answered[target.id, default: [:]][kind] = standing[question] ?? 0
                }
            }
        }
    }

    /// An answer in this sitting: the question now stands at it, or at what
    /// it was before if that's better (`standing_credit` in the Rust core).
    private func settle(_ target: UInt32, _ question: QuizQuestion, _ kind: QuestionKind, credit: Int) {
        let before = stoodAt[question].map { UInt32(clamping: $0) }
        let stands = standingCredit(before: before, now: UInt32(clamping: credit))
        if stands > before ?? 0 { gotBetter = true }
        answered[target, default: [:]][kind] = Int(stands)
        hasAnswered = true
    }

    /// From the end screen: a new sitting of only what isn't right yet.
    private func tryMissedOnes() {
        guard showingSummary, let finished = attempt else { return }
        QuizPlay.finish(finished, in: context) // in case that didn't save
        // Before anything is cleared: after 11 pm there may be another quiz.
        guard let next = QuizPlay.begin(quiz, targets: targets, for: profile, missedOnes: true,
                                        ofRun: finished.run, in: context) else {
            cannotTryMissed = true
            return
        }
        speaker.stop()
        (answered, stoodAt, flagHelp) = ([:], [:], [:])
        (points, hasAnswered, gotBetter) = (0, false, false)
        (versus, celebrated, summaryAnnounced) = (nil, false, false)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            showingSummary = false
            play(next)
        }
        sayMissedOnesStart()
    }

    /// The end screen has gone and the map is back: say what's next.
    private func sayMissedOnesStart() {
        guard waitingForAPick else { return }
        AccessibilityNotification.ScreenChanged().post()
        // One voice at a time.
        if UIAccessibility.isVoiceOverRunning {
            let countries = remaining == 1 ? "1 country" : "\(remaining) countries"
            AccessibilityNotification.Announcement("\(countries) to try again. \(QuizPrompts.start).").post()
        } else if readingAloud {
            speaker.say([QuizPrompts.start])
        }
    }

    /// Box around some countries' main landmasses (France without French
    /// Guiana and Réunion, Russia without the far side of the ±180° line).
    private static func bounds(of countries: [AtlasCountry]) -> CGRect? {
        countries.map(\.mainBounds).reduce(nil) { $0?.union($1) ?? $1 }
    }

    /// Where to look to see the whole quiz. Usually on the usual map; the
    /// core's `quiz_spin` turns it when its edge would split the countries.
    private func wholeQuiz(token: Int = 0) -> MapFit? {
        let countries = targets.map(\.country)
        if let spin = atlasStore.atlas?.world.quizSpin(countries: countries.map(\.id)) {
            quizMeridian = spin.meridian
            return MapFit(rect: CGRect(spin.rect), meridian: spin.meridian, token: token)
        }
        return Self.bounds(of: countries).map { MapFit(rect: $0, token: token) }
    }

    private func tapped(_ country: AtlasCountry) {
        mapTaps += 1
        // A question waiting for an answer can be swapped for another
        // country; one showing its result is finished with "Next" first.
        if let question, question.picked != nil { return }
        guard let target = targets.first(where: { $0.id == country.id }), !isDone(target) else { return }
        ask(target)
    }

    private func ask(_ target: QuizTarget) {
        guard let atlas = atlasStore.atlas, let attempt,
              let kind = pendingKinds(for: target).first else { return }
        speaker.stop()
        remindingToTap = false
        // Same seed every time this question comes up in this sitting, so
        // leaving and coming back can't re-roll the wrong answers: one goes
        // only when its own country has been answered.
        let seed = QuestionSeed.make(attempt: attempt.id, country: target.country.meta.id, kind: kind)
        let answeredIDs = Set(targets.filter { answered[$0.id]?[.name] != nil }.map(\.id))
        let made = atlas.choices(for: kind, about: target.country, excluding: answeredIDs, seed: seed)
        var asked = ActiveQuestion(target: target.id, kind: kind, correct: made.correct, right: made.right,
                                   choices: made.all,
                                   countryIDs: made.countries.mapValues(\.meta.id),
                                   names: made.countries.mapValues(\.name),
                                   namesInSentence: made.countries.mapValues(\.nameInSentence),
                                   flags: made.countries.compactMapValues(\.flagAsset), askedAt: .now,
                                   leading: cardOnLeadingSide)
        if kind == .language { asked.languages = target.country.facts?.languages ?? [] }
        if kind == .flag {
            asked.outline = FlagOutlines.spec(for: target.country)
            asked.colourHint = flagHelp[target.id]?.colours ?? false
            asked.outlineShown = flagHelp[target.id]?.outline ?? false
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { question = asked }
        promptFocused = true
    }

    /// The drawing pad showed the flag's colours or its outline.
    private func helpShown(_ help: WritableKeyPath<FlagHelpShown, Bool>) {
        guard var asked = question, asked.picked == nil, let attempt,
              let target = targets.first(where: { $0.id == asked.target }) else { return }
        // Saved now, not with the answer: stopping first mustn't undo it.
        // Colours that couldn't be saved stay hidden, or coming back would
        // offer full points again; the outline costs nothing.
        let saved = QuizPlay.helpShown(help == \.colours ? \.coloursShownFor : \.outlineShownFor,
                                       for: target.country.meta.id, attempt: attempt, in: context)
        guard saved || help == \.outline else { return }
        var shown = flagHelp[asked.target] ?? FlagHelpShown()
        shown[keyPath: help] = true
        flagHelp[asked.target] = shown
        asked.colourHint = shown.colours
        asked.outlineShown = shown.outline
        question = asked
    }

    /// Help: the same question, picked from four (half points).
    private func useChoices() { setFlagMode(.choices) }

    private func setFlagMode(_ mode: QuizPlayView.FlagMode) {
        guard var asked = question, asked.picked == nil else { return }
        asked.flagMode = mode
        withAnimation(reduceMotion ? nil : .snappy) { question = asked }
    }

    /// A checked drawing: recorded with its grade (full points if right,
    /// part of them for a mirror image or the right colours).
    /// The pad closes only once it's saved; if saving fails it stays open
    /// with the drawing, so nothing has to be drawn again.
    private func drew(_ result: FreehandResult) -> Bool {
        let saved = choose("freehand:\(result.grade.scorePercent)%", freehand: result, correctAnswer: "freehand")
        if saved { drawingPad = false }
        return saved
    }

    private func choose(_ choice: String) {
        choose(choice, freehand: nil, correctAnswer: nil)
    }

    /// Records the answer; false if it couldn't be saved.
    @discardableResult
    private func choose(_ choice: String, freehand: FreehandResult?, correctAnswer: String?) -> Bool {
        guard var asked = question, asked.picked == nil, let attempt, let atlas = atlasStore.atlas,
              let target = targets.first(where: { $0.id == asked.target }) else { return false }
        speaker.stop()
        let drawn = freehand != nil
        let chosenCountry = !drawn
            ? asked.countryIDs[choice].flatMap { id in atlas.countries.first { $0.meta.id == id } }
            : nil
        // Word buttons (name, capital, language) earn full points; a flag
        // picked from four is the half-points help (§3.3).
        let multipleChoice = asked.kind == .flag && !drawn
        guard let saved = QuizPlay.record(choice, correctAnswer: correctAnswer ?? asked.correct, kind: asked.kind,
                                          country: target.country, chosenCountry: chosenCountry,
                                          choices: drawn ? [] : asked.choices,
                                          right: drawn ? nil : asked.right,
                                          multipleChoice: multipleChoice,
                                          isCorrect: freehand?.grade.correct,
                                          creditPercent: freehand.map { Int(drawCreditPercent(credit: $0.grade.credit)) },
                                          colourHint: asked.colourHint, outlineShown: asked.outlineShown,
                                          drawing: freehand.map { (FlagDrawingContent.freehand($0.sketch), Int($0.grade.scorePercent)) },
                                          quiz: quiz, attempt: attempt,
                                          askedAt: asked.askedAt, in: context) else {
            // Nothing changes: the question can be answered again. (A drawing
            // stays on its pad, which says so itself.)
            if freehand == nil { saveFailed = true }
            return false
        }
        asked.picked = choice
        asked.freehand = freehand
        asked.earned = saved.pointsAwarded
        let right = asked.isRight
        if right {
            asked.cheer = Cheer.next(after: lastCheer)
            lastCheer = asked.cheer
        }
        withAnimation(reduceMotion ? nil : .snappy) {
            question = asked
            settle(target.id, target.question(asked.kind), asked.kind, credit: asked.creditPercent)
            points += asked.earned
            // Show where the wrong pick is: the country tapped by name, or
            // the country whose flag was picked.
            if !right, asked.kind != .capital, let chosenCountry, chosenCountry.id != target.id {
                wrongPick = chosenCountry.id
            }
        }
        let verdict = QuestionCard.verdictText(asked, country: target.country)
        if readingAloud { speaker.say([verdict]) }
        AccessibilityNotification.Announcement(verdict).post()
        return true
    }

    private func next() {
        // Only from an answered question: a second tap on Next while the
        // card changes must not draw a new question.
        guard let asked = question, asked.picked != nil,
              let target = targets.first(where: { $0.id == asked.target }) else { return }
        speaker.stop()
        wrongPick = nil
        if !isDone(target) {
            ask(target) // its next question
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { question = nil }
        if remaining == 0 { finish() }
    }

    /// The end screen, or the results map with a way back to it.
    @ViewBuilder
    private var endOfQuiz: some View {
        if lookingAtMap {
            ResultsMapBar(onBack: { setLookingAtMap(false) }, onDone: { dismiss() })
                .transition(.opacity)
        } else if let attempt {
            Color.black.opacity(0.35).ignoresSafeArea()
            summary(attemptNumber: attempt.number)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        }
    }

    private func summary(attemptNumber: Int) -> some View {
        let stars = creditStars(creditPercents: credits, total: UInt32(clamping: totalQuestions))
        return QuizSummary(quizTitle: quiz.title, attemptNumber: attemptNumber,
                    stars: Int(stars),
                    tally: resultTally(creditPercents: credits),
                    countries: targets.count, points: points,
                    noneBetter: triesMissedOnes && !gotBetter, versus: versus,
                    isGrownUp: profile.isParent, celebrate: !celebrated,
                    onCelebrated: { celebrated = true }, speaker: speaker,
                    readAloud: readingAloud, announce: !summaryAnnounced,
                    onAnnounced: { summaryAnnounced = true },
                    onTryMissed: somethingMissed ? { tryMissedOnes() } : nil,
                    onSeeMap: { setLookingAtMap(true) },
                    onDone: { dismiss() })
    }

    private func setLookingAtMap(_ on: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { lookingAtMap = on }
    }

    private func finish() {
        if let attempt {
            QuizPlay.finish(attempt, in: context)
            versus = Versus.endScreen(for: attempt, in: context)
        }
        fit = wholeQuiz(token: (fit?.token ?? 0) + 1) ?? fit
        withAnimation(reduceMotion ? nil : .spring(duration: 0.4)) { showingSummary = true }
    }

    /// Jumps to a country still to do: the one nearest the middle of the
    /// view. Tiny islands and city states are hard to find and to tap. The
    /// card then opens on the side away from where the country lands.
    private func findOne() {
        guard let atlas = atlasStore.atlas else { return }
        let pending = targets.filter { !isDone($0) }
        let center = camera.center
        let shown = atlas.spun(to: camera.meridian)
        let distance = { (t: QuizTarget) -> CGFloat in
            let box = shown.countries[Int(t.id)].mainBounds
            return hypot(box.midX - center.x, box.midY - center.y)
        }
        guard let nearest = pending.min(by: { distance($0) < distance($1) }) else { return }
        let bounds = atlas.spun(to: quizMeridian).countries[Int(nearest.id)].mainBounds
        // Room around it to see its neighbours: a big country fills most
        // of the view, a tiny one sits in a small region around it.
        let side = max(max(bounds.width, bounds.height) * 1.6, 0.35)
        let rect = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        if viewSize != .zero {
            let layout = MapLayout(atlas: atlas, size: viewSize, insets: MapInsets(top: topBarBottom + 8))
            let landed = CGPoint(x: bounds.midX, y: bounds.midY)
                .applying(layout.mapToScreen(layout.camera(fitting: rect)))
            cardOnLeadingSide = landed.x > viewSize.width / 2
        }
        fit = MapFit(rect: rect, meridian: quizMeridian, token: (fit?.token ?? 0) + 1)
        ask(nearest)
    }
}

/// One question: what's asked, four big answers (each can be read aloud),
/// then the verdict and a Next button.
struct QuestionCard: View {
    let country: AtlasCountry
    let question: QuizPlayView.ActiveQuestion
    let isLastForCountry: Bool
    /// The flag gives the answer away once flag questions exist (§3.3).
    let showsFlag: Bool
    let flagPoints: FlagPoints
    let speaker: CardSpeaker
    var promptFocused: AccessibilityFocusState<Bool>.Binding
    let onSpeak: () -> Void
    let onPick: (String) -> Void
    let onNext: () -> Void
    let onUseChoices: () -> Void
    let onStartDrawing: () -> Void
    /// The most height the card may take; taller content scrolls, above the button.
    let maxHeight: CGFloat

    @State private var contentHeight: CGFloat = 0
    /// The question and answers alone, and the tallest verdict they can get.
    @State private var askingHeight: CGFloat = 0
    @State private var verdictHeight: CGFloat = 0
    @State private var buttonHeight: CGFloat = 0
    @State private var moreBelow = false
    @AccessibilityFocusState private var verdictFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Tapping an answer only selects it; "Check my answer" sends it, so a
    /// stray tap can't answer (beta feedback). Reset with each question (the
    /// card is rebuilt per question).
    @State private var selected: String?

    private var prompt: String {
        switch question.kind {
        case .name: "Which country is this?"
        case .capital: "What is the capital of \(country.nameInSentence)?"
        case .language: "Which language do lots of people speak in \(country.nameInSentence)?"
        case .flag: question.flagMode == .choices
            ? "Which flag belongs to \(country.nameInSentence)?" : "Draw the flag of \(country.nameInSentence)!"
        }
    }

    /// What the verdict says (and is read aloud), right or not.
    static func verdictText(_ question: QuizPlayView.ActiveQuestion, country: AtlasCountry) -> String {
        if question.isRight {
            let points = question.earned == 1 ? "1 point." : "\(question.earned) points."
            return [question.cheer, Cheer.fact(question, country: country), question.earned > 0 ? points : ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        // No "+0" on a just-for-fun attempt.
        let earned = question.earned > 0 ? " +\(question.earned)." : ""
        switch question.partialCredit {
        case .mirrored:
            return "So close: it's a mirror image!\(earned) Here's the flag of \(country.nameInSentence)."
        case .colours:
            return "All the right colours!\(earned) Here's how they go on the flag of \(country.nameInSentence)."
        default:
            return missed(question, country: country)
        }
    }

    /// "Lots of people speak Arabic and French there."
    nonisolated static func spokenThere(_ question: QuizPlayView.ActiveQuestion) -> String {
        "Lots of people speak \(ListFormatter.localizedString(byJoining: question.languages)) there."
    }

    /// What a wrong answer hears: the right answer, in words.
    static func missed(_ question: QuizPlayView.ActiveQuestion, country: AtlasCountry) -> String {
        if let freehand = question.freehand {
            let missing = freehand.grade.missingColours.map(FlagPaint.spoken)
            return missing.isEmpty
                ? "Good try! Some parts are different. Here's the flag of \(country.nameInSentence)."
                : "Good try! It needs \(ListFormatter.localizedString(byJoining: missing)) too. Here's the flag of \(country.nameInSentence)."
        }
        if question.kind == .language { return "Good try! \(spokenThere(question))" }
        if question.kind == .name { return "Good try! It's \(country.nameInSentence)".endingInFullStop }
        guard question.kind == .flag else { return "Good try! It's \(question.correct)".endingInFullStop }
        let picked = question.picked.flatMap { question.namesInSentence[$0] }
        return picked.map { "Good try! That's the flag of \($0)." } ?? "Good try!"
    }

    /// Flags are read out by number: their names would give the answer.
    private var spokenChoices: [String] {
        question.kind == .flag ? [] : question.choices.map(\.endingInFullStop)
    }

    private var asksForAPick: Bool { question.picked == nil && !question.isFreehand }

    /// The verdict's id, to scroll to it.
    private static let verdictID = "verdict"

    /// The content doesn't fit above the button, so it scrolls.
    private var scrolls: Bool { contentHeight + buttonHeight > maxHeight }

    /// When to move down to the verdict: as it comes in, and when the room
    /// for the card changes under it (the iPad turned).
    private struct VerdictMove: Equatable {
        let picked: String?
        let maxHeight: CGFloat
    }

    var body: some View {
        // The buttons are under the scrolling part, not in it: at large text
        // they were below the fold, and a kid couldn't know they were there.
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    content
                        .padding([.horizontal, .top], 24)
                        .padding(.bottom, 8)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Bool.self) { scroll in
                    // Not for the last few points, which are only padding.
                    scroll.contentSize.height - scroll.visibleRect.maxY > 9
                } action: { _, more in
                    moreBelow = more
                }
                // Fades out, with an arrow, while there is more below: or the
                // card would look complete with some answers out of sight.
                .mask {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: moreBelow ? 48 : 0)
                    }
                }
                .overlay(alignment: .bottom) {
                    if moreBelow {
                        Image(systemName: "chevron.compact.down")
                            .font(.largeTitle.bold())
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // The verdict comes in under the answers: if it doesn't fit,
                // move down to it, or "Next" would skip past it unseen.
                .task(id: VerdictMove(picked: question.picked, maxHeight: maxHeight)) {
                    guard question.picked != nil else { return }
                    // Once the card has stopped growing (`.snappy`, half a
                    // second): before that the scroll stops short.
                    try? await Task.sleep(for: .milliseconds(550))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .snappy) {
                        scroller.scrollTo(Self.verdictID, anchor: .bottom)
                    }
                }
            }
            buttons
                // Their words wrap rather than being cut short.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .padding([.horizontal, .bottom], 24)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonHeight = $0 }
        }
        // As tall as its content, up to the space there is; then the part
        // above the button scrolls. The limit is on the whole card: too tall
        // even for a moment, it would push the quiz's top bar up.
        .frame(height: min(contentHeight + buttonHeight, maxHeight))
        .frame(maxWidth: 420)
        .onChange(of: question.picked) { _, picked in
            // The confirm button just went away: take VoiceOver to the verdict.
            if picked != nil { verdictFocused = true }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 28))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// Between the parts of the card, and around them.
    private static let gap: CGFloat = 16
    private static let padding: CGFloat = 24 + 8

    /// Room for the verdict is kept free from the start, so answering doesn't
    /// move anything (UX review D4). Not when that would make the card
    /// scroll (large text), nor for a drawing, whose card changes anyway.
    private var keepsRoomForVerdict: Bool {
        let whole: CGFloat = askingHeight + Self.gap + verdictHeight + Self.padding + buttonHeight
        return !question.isFreehand && verdictHeight > 0 && whole <= maxHeight
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            asking
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { askingHeight = $0 }
            if question.picked != nil {
                VStack(alignment: .leading, spacing: 12) {
                    VerdictPanel(question: question, country: country)
                        .frame(minHeight: keepsRoomForVerdict ? verdictHeight : nil, alignment: .top)
                        .accessibilityFocused($verdictFocused)
                    // The real flag is further up, out of sight once the card
                    // has moved down to the verdict.
                    if scrolls, question.kind == .flag, !question.isRight { rightFlag }
                }
                .id(Self.verdictID)
            } else if keepsRoomForVerdict {
                Color.clear.frame(height: verdictHeight)
            }
        }
        .background(alignment: .top) { verdictRuler }
    }

    /// Both verdicts this question can get, laid out but never shown, to
    /// measure the taller one.
    private var verdictRuler: some View {
        ZStack(alignment: .top) {
            ForEach(Self.possibleVerdicts(question), id: \.picked) { answered in
                VerdictPanel(question: answered, country: country, celebrates: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { verdictHeight = $0 }
    }

    /// The question answered right, and answered wrong with the longest name.
    static func possibleVerdicts(_ question: QuizPlayView.ActiveQuestion) -> [QuizPlayView.ActiveQuestion] {
        guard !question.isFreehand else { return [] }
        let wrong = question.choices.filter { !question.right.contains($0) }
            .max { (question.namesInSentence[$0] ?? $0).count < (question.namesInSentence[$1] ?? $1).count }
        return [question.correct, wrong].compactMap { $0 }.map { pick in
            var answered = question
            answered.picked = pick
            answered.cheer = Cheer.longest
            answered.earned = question.right.contains(pick) ? 100 : 0
            return answered
        }
    }

    private var asking: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            // Side by side, large text would leave the words a narrow column.
            if typeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 12) { promptAids }
                promptText
            } else {
                HStack(alignment: .top, spacing: 12) {
                    promptAids
                    promptText
                    Spacer(minLength: 0)
                }
            }

            if question.isFreehand {
                // Drawn: the drawing beside the real flag.
                if question.freehand != nil { freehandPanel }
            } else if question.kind == .flag {
                flagGrid
            } else {
                wordChoices
            }
        }
    }

    private var freehandPanel: some View {
        FreehandPanel(country: country, result: question.freehand, points: flagPoints,
                      onStart: onStartDrawing, onUseChoices: onUseChoices)
    }

    /// The flag that was asked for, small, to go with the verdict.
    @ViewBuilder
    private var rightFlag: some View {
        if let flag = country.flagAsset {
            HStack(spacing: 12) {
                Image(flag)
                    .resizable()
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .frame(width: 96)
                    .clipShape(.rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.3)))
                Text(country.name)
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("The right flag, \(country.nameInSentence)")
        }
    }

    /// The card's bottom button: check the answer, then go on. A flag still
    /// to draw has two: draw it, or pick it from four.
    @ViewBuilder
    private var buttons: some View {
        if question.isFreehand, question.picked == nil {
            freehandPanel
        } else if asksForAPick {
            Button {
                if let selected { onPick(selected) }
            } label: {
                buttonLabel(selected == nil ? "Pick an answer" : "Check my answer")
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 16))
            .disabled(selected == nil)
        } else {
            Button(action: onNext) {
                buttonLabel(isLastForCountry ? "Done" : "Next question")
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 16))
        }
    }

    private func buttonLabel(_ words: String) -> some View {
        Text(words)
            .font(.title3.bold())
            .frame(maxWidth: .infinity, minHeight: 52)
    }

    /// Read-aloud, and the country's flag where it gives nothing away.
    @ViewBuilder
    private var promptAids: some View {
        SpeakButton(label: "Read the question") {
            onSpeak()
            speaker.say([prompt] + spokenChoices)
        }
        // These questions name the country, so its flag is no clue.
        if showsFlag, question.kind == .capital || question.kind == .language,
           let flag = country.flagAsset {
            Image(flag)
                .resizable()
                .aspectRatio(4 / 3, contentMode: .fit)
                .frame(width: 72)
                .clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.15)))
                .accessibilityHidden(true)
        }
    }

    private var promptText: some View {
        Text(prompt)
            .font(.title2.bold())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(promptFocused)
    }

    /// Four flags, two by two. Once answered, each shows whose it is.
    private var flagGrid: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: question.choices.count, by: 2)), id: \.self) { row in
                GridRow {
                    ForEach(question.choices[row..<min(row + 2, question.choices.count)], id: \.self) { choice in
                        let number = (question.choices.firstIndex(of: choice) ?? 0) + 1
                        Button {
                            selected = choice
                        } label: {
                            FlagChoice(asset: question.flags[choice], number: number,
                                       name: question.names[choice] ?? "", state: state(of: choice))
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(question.picked == nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var wordChoices: some View {
        ForEach(question.choices, id: \.self) { choice in
            // The speaker sits on the leading side, well away from
            // the answer, so reaching for it can't pick an answer.
            HStack(spacing: 22) {
                SpeakButton(label: "Read \(choice)") {
                    onSpeak()
                    speaker.say([choice])
                }
                Button {
                    selected = choice
                } label: {
                    ChoiceLabel(text: choice, state: state(of: choice),
                                oneOfSeveral: question.right.count > 1, isPick: choice == question.picked)
                }
                .buttonStyle(.plain)
                // Not .disabled: that would grey out the green and
                // red verdict colours.
                .allowsHitTesting(question.picked == nil)
            }
        }
    }

    private func state(of choice: String) -> ChoiceLabel.State {
        guard let picked = question.picked else { return choice == selected ? .selected : .open }
        if question.right.contains(choice) { return .right }
        return choice == picked ? .wrong : .faded
    }
}

/// One flag answer. Before answering, selected or not, it's just the flag
/// (its name would give it away); after, the right one turns green, a wrong pick red, and
/// each says whose flag it is.
private struct FlagChoice: View {
    let asset: String?
    let number: Int
    let name: String
    let state: ChoiceLabel.State
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let asset {
                    Image(asset)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.black.opacity(0.2)))
                } else {
                    Image(systemName: "flag").font(.largeTitle)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90, maxHeight: 90)
            // Only once answered: a selected flag's name would give it away.
            // Room for two lines is there from the start (the same for every
            // flag, so it gives nothing away), and the card doesn't grow.
            let answered = state == .right || state == .wrong || state == .faded
            if answered || !typeSize.isAccessibilitySize {
                Text(answered ? name : " ")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 2, reservesSpace: !typeSize.isAccessibilitySize)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .foregroundStyle(state == .right || state == .wrong ? Color.white : Color.primary)
        .background(background, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor, lineWidth: state == .selected ? 4 : 0))
        .overlay(alignment: .topTrailing) {
            switch state {
            case .right: badge("checkmark")
            case .wrong: badge("xmark")
            default: EmptyView()
            }
        }
        .opacity(state == .faded ? 0.45 : 1)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(state == .selected ? .isSelected : [])
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.headline.bold())
            .padding(6)
            .background(background, in: .circle)
            .offset(x: 6, y: -6)
    }

    private var background: Color {
        switch state {
        case .open, .faded: Color(uiColor: .secondarySystemBackground)
        case .selected: Color.accentColor.opacity(0.18)
        case .right: QuizColor.right
        case .wrong: QuizColor.wrong
        }
    }

    private var accessibilityText: String {
        switch state {
        case .open: "Flag \(number)"
        case .selected: "Flag \(number)" // the .isSelected trait says "selected"
        case .right: "Flag \(number), \(name), the right answer"
        case .wrong: "Flag \(number), \(name), not right"
        case .faded: "Flag \(number), \(name)"
        }
    }
}

private struct ChoiceLabel: View {
    enum State { case open, selected, right, wrong, faded }

    let text: String
    let state: State
    /// Another button is right too, so VoiceOver says "a", not "the".
    let oneOfSeveral: Bool
    /// The one that was picked, once answered.
    let isPick: Bool

    var body: some View {
        HStack {
            Text(text)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.leading)
                // One long word ("Luxembourgish") shrinks instead of breaking.
                .lineLimit(text.contains(" ") ? nil : 1)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            switch state {
            case .right: Image(systemName: "checkmark").font(.title3.bold())
            case .wrong: Image(systemName: "xmark").font(.title3.bold())
            default: EmptyView()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .foregroundStyle(state == .right || state == .wrong ? Color.white : Color.primary)
        .background(background, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor, lineWidth: state == .selected ? 4 : 0))
        // Two can be green: a ring inside shows which one was picked.
        .overlay {
            if state == .right, oneOfSeveral, isPick {
                RoundedRectangle(cornerRadius: 12).stroke(.white, lineWidth: 3).padding(4)
            }
        }
        .opacity(state == .faded ? 0.45 : 1)
        .contentShape(.rect)
        // One element: otherwise the text and the mark each take the label
        // and VoiceOver reads it twice.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(state == .selected ? .isSelected : [])
    }

    private var background: Color {
        switch state {
        case .open, .faded: Color(uiColor: .secondarySystemBackground)
        case .selected: Color.accentColor.opacity(0.18)
        case .right: QuizColor.right
        case .wrong: QuizColor.wrong
        }
    }

    private var accessibilityText: String {
        switch state {
        case .right where oneOfSeveral: "\(text), \(isPick ? "your pick, " : "")a right answer"
        case .right: "\(text), the right answer"
        case .wrong: "\(text), not right"
        default: text
        }
    }
}

/// A small "read this aloud" button for kids who can't read yet.
struct SpeakButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.title3)
                .frame(width: 48, height: 48)
                .background(Color.accentColor.opacity(0.15), in: .circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel(label)
    }
}

/// Shown instead of a quiz that has no questions it can ask (only capital
/// questions about places without a capital, say). Nothing is saved.
private struct NothingToAsk: View {
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "questionmark.folder").font(.system(size: 48))
            Text("This quiz has no questions yet").font(.title2.bold())
            Text("Ask a grown-up to check today's quiz.")
                .font(.headline).foregroundStyle(.secondary)
            Button("OK", action: onDone)
                .buttonStyle(.borderedProminent)
                .font(.title3.bold())
        }
        .padding(32)
        .background(.regularMaterial, in: .rect(cornerRadius: 32))
    }
}

/// The end of a sitting: stars, how the answers went, points earned, and
/// something kind to say even when most answers were wrong.
private struct QuizSummary: View {
    let quizTitle: String
    let attemptNumber: Int
    /// Out of 3, for the whole quiz as it now stands (`credit_stars` in Rust).
    let stars: Int
    /// How the answers went, for the whole quiz too: right, so close, to learn (UX review D10).
    let tally: ResultTally
    let countries: Int
    let points: Int
    /// A try of the missed ones that left every one as it was.
    let noneBetter: Bool
    /// Kid vs. grown-ups (§3.8), only when a grown-up played this quiz.
    let versus: VersusQuiz?
    /// A grown-up's own sitting: says it's only for comparing instead of
    /// what the points were worth.
    let isGrownUp: Bool
    /// Beating a grown-up gets its star burst once, not again after "See my map".
    let celebrate: Bool
    let onCelebrated: () -> Void
    let speaker: CardSpeaker
    let readAloud: Bool
    let announce: Bool
    let onAnnounced: () -> Void
    /// Nil when everything is right.
    let onTryMissed: (() -> Void)?
    let onSeeMap: () -> Void
    let onDone: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var cheer: String {
        // The stars are the whole quiz's, so "Great job!" could be for
        // answers from an earlier try.
        if noneBetter { return QuizSummaryWords.stillTricky }
        return switch stars {
        case 3: "Amazing!"
        case 2: "Great job!"
        case 1: "Nice work! You're learning."
        default: "Good try! You visited \(countries) places today."
        }
    }

    var body: some View {
        // The results scroll only when they don't fit (large text, kid vs.
        // grown-ups on an iPad mini in landscape); the buttons stay in view.
        VStack(spacing: 18) {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
            buttons
                .padding([.horizontal, .bottom], 32)
        }
        // Wider for large text, so the buttons take fewer lines and leave
        // room for the results above them.
        .frame(maxWidth: typeSize.isAccessibilitySize ? 640 : 440)
        .background(.regularMaterial, in: .rect(cornerRadius: 32))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.vertical, 12)
        .onAppear {
            guard announce else { return }
            let starWords = BoardWords.starsSpoken(UInt32(clamping: stars)) + "."
            let words = [cheer] + (stars > 0 ? [starWords] : [])
                + [QuizSummaryWords.tally(tally) + ".", "\(points) points.", worthNote]
            // VoiceOver hears the percentages; the read-aloud doesn't. The
            // read-aloud says what the orange button is, for a kid who can't read it.
            let grownUps = versus.map { VersusWords.spoken($0, percent: false) } ?? []
            let button = onTryMissed == nil ? [] : [QuizSummaryWords.tryMissedSpoken]
            if readAloud { speaker.say(words + grownUps + button) }
            let announced = words + (versus.map { VersusWords.spoken($0) } ?? [])
            AccessibilityNotification.Announcement(announced.joined(separator: " ")).post()
            onAnnounced()
        }
    }

    /// What the try was worth; a grown-up's points are only for comparing.
    private var worthNote: String {
        isGrownUp ? VersusWords.grownUpNote(forAttempt: attemptNumber) : QuizWorth.note(forAttempt: attemptNumber)
    }

    private var content: some View {
        VStack(spacing: 18) {
            Text(quizTitle).font(.title2.bold()).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: i < stars ? "star.fill" : "star")
                        .font(.system(size: 54))
                        .foregroundStyle(i < stars ? Color.yellow : Color.gray.opacity(0.4))
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(stars) of 3 stars")
            Text(cheer).font(.title2.bold()).multilineTextAlignment(.center)
            Text(QuizSummaryWords.tally(tally))
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Label(PointsStyle.earned(points), systemImage: PointsStyle.earnedSymbol)
                .font(.title2.bold())
                .foregroundStyle(QuizColor.points)
            // The words under them say the same.
            if !isGrownUp { WorthCoins(attempt: attemptNumber).font(.title2).accessibilityHidden(true) }
            Text(worthNote)
                .font(.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let versus {
                VersusEndBlock(quiz: versus, celebrate: celebrate, onCelebrated: onCelebrated)
            }
        }
        .padding([.horizontal, .top], 32)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            if let onTryMissed {
                TryMissedButton(attempt: attemptNumber + 1, isGrownUp: isGrownUp, action: onTryMissed)
                // One row, so that the card stays as tall as with two buttons.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { seeMap; done }
                    VStack(spacing: 10) { seeMap; done }
                }
            } else {
                seeMap
                done
            }
        }
    }

    private var seeMap: some View {
        Button(action: onSeeMap) {
            Label(QuizSummaryWords.seeMap, systemImage: "map.fill")
                .font(.title3.bold())
                .lineLimit(1)
                // Beside "Done", which has room to spare, it isn't cut off.
                .fixedSize()
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 16))
    }

    private var done: some View {
        Button(action: onDone) {
            Text("Done")
                .font(.title3.bold())
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 16))
    }
}

/// "Try the missed ones", with what that try is worth: the next one's value,
/// as coins for a kid and in words for a grown-up.
private struct TryMissedButton: View {
    let attempt: Int
    let isGrownUp: Bool
    let action: () -> Void

    private var showsCoins: Bool { !isGrownUp && QuizWorth.coins(forAttempt: attempt) > 0 }

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { words }
                VStack(spacing: 2) { words }
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .tint(QuizColor.button)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .accessibilityLabel(QuizSummaryWords.tryMissed)
        .accessibilityValue(isGrownUp ? QuizWorth.short(forAttempt: attempt) : QuizWorth.spoken(forAttempt: attempt))
    }

    @ViewBuilder private var words: some View {
        // The arrow is the home button's "Play again".
        Label(QuizSummaryWords.tryMissed, systemImage: "arrow.counterclockwise")
            .font(.title3.bold())
            .fixedSize()
        if showsCoins {
            WorthCoins(attempt: attempt, onColour: true).font(.title3)
        } else {
            Text(isGrownUp ? QuizWorth.short(forAttempt: attempt) : QuizWorth.justForFun)
                .font(.subheadline.weight(.semibold))
                .fixedSize()
        }
    }
}

/// Over the results map after "See my map": back to the end screen, or done.
private struct ResultsMapBar: View {
    let onBack: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Button(action: onBack) {
                    Label(QuizSummaryWords.backToResults, systemImage: "list.bullet.rectangle")
                        .font(.title3.bold())
                        .frame(minHeight: 52)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
                Button(action: onDone) {
                    Text("Done")
                        .font(.title3.bold())
                        .frame(minWidth: 120, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.roundedRectangle(radius: 16))
            .padding(24)
        }
    }
}

/// The end screen's words (UX review D10). The counts are Rust's
/// `result_tally`; this is only how they read.
enum QuizSummaryWords {
    static let tryMissed = "Try the missed ones"
    static let tryMissedSpoken = "Tap the orange button to try the missed ones."
    static let tooLate = "You can't try these again now"
    static let stillTricky = "Good try! Those are tricky ones."
    static let seeMap = "See my map"
    static let backToResults = "My results"

    /// "1 right · 1 so close · 1 to learn", leaving out empty groups (but
    /// always saying how many were right).
    static func tally(_ tally: ResultTally) -> String {
        var parts = ["\(tally.right) right"]
        if tally.soClose > 0 { parts.append("\(tally.soClose) so close") }
        if tally.toLearn > 0 { parts.append("\(tally.toLearn) to learn") }
        return parts.joined(separator: " · ")
    }
}

/// What a sitting is worth (the numbers are the Rust core's: full, three
/// quarters, half, then just for fun; requirements §3.4). Tries are
/// counted for each time the quiz comes up in the queue, not per day.
/// Kids see coins and plain words, never a fraction (UX review D11).
enum QuizWorth {
    /// Coins out of [`allCoins`]; 0 is just for fun.
    static func coins(forAttempt number: Int) -> Int {
        Int(attemptWorthQuarters(attempt: UInt32(clamping: max(number, 1))))
    }
    static let allCoins = 4

    /// For a grown-up's button.
    static func short(forAttempt number: Int) -> String {
        switch coins(forAttempt: number) {
        case 4: "Full points"
        case 3: "¾ points"
        case 2: "Half points"
        default: justForFun
        }
    }

    static let justForFun = "Just for fun"

    /// The coins, for VoiceOver.
    static func spoken(forAttempt number: Int) -> String {
        share(forAttempt: number).map { "Worth \($0)" } ?? "\(justForFun), no points"
    }

    /// The end screen. "Worth", as not every answer earned it (UX review D10).
    static func note(forAttempt number: Int) -> String {
        guard let share = share(forAttempt: number) else { return "\(justForFun): no points this time." }
        let nth = switch number {
        case ...1: "First"
        case 2: "Second"
        default: "Third"
        }
        return "\(nth) try: worth \(share)."
    }

    private static func share(forAttempt number: Int) -> String? {
        switch coins(forAttempt: number) {
        case 4: "all the points"
        case 3: "most of the points"
        case 2: "half of the points"
        default: nil
        }
    }
}

/// The way into today's quiz, for a kid's top bar or the parent home.
/// Shows nothing when there is no quiz today.
/// The quiz itself is opened by the screen the button is on: in a kid's top
/// bar the button exists once per ViewThatFits layout, so state kept here
/// would be lost (closing the quiz) whenever the bar switches layout: when
/// the iPad turns, or as the button's own words change.
struct TodayQuizButton: View {
    let profile: Profile
    var prominent = true
    var compact = false
    let onPlay: (QuizSet) -> Void

    @Environment(\.modelContext) private var context
    @Query(FetchDescriptor<QuizSet>(predicate: #Predicate { $0.removedAt == nil })) private var quizzes: [QuizSet]
    @Query private var records: [QueueRecord]
    @Query private var attempts: [QuizAttempt]

    init(profile: Profile, prominent: Bool = true, compact: Bool = false, onPlay: @escaping (QuizSet) -> Void) {
        self.profile = profile
        self.prominent = prominent
        self.compact = compact
        self.onPlay = onPlay
        let id = profile.id
        _attempts = Query(filter: #Predicate<QuizAttempt> { $0.profileID == id })
    }

    private var today: QuizSet? {
        quizzes.first { $0.id == records.first?.currentQuizID }
    }

    /// This player's sittings of today's quiz, this time it has come up.
    private var sittings: [QuizAttempt] {
        guard let today, let run = records.first?.run else { return [] }
        return attempts.filter { $0.quizSetID == today.id && $0.run == run }
    }

    var body: some View {
        if let today {
            let unfinished = sittings.contains { $0.finishedAt == nil }
            let finished = sittings.count { $0.finishedAt != nil }
            let title = unfinished ? "Keep going" : finished == 0 ? "Today's quiz" : "Play again"
            let next = finished + 1
            // Coins (or "Just for fun") for a kid, in portrait too: they're
            // no wider than the title.
            let coins = !unfinished && !profile.isParent && QuizWorth.coins(forAttempt: next) > 0
            let detail = unfinished ? today.title
                : profile.isParent ? QuizWorth.short(forAttempt: next) : QuizWorth.justForFun
            let filled = prominent && (finished == 0 || unfinished)
            Button {
                onPlay(today)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.headline)
                        if coins {
                            WorthCoins(attempt: next, onColour: filled).font(.subheadline)
                        } else if !compact || (!unfinished && !profile.isParent) {
                            Text(detail)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                    }
                } icon: {
                    Image(systemName: finished > 0 && !unfinished ? "arrow.counterclockwise" : "questionmark.circle.fill")
                        .font(.title2)
                }
                .frame(minHeight: 44)
            }
            .modifier(QuizButtonStyle(prominent: filled))
            .buttonBorderShape(.capsule)
            .accessibilityLabel(unfinished ? "Keep going with today's quiz" : finished == 0 ? "Play today's quiz" : "Play today's quiz again")
            .accessibilityValue(unfinished || profile.isParent ? detail : QuizWorth.spoken(forAttempt: next))
        }
    }
}

private struct QuizButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content.buttonStyle(.borderedProminent).tint(QuizColor.button)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
