import SwiftUI

/// What a PIN pad's owner makes of a finished PIN.
enum PinVerdict: Equatable {
    case accepted
    /// Rejected: the pad shakes, clears and shows `why` (if any) in words,
    /// so a parent knows it was wrong and not a missed tap (UX review A1).
    case rejected(_ why: String?)
}

/// Big-button 4-digit PIN entry. A rejected PIN shakes, buzzes, clears and
/// says why. While `lockedUntil` is in the future the keys are disabled
/// and a countdown is shown; Cancel still works (UX review A2).
struct PinPadView: View {
    let title: String
    let subtitle: String
    var lockedUntil: Date?
    var onCancel: (() -> Void)?
    var onForgot: (() -> Void)?
    let onComplete: (String) -> PinVerdict

    private static let keySize: CGFloat = 84

    @State private var digits = ""
    @State private var shakes = 0
    /// Why the last PIN was rejected, until the next digit.
    @State private var rejection: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = lockedUntil.map { $0.timeIntervalSince(timeline.date) } ?? 0
            let locked = remaining > 0
            VStack(spacing: 32) {
                header(locked: locked, remaining: remaining)

                HStack(spacing: 20) {
                    ForEach(0..<PIN.length, id: \.self) { index in
                        Circle()
                            .fill(index < digits.count ? Color.primary : Color.clear)
                            .stroke(Color.primary, lineWidth: 2)
                            .frame(width: 22, height: 22)
                    }
                }
                .modifier(Shake(amount: CGFloat(shakes)))
                .animation(.default, value: shakes)
                .sensoryFeedback(.error, trigger: shakes)
                .accessibilityElement()
                .accessibilityLabel("\(digits.count) of \(PIN.length) digits entered")

                keys(locked: locked)

                if let onForgot {
                    Button("Forgot PIN?", action: onForgot)
                        .font(.headline)
                        .frame(minHeight: 44)
                }
            }
            .padding(40)
        }
        // A lockout starting (or a new one) discards any half-entered PIN.
        .onChange(of: lockedUntil) { digits = "" }
    }

    /// The title, and under it the subtitle, why the last PIN was wrong,
    /// or the lockout's countdown.
    private func header(locked: Bool, remaining: TimeInterval) -> some View {
        let line: String
        let colour: Color
        if locked {
            line = "Too many tries. Try again in \(Self.format(remaining))."
            colour = .orange
        } else if let rejection {
            line = rejection
            colour = .red
        } else {
            line = subtitle
            colour = .secondary
        }
        return VStack(spacing: 8) {
            Text(title).font(.largeTitle.bold())
            Text(line)
                .font(.title3)
                .foregroundStyle(colour)
                .multilineTextAlignment(.center)
                .monospacedDigit()
        }
    }

    /// The keypad. A lockout disables the digits and Delete, never Cancel.
    private func keys(locked: Bool) -> some View {
        Grid(horizontalSpacing: 20, verticalSpacing: 20) {
            ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { key in digitButton(key, locked: locked) }
                }
            }
            GridRow {
                cancelKey
                digitButton("0", locked: locked)
                deleteKey(locked: locked)
            }
        }
    }

    @ViewBuilder
    private var cancelKey: some View {
        if let onCancel {
            Button(action: onCancel) {
                Text("Cancel")
                    .font(.headline)
                    .frame(width: Self.keySize, height: Self.keySize)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
        } else {
            Color.clear.frame(width: Self.keySize, height: Self.keySize)
        }
    }

    private func deleteKey(locked: Bool) -> some View {
        Button {
            if !digits.isEmpty { digits.removeLast() }
        } label: {
            Image(systemName: "delete.left")
                .font(.title)
                .frame(width: Self.keySize, height: Self.keySize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel("Delete")
        .disabled(locked)
        .opacity(locked ? 0.4 : 1)
    }

    private func enter(_ key: String) {
        guard digits.count < PIN.length else { return }
        rejection = nil
        digits.append(key)
        guard digits.count == PIN.length else { return }
        if case .rejected(let why) = onComplete(digits) {
            shakes += 1
            digits = ""
            rejection = why
            if let why { AccessibilityNotification.Announcement(why).post() }
        }
    }

    private func digitButton(_ key: String, locked: Bool) -> some View {
        Button {
            enter(key)
        } label: {
            Text(key)
                .font(.largeTitle.weight(.semibold))
                .frame(width: Self.keySize, height: Self.keySize)
                .background(.background.secondary, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .opacity(locked ? 0.4 : 1)
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return total >= 60 ? String(format: "%d:%02d", total / 60, total % 60) : "\(total) s"
    }
}

/// Horizontal shake for a wrong PIN.
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 12 * sin(amount * .pi * 4), y: 0))
    }
}
