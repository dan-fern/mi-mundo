import SwiftData
import SwiftUI

/// A child's home: the explore worldview (requirements §3.1), with their
/// name, attendance gauge, streak and points (the rewards shop) floating
/// on top. Their avatar and name open their personal board (§3.6).
struct ChildHomeView: View {
    let child: Profile
    let onSwitchPlayer: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingSwitch = false
    @State private var shopping = false
    @State private var showingBoard = false
    @State private var playing: QuizSet?

    var body: some View {
        ExploreMapView(profileID: child.id) { topBar }
            // A kid opening the app on a new day moves the queue on, even if
            // no parent looks at it.
            .onAppear { QuizQueue.refresh(in: context) }
            .sheet(isPresented: $shopping) { RewardShopView(kid: child) }
            .sheet(isPresented: $showingBoard) { PersonalBoardView(kid: child) }
            .fullScreenCover(item: $playing) { QuizPlayView(quiz: $0, profile: child) }
    }

    /// Everything fits in landscape; on a narrow screen (portrait, big text)
    /// the name and streak words go, keeping the star and number.
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            barContent(compact: false)
            barContent(compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func barContent(compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 14) {
            boardButton(compact: compact)
            WithAttendance(childID: child.id) { summary in
                AttendanceGauge(summary: summary)
                if summary.streak > 1 {
                    // When space is short, just the star and the number.
                    Label {
                        Text(compact || typeSize.isAccessibilitySize
                             ? StreakWords.short(summary.streak) : StreakWords.long(summary.streak))
                    } icon: {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }
                    .font(.headline)
                    .accessibilityLabel(StreakWords.spoken(summary.streak))
                }
            }
            TodayQuizButton(profile: child, compact: compact) { playing = $0 }
            PointsButton(kid: child, compact: compact) { shopping = true }
            Button {
                confirmingSwitch = true
            } label: {
                Image(systemName: "person.2.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Switch player")
            // Attached to the button so on iPad the popover points at it.
            .confirmationDialog("Switch player?", isPresented: $confirmingSwitch, titleVisibility: .visible) {
                Button("Switch player", action: onSwitchPlayer)
            } message: {
                Text("\(child.name)'s map will stay right where it is.")
            }
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        // Full size or not at all, so ViewThatFits can tell when it fits.
        .fixedSize(horizontal: !compact, vertical: false)
    }

    /// The kid's avatar and name: their own board. The sheet's state lives
    /// in this view, not the button, which exists once per layout.
    private func boardButton(compact: Bool) -> some View {
        Button {
            showingBoard = true
        } label: {
            HStack(spacing: compact ? 10 : 14) {
                ProfileAvatar(emoji: child.emoji, size: compact ? 44 : 52)
                    // A small trophy says "there's something to open here".
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: BoardWords.pointsSymbol)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.orange, in: .circle)
                            .offset(x: 4, y: 4)
                    }
                if !compact {
                    Text(child.name).font(.title2.bold()).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(child.name), \(BoardWords.title)")
        .accessibilityHint("Shows your points, days and best countries")
        .accessibilityIdentifier("boardButton")
    }
}
