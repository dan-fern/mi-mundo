import Foundation
import MiMundoCore
import SwiftData

/// Kid vs. grown-ups (requirements §3.8). Which sittings are compared, the
/// scores, who beat whom and the order are the Rust core's
/// (`kid_vs_grownups`, `versus_board` in core/src/versus.rs); this fetches
/// the kid's and the grown-ups' rows and hands them over as plain records.
/// Only those rows are fetched: kids never see each other's scores.
enum Versus {
    // MARK: Fetching (only the kid's and the grown-ups' rows)

    static var grownUps: Predicate<Profile> { #Predicate { $0.roleRaw == "parent" } }

    /// One run of one quiz: the kid's and every grown-up's first sittings.
    static func firstSittings(kidID: UUID, quizID: UUID, run: Int) -> Predicate<QuizAttempt> {
        #Predicate {
            $0.quizSetID == quizID && $0.run == run && $0.number == 1
                && ($0.profileID == kidID || $0.roleRaw == "parent")
        }
    }

    /// Every first sitting of the kid's and the grown-ups', for the board.
    static func firstSittings(kidID: UUID) -> Predicate<QuizAttempt> {
        #Predicate { $0.number == 1 && ($0.profileID == kidID || $0.roleRaw == "parent") }
    }

    static func answers(in sittingIDs: [UUID]) -> Predicate<QuizAnswer> {
        #Predicate { sittingIDs.contains($0.attemptID) }
    }

    // MARK: Records for the Rust core

    static func players(_ grownUps: [Profile]) -> [VersusPlayer] {
        grownUps.map {
            VersusPlayer(id: $0.id.uuidString, name: $0.name,
                         joinedAt: Int64($0.createdAt.timeIntervalSince1970.rounded(.down)))
        }
    }

    static func sittings(_ attempts: [QuizAttempt]) -> [VersusSitting] {
        attempts.map {
            VersusSitting(id: $0.id.uuidString, playerId: $0.profileID.uuidString,
                          quizId: $0.quizSetID.uuidString, run: Int64($0.run),
                          number: UInt32(clamping: max($0.number, 0)),
                          startedAt: Int64($0.startedAt.timeIntervalSince1970.rounded(.down)),
                          finished: $0.finishedAt != nil,
                          questionCount: UInt32(clamping: max($0.questionCount, 0)),
                          countryIds: $0.quizCountryIDs, perfectPoints: Int64($0.perfectPoints))
        }
    }

    /// Its kind of question, so the core can tell an older version of the
    /// quiz apart. Right or not is the answer's own (a parent's verdict on a drawn flag
    /// included; part credit isn't right), and its points.
    static func answers(_ answers: [QuizAnswer]) -> [VersusAnswer] {
        answers.map {
            VersusAnswer(sittingId: $0.attemptID.uuidString, kind: $0.kindRaw, right: $0.correct,
                         points: Int64($0.pointsAwarded))
        }
    }

    // MARK: Loading

    /// The end screen's row for a kid's sitting: calls `kid_vs_grownups`
    /// (core/src/versus.rs). Nil for a grown-up's sitting, a retake, or
    /// when no grown-up has played this run of the quiz (the usual case:
    /// then nothing shows).
    @MainActor
    static func endScreen(for attempt: QuizAttempt, in context: ModelContext) -> VersusQuiz? {
        guard attempt.isKid, attempt.number == 1 else { return nil }
        do {
            let grownUps = try context.fetch(FetchDescriptor(predicate: Versus.grownUps))
            guard !grownUps.isEmpty else { return nil }
            let attempts = try context.fetch(FetchDescriptor(
                predicate: firstSittings(kidID: attempt.profileID, quizID: attempt.quizSetID, run: attempt.run)))
            // Nothing to compare unless a grown-up has a sitting too.
            guard attempts.contains(where: { !$0.isKid }) else { return nil }
            let answers = try context.fetch(FetchDescriptor(predicate: answers(in: attempts.map(\.id))))
            return kidVsGrownups(kidId: attempt.profileID.uuidString, quizId: attempt.quizSetID.uuidString,
                                 run: Int64(attempt.run), grownUps: players(grownUps),
                                 sittings: sittings(attempts), answers: Self.answers(answers))
        } catch {
            dataLog.error("Couldn't load kid vs. grown-ups: \(error, privacy: .public)")
            return nil
        }
    }

    /// The board's tile, with the quiz's title. Nil when no grown-up has
    /// played a quiz the kid played (the tile is hidden).
    struct BoardTile: Equatable {
        let board: VersusBoard
        let latest: VersusQuiz
        let quizTitle: String
    }

