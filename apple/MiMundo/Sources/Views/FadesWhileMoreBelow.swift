import SwiftUI

extension View {
    /// For a card's scrolling part: it fades out at the bottom, with a small
    /// arrow, while there is more below, or the card would look complete with
    /// some of it out of sight.
    ///
    /// - Parameter bottomPadding: the padding under the last thing in the
    ///   content, which isn't worth an arrow on its own.
    /// - Parameter arrowRoom: a strip at the bottom left empty for the arrow,
    ///   for content that would otherwise hide it (lines of text).
    func fadesWhileMoreBelow(bottomPadding: CGFloat, arrowRoom: CGFloat = 0) -> some View {
        modifier(FadesWhileMoreBelow(bottomPadding: bottomPadding, arrowRoom: arrowRoom))
    }
}

private struct FadesWhileMoreBelow: ViewModifier {
    let bottomPadding: CGFloat
    let arrowRoom: CGFloat
    @State private var moreBelow = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { [bottomPadding] scroll in
                scroll.contentSize.height - scroll.visibleRect.maxY > bottomPadding + 1
            } action: { _, more in
                moreBelow = more
            }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: moreBelow ? 48 : 0)
                    Color.clear
                        .frame(height: moreBelow ? arrowRoom : 0)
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
    }
}
