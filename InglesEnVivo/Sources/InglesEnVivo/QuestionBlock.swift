import SwiftUI

/// Collapse the measured height, including the gap underneath the question. In the floating
/// panel this also lets AppKit follow the intermediate heights while the top stays fixed.
struct QuestionBlock<Content: View>: View {
    let visible: Bool
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CollapsingLayout(fraction: visible ? 1 : 0) {
            content()
                .opacity(visible ? 1 : 0)
        }
        .clipped()
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: visible)
    }
}

private struct CollapsingLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * fraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                              proposal: .init(width: bounds.width, height: nil))
    }
}
