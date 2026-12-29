#if DEBUG
import Foundation
import SwiftData

/// Launch arguments for the UI tests (Debug builds only; none of this is
/// compiled into Release).
///
/// - `-uiTesting`: use a fresh in-memory store, so each test starts empty
///   and nothing touches the iPad's real data.
/// - `-uiTestSeed`: also add a parent ("Pat", PIN 1234), a kid ("Kit"),
///   and a one-country quiz about France asking name, capital and flag.
/// - `-uiTestNoQuiz` (with `-uiTestSeed`): the parent and kid, but no quiz,
///   for a test that makes one.
/// - `-uiTestTwoCountries` (with `-uiTestSeed`): the quiz is about France
///   and Spain, so two countries are still to find.
/// - `-uiTestLongTitle` (with `-uiTestSeed`): the quiz has a long title, so
///   kid home's button gets wider once the quiz is started.
/// - `-uiTestVoiceOver`: the map lists its countries as if VoiceOver were on
///   (off otherwise, so other tests don't see the extra elements).
/// - `-uiTestRewards` (with `-uiTestSeed`): also two rewards, a 15-point
///   sticker and a 500-point trip, and 20 points already earned by Kit.
/// - `-uiTestVersus` (with `-uiTestRewards`): Pat played that earlier
///   quiz too, and scored 0, so Kit's board has a kid vs. grown-ups tile.
/// - `-uiTestPractice` (with `-uiTestSeed`): Kit has things to practise in the
///   Balkans, Central America (asked by a quiz later in the queue) and here
///   and there.
/// - `-uiTestStats` (with `-uiTestSeed`): Kit has played a Balkans quiz three
///   times on each of two days, with misses, retakes and a mix-up.
/// - `-uiTestLongNames` (with `-uiTestSeed`): the quiz is about the Democratic
///   Republic of the Congo and asks for a language too, for cards that need
///   a lot of room. With `-uiTestTwoCountries` it's about the Central
///   African Republic as well.
enum UITestLaunch {
    static let flag = "-uiTesting"
    static let seedFlag = "-uiTestSeed"
    static let rewardsFlag = "-uiTestRewards"
    static let voiceOverFlag = "-uiTestVoiceOver"
    static let twoCountriesFlag = "-uiTestTwoCountries"
    static let longTitleFlag = "-uiTestLongTitle"
    static let versusFlag = "-uiTestVersus"
    static let statsFlag = "-uiTestStats"
    static let practiceFlag = "-uiTestPractice"
    static let longNamesFlag = "-uiTestLongNames"
    static let noQuizFlag = "-uiTestNoQuiz"

    @MainActor
    static func makeContainer() -> ModelContainer? {
        let args = CommandLine.arguments
        guard args.contains(flag) else { return nil }
        // Each test launch starts afresh here too, like its store.
        UserDefaults.standard.removeObject(forKey: DrawingsLooked.key)
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        // Never fall through to the real on-disk store while testing.
        guard let container = try? Persistence.open(schema, configuration) else {
            fatalError("UI tests: couldn't open the in-memory store")
        }
        if args.contains(seedFlag) { seed(container.mainContext, two: args.contains(twoCountriesFlag)) }
        if args.contains(seedFlag), args.contains(rewardsFlag) {
            seedRewards(container.mainContext, versus: args.contains(versusFlag))
        }
        if args.contains(seedFlag), args.contains(statsFlag) { seedStats(container.mainContext) }
        if args.contains(seedFlag), args.contains(practiceFlag) { seedPractice(container.mainContext) }
        return container
    }

    /// Two runs of a quiz, three tries each. A country's tries are one
    /// letter per try, the same for each kind of question: r right, w wrong
    /// (picking the country after it in the list).
    @MainActor
    private static func seedStats(_ context: ModelContext) {
        let runs: [[(id: String, tries: String)]] = [
            [("ALB", "wrr"), ("BIH", "wwr"), ("BGR", "rrr"), ("HRV", "rwr"), ("GRC", "rrr"), ("MNE", "www")],
            [("ALB", "rrr"), ("BIH", "wrr"), ("BGR", "rrr"), ("HRV", "rrr"), ("GRC", "rrr"), ("MNE", "wwr")],
        ]
        let profiles = (try? context.fetch(FetchDescriptor<Profile>())) ?? []
        guard let kid = profiles.first(where: { !$0.isParent }),
              let quiz = try? context.fetch(FetchDescriptor<QuizSet>()).first else { return }
        for (run, countries) in runs.enumerated() {
            let day = Date.now.addingTimeInterval(-86_400 * Double(9 - run * 6))
            for number in 1...3 {
                let start = day.addingTimeInterval(Double(number) * 600)
                let attempt = QuizAttempt(profile: kid, quiz: quiz, run: -10 + run, day: 0, number: number,
                                          startedAt: start, targets: [])
                attempt.finishedAt = start
                context.insert(attempt)
                for (index, country) in countries.enumerated() {
                    let right = Array(country.tries)[number - 1] == "r"
                    let picked = right ? country.id : countries[(index + 1) % countries.count].id
                    for kind in QuestionKind.allCases {
                        // Languages are shared, so a pick names no country.
                        let language = kind == .language
                        context.insert(QuizAnswer(attempt: attempt, countryID: country.id, kind: kind,
                                                  chosen: language ? (right ? "Greek" : "Turkish") : picked,
                                                  chosenCountryID: language ? nil : picked,
                                                  correctAnswer: language ? "Greek" : country.id, choices: [],
                                                  basePoints: 10, multipleChoice: kind == .flag, askedAt: nil,
                                                  answeredAt: start))
                    }
                }
            }
        }
        context.saveOrRollback("seed stats")
    }

