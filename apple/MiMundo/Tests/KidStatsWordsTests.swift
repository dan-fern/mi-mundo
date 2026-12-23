import MiMundoCore
import XCTest
@testable import MiMundo

/// What the parent stats say (§5.2).
final class KidStatsWordsTests: XCTestCase {
    private func tally(_ right: UInt32, of answered: UInt32, soClose: UInt32 = 0,
                       percent: UInt32 = 0) -> StatsTally {
        StatsTally(right: right, soClose: soClose, answered: answered, percent: percent)
    }

    func testMastery() {
        let masteries: [Mastery] = [.strong, .gettingThere, .needsPractice, .notEnough, .notAsked]
        XCTAssertEqual(masteries.map { KidStatsWords.mastery($0, window: .allTime) },
                       ["Strong", "Getting there", "Needs practice", "Not enough yet", "Not asked yet"])
        XCTAssertEqual(KidStatsWords.mastery(.notAsked, window: .last30Days), "Not asked lately")
    }

    func testCountsSayHowManyWereSoClose() {
        XCTAssertEqual(KidStatsWords.count(tally(18, of: 25)), "18 of 25 right")
        XCTAssertEqual(KidStatsWords.count(tally(18, of: 25, soClose: 2)), "18 of 25 right · 2 so close")
    }

    func testPercentOnlyWithEnoughAnswers() {
        let most = tally(18, of: 25, percent: 72)
        for mastery in [Mastery.strong, .gettingThere, .needsPractice] {
            XCTAssertEqual(KidStatsWords.percent(StatsScore(tally: most, mastery: mastery)), "72%")
        }
        for mastery in [Mastery.notEnough, .notAsked] {
            XCTAssertNil(KidStatsWords.percent(StatsScore(tally: most, mastery: mastery)))
        }
    }

    func testTrend() {
        func words(_ direction: TrendDirection) -> String {
            KidStatsWords.trend(Trend(before: tally(3, of: 6, percent: 50),
                                      recent: tally(4, of: 6, percent: 66), direction: direction))
        }
        XCTAssertEqual(words(.up), "Going up: from 50% to 66%")
        XCTAssertEqual(words(.down), "Going down: from 50% to 66%")
        XCTAssertEqual(words(.aboutTheSame), "About the same: from 50% to 66%")
        XCTAssertEqual(words(.notEnough), "Not enough answers yet to compare")
    }

    func testQuestions() {
        XCTAssertEqual([AskedAbout.name, .capital, .language, .flag].map(KidStatsWords.kind),
                       ["Name", "Capital", "Language", "Flag"])
        XCTAssertEqual(KidStatsWords.question(.name, country: "Chad"), "Finding Chad")
        XCTAssertEqual(KidStatsWords.question(.capital, country: "Chad"), "Capital of Chad")
        XCTAssertEqual(KidStatsWords.question(.language, country: "Chad"), "Language of Chad")
        XCTAssertEqual(KidStatsWords.question(.flag, country: "Chad"), "Flag of Chad")
    }

    func testLabelsAndWhetherTheyStuck() {
        let labels: [RoundLabel] = [.knewIt, .pickedUp(onTry: 3), .stillLearning, .wobbly, .missedOnce]
        XCTAssertEqual(labels.map(KidStatsWords.label),
                       ["Knew it", "Picked it up on try 3", "Still learning", "Wobbly", "Missed once"])
        XCTAssertNil(KidStatsWords.stick(.notYet))
        XCTAssertEqual(KidStatsWords.stick(.stuck), "it stuck")
        XCTAssertEqual(KidStatsWords.stick(.slipped), "it slipped")
    }

    func testARoundSpoken() {
        let round = QuestionRound(day: 99, tries: [.missed, .soClose, .right],
                                  label: .pickedUp(onTry: 3), stick: .stuck)
        XCTAssertEqual(KidStatsWords.outcome(round), "Picked it up on try 3 · it stuck")
        XCTAssertEqual(KidStatsWords.roundSpoken(round, today: 100),
                       "Yesterday. Tries: missed, so close, right. Picked it up on try 3 · it stuck.")
        XCTAssertEqual(KidStatsWords.triesSpoken([.missed]), "One try: missed.")
    }

    func testDays() {
        XCTAssertEqual(KidStatsWords.day(100, today: 100), "Today")
        XCTAssertEqual(KidStatsWords.day(99, today: 100), "Yesterday")
        XCTAssertEqual(KidStatsWords.day(98, today: 100), "2 days ago")
        XCTAssertEqual(KidStatsWords.day(101, today: 100), gameDayLabel(day: 101))
        XCTAssertEqual(KidStatsWords.lastAsked(nil, today: 100), "Never asked")
        XCTAssertEqual(KidStatsWords.lastAsked(99, today: 100), "Last asked yesterday")
    }

    func testMixUps() {
        XCTAssertEqual([1, 2, 3].map { KidStatsWords.times($0) }, ["once", "twice", "3 times"])
        let often = MixUp(countryA: "NER", countryB: "NGA", times: 3, names: 2, capitals: 1, flags: 0)
        XCTAssertEqual(KidStatsWords.mixUp(often), "3 times: 2 names, 1 capital")
        let flags = MixUp(countryA: "IDN", countryB: "MCO", times: 2, names: 0, capitals: 0, flags: 2)
        XCTAssertEqual(KidStatsWords.mixUp(flags), "Twice: 2 flags")
    }

    func testHelpSaysWhatWasNotRecordedNeverNo() {
        XCTAssertEqual(KidStatsWords.help(HelpUse(used: 2, known: 10), of: 10), "2 of 10")
        XCTAssertEqual(KidStatsWords.help(HelpUse(used: 0, known: 10), of: 12),
                       "0 of 10 · not recorded for 2")
        XCTAssertEqual(KidStatsWords.help(HelpUse(used: 0, known: 0), of: 4), "Not recorded")
    }

    func testStreakAndArchiving() {
        XCTAssertEqual(KidStatsWords.streak(BoardStreak(now: 1, best: 12)), "1 day · best 12 days")
        XCTAssertEqual(KidStatsWords.archiveTitle("Kid"), "Archive Kid?")
    }
}
