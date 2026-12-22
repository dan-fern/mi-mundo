import MiMundoCore
import SwiftUI

/// "You 42 · Dad 38 · Mom 45" as score chips (requirements §3.8): the kid
/// first and highlighted, then each grown-up who played, in the order the
/// Rust core gives (oldest profile first, not ranked). Points are big,
/// "8 of 10 right" under them. Side by side when they fit, else stacked
/// (large text, a narrow end screen). Read by the parent view as words,
/// so hidden from VoiceOver here.
struct VersusScores: View {
    let quiz: VersusQuiz

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) { chips }
            VStack(spacing: 8) { chips }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var chips: some View {
        VersusChip(name: VersusWords.you, score: quiz.kid, isKid: true, beat: false)
        ForEach(quiz.grownUps, id: \.id) { grownUp in
            VersusChip(name: grownUp.name, score: grownUp.score, isKid: false,
                       beat: grownUp.outcome == .kidAhead)
        }
    }
}

private struct VersusChip: View {
    let name: String
    let score: VersusScore
    let isKid: Bool
    /// The kid beat this grown-up: a small trophy, so it isn't told by
    /// colour alone.
    let beat: Bool

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                if beat {
                    Image(systemName: "trophy.fill").foregroundStyle(.orange).font(.subheadline)
                }
            }
            Text(VersusWords.points(score))
                .font(.system(.title, design: .rounded, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(isKid ? QuizColor.points : Color.primary)
            Text(VersusWords.right(score))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(minWidth: 96, maxWidth: .infinity)
        .background(isKid ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.background.secondary),
                    in: .rect(cornerRadius: 16))
        .overlay {
            if isKid { RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor, lineWidth: 2) }
        }
    }
}

/// The end screen's kid vs. grown-ups block: the scores and a headline.
/// Beating a grown-up gets a short burst of stars (a still trophy badge
/// with Reduce Motion); a tie gets warm words; behind points forwards
/// ("Mom is 3 points ahead. Try the next one!"), with no red. Which one is
/// the Rust core's `mood`, never a comparison here.
struct VersusEndBlock: View {
    let quiz: VersusQuiz

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            VersusScores(quiz: quiz)
            Label {
                Text(VersusWords.headline(quiz))
            } icon: {
                if quiz.mood == .beatAGrownUp {
                    Image(systemName: "trophy.fill").foregroundStyle(.orange)
                }
            }
            .font(.title3.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .overlay {
            if quiz.mood == .beatAGrownUp && !reduceMotion {
                StarBurst().allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(VersusWords.spoken(quiz).joined(separator: " "))
        .accessibilityIdentifier("versusBlock")
    }
}

/// A one-off burst of stars flying out and fading, about a second long.
/// Only shown when Reduce Motion is off; decoration only.
private struct StarBurst: View {
    @State private var out = false
    private static let count = 12
    private static let colours: [Color] = [.yellow, .orange, .pink, .mint, .blue]

    var body: some View {
        ZStack {
            ForEach(0..<Self.count, id: \.self) { i in
                let angle = Angle.degrees(Double(i) / Double(Self.count) * 360)
                Image(systemName: i.isMultiple(of: 2) ? "star.fill" : "sparkle")
                    .font(.title2)
                    .foregroundStyle(Self.colours[i % Self.colours.count])
                    .offset(x: out ? cos(angle.radians) * 150 : 0, y: out ? sin(angle.radians) * 90 : 0)
                    .scaleEffect(out ? 1.2 : 0.3)
                    .opacity(out ? 0 : 1)
            }
        }
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 1.1)) { out = true }
        }
    }
}