    /// First tries missed two days ago, or right ten days ago.
    @MainActor
    private static func seedPractice(_ context: ModelContext) {
        let profiles = (try? context.fetch(FetchDescriptor<Profile>())) ?? []
        guard let kid = profiles.first(where: { !$0.isParent }),
              let quiz = try? context.fetch(FetchDescriptor<QuizSet>()).first else { return }
        let tries: [(ids: [String], kinds: [QuestionKind], daysAgo: Int, right: Bool)] = [
            (["SRB", "ALB", "KOS"], [.name, .capital], 2, false),
            (["HRV", "GRC", "BGR"], [.name], 10, true),
            (["BLZ", "HND"], [.capital], 2, false), (["PAN", "CRI"], [.capital], 10, true),
            (["TCD", "LAO", "PER"], [.flag], 2, false),
        ]
        for (index, group) in tries.enumerated() {
            let at = Date.now.addingTimeInterval(-86_400 * Double(group.daysAgo))
            let attempt = QuizAttempt(profile: kid, quiz: quiz, run: -20 - index, day: 0, number: 1,
                                      startedAt: at, targets: [])
            attempt.finishedAt = at
            context.insert(attempt)
            for id in group.ids {
                for kind in group.kinds {
                    context.insert(QuizAnswer(attempt: attempt, countryID: id, kind: kind,
                                              chosen: group.right ? id : "wrong", chosenCountryID: nil,
                                              correctAnswer: id, choices: [], basePoints: 10,
                                              multipleChoice: kind == .flag, askedAt: nil, answeredAt: at))
                }
            }
        }
        context.saveOrRollback("seed practice")
        for (title, ids) in [("Caribbean", ["CUB", "JAM", "HTI"]), ("Central America", ["BLZ", "HND", "PAN", "CRI"])] {
            var draft = QuizDraft()
            draft.title = title
            draft.countryIDs = ids
            QuizQueue.add(draft, by: nil, in: context)
        }
    }

    @MainActor
    private static func seed(_ context: ModelContext, two: Bool) {
        let parent = Profile(name: "Pat", emoji: "🦉", role: .parent)
        PIN.set("1234", on: parent)
        context.insert(parent)
        context.insert(Profile(name: "Kit", emoji: "🦊", role: .child))
        context.saveOrRollback("seed profiles")
        if CommandLine.arguments.contains(noQuizFlag) { return }

        var draft = QuizDraft()
        draft.title = CommandLine.arguments.contains(longTitleFlag)
            ? "Countries of western Europe and the islands" : "France test"
        draft.countryIDs = two ? ["FRA", "ESP"] : ["FRA"]
        draft.asksName = true
        draft.asksCapital = true
        draft.asksFlag = true
        if CommandLine.arguments.contains(longNamesFlag) {
            draft.countryIDs = two ? ["COD", "CAF"] : ["COD"]
            draft.asksLanguage = true
        }
        QuizQueue.add(draft, by: parent, in: context)
    }

    @MainActor
    private static func seedRewards(_ context: ModelContext, versus: Bool) {
        context.insert(Reward(name: "Sticker", emoji: "🎁", cost: 15))
        context.insert(Reward(name: "Trip", emoji: "🛝", cost: 500))
        let profiles = (try? context.fetch(FetchDescriptor<Profile>())) ?? []
        guard let kid = profiles.first(where: { !$0.isParent }),
              let quiz = try? context.fetch(FetchDescriptor<QuizSet>()).first else { return }
        // An earlier sitting of some other run, so today's quiz is untouched.
        let attempt = QuizAttempt(profile: kid, quiz: quiz, run: -1, day: 0, number: 1,
                                  startedAt: .now.addingTimeInterval(-86_400 * 3), targets: [])
        attempt.finishedAt = attempt.startedAt
        attempt.questionCount = 3
        context.insert(attempt)
        context.insert(QuizAnswer(attempt: attempt, countryID: "FRA", kind: .name, chosen: "France",
                                  chosenCountryID: "FRA", correctAnswer: "France", choices: [],
                                  basePoints: 20, multipleChoice: false, askedAt: nil,
                                  answeredAt: attempt.startedAt))
        if versus, let parent = profiles.first(where: \.isParent) {
            let theirs = QuizAttempt(profile: parent, quiz: quiz, run: -1, day: 0, number: 1,
                                     startedAt: attempt.startedAt.addingTimeInterval(60), targets: [])
            theirs.finishedAt = theirs.startedAt
            theirs.questionCount = 3
            context.insert(theirs)
            context.insert(QuizAnswer(attempt: theirs, countryID: "FRA", kind: .name, chosen: "Spain",
                                      chosenCountryID: "ESP", correctAnswer: "France", choices: [],
                                      basePoints: 20, multipleChoice: false, askedAt: nil,
                                      answeredAt: theirs.startedAt))
        }
        context.saveOrRollback("seed rewards")
    }
}
#endif
