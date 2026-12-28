import MiMundoCore
import SwiftUI

/// What a right answer hears (UX review D4): a cheer that changes, then the
/// fact, so it teaches as well as praises.
enum Cheer {
    static let openers = ["Yes!", "You got it!", "Super!", "Hooray!", "Well done!", "Nice one!"]

    /// The widest, for measuring the card.
    static let longest = openers.max { $0.count < $1.count } ?? ""

    /// Any cheer but the last one.
    static func next(after last: String?) -> String {
        openers.filter { $0 != last }.randomElement() ?? openers[0]
    }

    static func fact(_ question: QuizPlayView.ActiveQuestion, country: AtlasCountry) -> String {
        let name = country.nameInSentence
        // South Africa has three.
        let capitals: Int = country.facts?.capitals.count ?? 1
        let article = capitals > 1 ? "a" : "the"
        return switch question.kind {
        case .name: "That's \(name)".endingInFullStop
        case .capital: "\(question.correct) is \(article) capital of \(name)".endingInFullStop
        case .language: QuestionCard.spokenThere(question)
        case .flag: question.freehand == nil ? "That's the flag of \(name)".endingInFullStop
            : "You drew the flag of \(name)!"
        }
    }
}

/// How an answer went: a green panel with the cheer and the points, or what
/// to learn, kindly. A right answer gets a one-second burst of sparkles, not
/// with Reduce Motion.
struct VerdictPanel: View {
    let question: QuizPlayView.ActiveQuestion
    let country: AtlasCountry
    var celebrates = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if question.isRight { cheer } else { toLearn }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(QuestionCard.verdictText(question, country: country))
        .accessibilityIdentifier(question.isRight ? "verdictRight" : "verdict")
        // Outside the element above, or VoiceOver's frame would cover the
        // button under it.
        .overlay {
            if question.isRight, celebrates, !reduceMotion { SparkleBurst().allowsHitTesting(false) }
        }
    }

    private var cheer: some View {
        // Beside each other, large text would leave the words a narrow column.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "party.popper.fill").font(.title)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(question.cheer).font(.title2.bold())
                Text(Cheer.fact(question, country: country)).font(.body.weight(.medium))
            }
            .fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if question.earned > 0 {
                Text("+\(question.earned)")
                    .font(.system(.title, design: .rounded, weight: .heavy))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .foregroundStyle(QuizColor.cheerText)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(QuizColor.cheerPanel)
        }
    }

    private var toLearn: some View {
        HStack(spacing: 10) {
            Image(systemName: question.partialCredit != nil ? "star.circle.fill" : "lightbulb.fill")
                .font(.title2)
                .foregroundStyle(QuizColor.points)
            Text(QuestionCard.verdictText(question, country: country))
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Sparkles flying out and fading, once, for about a second. Decoration
/// only. (Not stars: those are a quiz's rating.)
private struct SparkleBurst: View {
    @State private var out = false
    private static let count = 10
    private static let colours: [Color] = [.yellow, .orange, .pink, .mint, .blue]

    var body: some View {
        ZStack {
            ForEach(0..<Self.count, id: \.self) { i in
                let turn: Double = Double(i) / Double(Self.count) * 2 * .pi
                let x: CGFloat = out ? cos(turn) * 170 : 0
                let y: CGFloat = out ? sin(turn) * 60 : 0
                Image(systemName: "sparkle")
                    .font(.title2)
                    .foregroundStyle(Self.colours[i % Self.colours.count])
                    .scaleEffect(out ? 1.2 : 0.3)
                    .offset(x: x, y: y)
                    .opacity(out ? 0 : 1)
            }
        }
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 1)) { out = true }
        }
    }
}

/// What to do on a quiz's map while no question is open (UX review D1).
enum QuizPrompts {
    static let start = "Tap a country with a blue line to start"
    /// The sea is blue too, so it's the line that's named.
    static let reminder = "Tap a country with a blue line, or tap \u{201C}Find one for me\u{201D}"
    /// How long nothing is touched before the reminder.
    static let idle: Duration = .seconds(8)
}

/// Calls back once nothing has been touched for a while. Invisible. Moving the
/// map or tapping it starts the wait again, and so does pausing.
struct IdleTimer: View {
    let running: Bool
    let taps: Int
    @Binding var camera: MapCamera
    let onIdle: () -> Void

    private struct Touched: Equatable {
        let running: Bool
        let taps: Int
        let camera: MapCamera
    }

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .task(id: Touched(running: running, taps: taps, camera: camera)) {
                guard running else { return }
                try? await Task.sleep(for: QuizPrompts.idle)
                guard !Task.isCancelled else { return }
                onIdle()
            }
    }
}

/// One of the prompts, with its own read-aloud button. Taps on the words go
/// through to the map: a country may be under them.
struct QuizPromptStrip: View {
    let words: String
    let onSpeak: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SpeakButton(label: "Read what to do", action: onSpeak)
            Text(words)
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
        }
        .padding(.vertical, 6)
        .padding(.leading, 6)
        .padding(.trailing, 20)
        .background {
            RoundedRectangle(cornerRadius: 30).fill(.regularMaterial).allowsHitTesting(false)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// What a try is worth, as coins out of four (UX review D11). They grow with
/// the text; an empty place is a dashed ring, so it isn't told by colour alone.
struct WorthCoins: View {
    let attempt: Int
    /// On the filled orange button, where a brown rim wouldn't show.
    var onColour = false

    var body: some View {
        let coins = QuizWorth.coins(forAttempt: attempt)
        HStack(spacing: 3) {
            ForEach(0..<QuizWorth.allCoins, id: \.self) { i in
                if i < coins {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(QuizColor.coin)
                        .overlay { Image(systemName: "circle").foregroundStyle(onColour ? Color.white : QuizColor.coinRim) }
                } else {
                    Image(systemName: "circle.dashed")
                }
            }
        }
        .fontWeight(.bold)
        .accessibilityElement()
        .accessibilityLabel(QuizWorth.spoken(forAttempt: attempt))
    }
}
