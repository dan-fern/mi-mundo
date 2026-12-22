#if DEBUG
import SwiftData

/// Launch arguments for the UI tests (Debug builds only; none of this is
/// compiled into Release).
///
/// - `-uiTesting`: use a fresh in-memory store, so each test starts empty
///   and nothing touches the iPad's real data.
/// - `-uiTestSeed`: also add a parent ("Pat", PIN 1234), a kid ("Kit"),
///   and a one-country quiz about France asking name, capital and flag.
/// - `-uiTestTwoCountries` (with `-uiTestSeed`): the quiz is about France
///   and Spain, so two countries are still to find.
/// - `-uiTestVoiceOver`: the map lists its countries as if VoiceOver were on
///   (off otherwise, so other tests don't see the extra elements).
/// - `-uiTestRewards` (with `-uiTestSeed`): also two rewards, a 15-point
///   sticker and a 500-point trip, and 20 points already earned by Kit.
/// - `-uiTestVersus` (with `-uiTestRewards`): Pat played that earlier
///   quiz too, and scored 0, so Kit's board has a kid vs. grown-ups tile.
enum UITestLaunch {
    static let flag = "-uiTesting"
    static let seedFlag = "-uiTestSeed"
    static let rewardsFlag = "-uiTestRewards"
    static let voiceOverFlag = "-uiTestVoiceOver"
    static let twoCountriesFlag = "-uiTestTwoCountries"
    static let versusFlag = "-uiTestVersus"

    @MainActor
    static func makeContainer() -> ModelContainer? {
        let args = CommandLine.arguments
        guard args.contains(flag) else { return nil }
        let schema = Schema(versionedSchema: SchemaV7.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        // Never fall through to the real on-disk store while testing.
        guard let container = try? Persistence.open(schema, configuration) else {
            fatalError("UI tests: couldn't open the in-memory store")
        }
        if args.contains(seedFlag) { seed(container.mainContext, two: args.contains(twoCountriesFlag)) }
        if args.contains(seedFlag), args.contains(rewardsFlag) {
            seedRewards(container.mainContext, versus: args.contains(versusFlag))
        }
        return container
    }

    @MainActor
    private static func seed(_ context: ModelContext, two: Bool) {
        let parent = Profile(name: "Pat", emoji: "🦉", role: .parent)
        PIN.set("1234", on: parent)
        context.insert(parent)
        context.insert(Profile(name: "Kit", emoji: "🦊", role: .child))
        context.saveOrRollback("seed profiles")

        var draft = QuizDraft()
        draft.title = "France test"
        draft.countryIDs = two ? ["FRA", "ESP"] : ["FRA"]
        draft.asksName = true
        draft.asksCapital = true
        draft.asksFlag = true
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
