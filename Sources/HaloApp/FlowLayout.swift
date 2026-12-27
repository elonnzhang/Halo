import SwiftUI
import HaloUI

/// Left-to-right row of chips that wraps onto new rows instead of scrolling.
/// The wrap rules live in `FlowGeometry` (HaloUI) so they are unit-tested;
/// this type only feeds it the children's ideal sizes and places the result.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let clampedProposalWidth = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil }
        let result = arrange(clampedProposalWidth ?? .infinity, subviews)
        let width = clampedProposalWidth ?? result.size.width
        return CGSize(width: width, height: result.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(bounds.width, subviews)
        for (subview, frame) in zip(subviews, result.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> FlowGeometry.Result {
        let clampedWidth: CGFloat? = maxWidth.isFinite ? max(0, maxWidth) : nil
        let sizes = subviews.map { subview -> CGSize in
            let ideal = subview.sizeThatFits(.unspecified)
            if let clampedWidth, ideal.width > clampedWidth {
                return subview.sizeThatFits(ProposedViewSize(width: clampedWidth, height: nil))
            }
            return ideal
        }
        return FlowGeometry.layout(
            sizes: sizes,
            maxWidth: clampedWidth ?? .infinity,
            spacing: spacing,
            lineSpacing: lineSpacing
        )
    }
}