    /// The board's tile: calls `versus_board` (core/src/versus.rs).
    @MainActor
    static func boardTile(kidID: UUID, in context: ModelContext) -> BoardTile? {
        do {
            let grownUps = try context.fetch(FetchDescriptor(predicate: Versus.grownUps))
            guard !grownUps.isEmpty else { return nil }
            let attempts = try context.fetch(FetchDescriptor(predicate: firstSittings(kidID: kidID)))
            guard attempts.contains(where: { !$0.isKid }) else { return nil }
            let answers = try context.fetch(FetchDescriptor(predicate: answers(in: attempts.map(\.id))))
            let board = versusBoard(kidId: kidID.uuidString, grownUps: players(grownUps),
                                    sittings: sittings(attempts), answers: Self.answers(answers))
            guard let latest = board.latest, let quizID = UUID(uuidString: latest.quizId) else { return nil }
            // A quiz taken out of the queue keeps its row (removedAt), so its
            // title is still there.
            let quiz = try context.fetch(FetchDescriptor<QuizSet>(predicate: #Predicate { $0.id == quizID })).first
            return BoardTile(board: board, latest: latest, quizTitle: quiz?.title ?? VersusWords.someQuiz)
        } catch {
            dataLog.error("Couldn't load kid vs. grown-ups: \(error, privacy: .public)")
            return nil
        }
    }
}

/// What kid vs. grown-ups says, kept apart from the layout so it can be
/// tested. Points are the big number; "8 of 10 right" stands in for the
/// percentage on screen (kids see counts, not percentages), and VoiceOver
/// says the percentage too. Swift never compares scores: who's ahead is
/// the Rust core's `outcome` and `mood`.
enum VersusWords {
    static let title = "Me vs. grown-ups"
    static let symbol = "person.2.fill"
    static let you = "You"
    static let someQuiz = "A quiz"

    static func points(_ score: VersusScore) -> String { score.points.formatted() }
    static func right(_ score: VersusScore) -> String { "\(score.right) of \(score.questions) right" }

    /// "You 42 · Dad 38 · Mom 45".
    static func line(_ quiz: VersusQuiz) -> String {
        ([("\(you) \(points(quiz.kid))")] + quiz.grownUps.map { "\($0.name) \(points($0.score))" })
            .joined(separator: " · ")
    }

    static func spoken(name: String, _ score: VersusScore) -> String {
        "\(name): \(pointsWord(score.points)), \(right(score)), \(score.percentRight) percent."
    }

    /// The headline under the scores: a win first, then any tie; behind
    /// only when the kid beat and tied nobody.
    static func headline(_ quiz: VersusQuiz) -> String {
        switch quiz.mood {
        case .beatAGrownUp:
            let tied = names(quiz, .tied)
            let beat = "You beat \(names(quiz, .kidAhead))!"
            return tied.isEmpty ? beat : "\(beat) You tied with \(tied)!"
        case .tied:
            return "You tied with \(names(quiz, .tied))!"
        case .behind:
            guard let ahead = quiz.grownUps.first(where: { $0.id == quiz.nearestAhead }) else {
                return "Try the next one!"
            }
            return "\(ahead.name) is \(pointsWord(Int64(clamping: ahead.gap))) ahead. Try the next one!"
        }
    }

    /// The end screen, read aloud and for VoiceOver: the headline, then
    /// every score.
    static func spoken(_ quiz: VersusQuiz) -> [String] {
        [headline(quiz), spoken(name: you, quiz.kid)]
            + quiz.grownUps.map { spoken(name: $0.name, $0.score) }
    }

    /// The board tile's line under the latest quiz; nil at 0 (hidden).
    static func quizzesWon(_ count: UInt32) -> String? {
        switch count {
        case 0: nil
        case 1: "You've beaten a grown-up on 1 quiz!"
        default: "You've beaten a grown-up on \(count) quizzes!"
        }
    }

    static func boardSpoken(_ tile: Versus.BoardTile) -> String {
        let won = quizzesWon(tile.board.quizzesWon).map { " \($0)" } ?? ""
        return "\(title). \(tile.quizTitle). " + spoken(tile.latest).joined(separator: " ") + won
    }

    /// Under a grown-up's own end screen.
    static let grownUpNote = "Your first try is the score the kids try to beat. Grown-ups don't earn shop points."

    private static func names(_ quiz: VersusQuiz, _ outcome: VersusOutcome) -> String {
        quiz.grownUps.filter { $0.outcome == outcome }.map(\.name).formatted(.list(type: .and))
    }

    private static func pointsWord(_ n: Int64) -> String { n == 1 ? "1 point" : "\(n.formatted()) points" }
}
