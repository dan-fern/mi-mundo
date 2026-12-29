import MiMundoCore
import SwiftUI

/// "Practise next" on a kid's page (requirements §5.1): quizzes for what
/// they're likely forgetting, whatever place the page shows.
///
/// Only draws: KidPageView works the suggestions out. Modifiers like
/// `onChange` on a section can run once for each of its rows.
struct PracticeSection: View {
    let kidName: String
    let suggestions: [PracticeSuggestion]
    /// The family queue, in order.
    let quizzes: [QuizSet]
    let names: CountryNames
    /// The title of the quiz just added from here.
    let added: String?
    /// Opens the quiz editor filled in.
    let onSetUp: (QuizDraft) -> Void
    let onPlayNext: (QuizSet) -> Void

    private var isFull: Bool { quizzes.count >= Int(queueMax()) }

    var body: some View {
        Section {
            if let added {
                Label {
                    Text(PracticeWords.added(added))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            if suggestions.isEmpty {
                Text(PracticeWords.nothing).foregroundStyle(.secondary)
            }
            ForEach(suggestions, id: \.area) { suggestion in
                PracticeRow(suggestion: suggestion, reasons: reasons(suggestion), button: button(for: suggestion))
            }
        } header: {
            Text(PracticeWords.title)
        } footer: {
            Text(suggestions.isEmpty ? PracticeWords.emptyNote(kidName) : PracticeWords.note(kidName))
        }
    }

    private func queuedQuiz(_ suggestion: PracticeSuggestion) -> QuizSet? {
        quizzes.first { $0.id.uuidString == suggestion.queued?.quizId }
    }

    private func reasons(_ suggestion: PracticeSuggestion) -> [String] {
        var lines = PracticeWords.reasons(suggestion, name: names.name)
        if let queued = suggestion.queued, let quiz = queuedQuiz(suggestion) {
            lines.append(PracticeWords.queued(quiz.title, away: queued.away))
        } else if isFull {
            lines.append(PracticeWords.queueFull)
        }
        return lines
    }

    /// Nothing to press when it's today's quiz or the next one already.
    private func button(for suggestion: PracticeSuggestion) -> PracticeRow.Action? {
        guard let queued = suggestion.queued else {
            return PracticeRow.Action(title: PracticeWords.setUp, about: PracticeWords.area(suggestion), enabled: !isFull) {
                onSetUp(Practice.draft(suggestion))
            }
        }
        guard queued.away > 1, let quiz = queuedQuiz(suggestion) else { return nil }
        return PracticeRow.Action(title: PracticeWords.playNext, about: quiz.title, enabled: true) {
            onPlayNext(quiz)
        }
    }
}

/// One suggestion: what and why, and its button beside it (under it for
/// very large text).
private struct PracticeRow: View {
    struct Action {
        let title: String
        /// Which one, for VoiceOver.
        let about: String
        let enabled: Bool
        let run: () -> Void
    }

    let suggestion: PracticeSuggestion
    let reasons: [String]
    let button: Action?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(PracticeWords.heading(suggestion)).font(.headline)
                ForEach(reasons, id: \.self) { line in
                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let button {
                Button(button.title, action: button.run)
                    // Its own button: a plain one would make the whole row it.
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .fixedSize()
                    .disabled(!button.enabled)
                    .accessibilityLabel("\(button.title): \(button.about)")
            }
        }
        .padding(.vertical, 4)
    }
}
