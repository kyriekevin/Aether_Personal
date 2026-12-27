import SwiftUI

/// Lays subviews left-to-right and wraps onto a new line when the next subview would exceed the
/// proposed width, so filter chips stay fully visible without horizontal clipping at large text sizes.
struct WrappingRowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    private struct Placement {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    private struct Arrangement {
        var placements: [Placement]
        var size: CGSize
    }

    private func measure(_ subview: LayoutSubview, maxWidth: CGFloat?) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        if let maxWidth, maxWidth > 0, ideal.width > maxWidth {
            return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
        return ideal
    }

    private func arrange(subviews: Subviews, maxWidth: CGFloat?) -> Arrangement {
        let limit = maxWidth ?? .greatestFiniteMagnitude
        var placements: [Placement] = []
        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = measure(subview, maxWidth: maxWidth)
            if cursorX > 0 && cursorX + horizontalSpacing + size.width > limit {
                widestRow = max(widestRow, cursorX)
                cursorX = 0
                cursorY += rowHeight + verticalSpacing
                rowHeight = 0
            } else if cursorX > 0 {
                cursorX += horizontalSpacing
            }
            placements.append(Placement(index: index, origin: CGPoint(x: cursorX, y: cursorY), size: size))
            cursorX += size.width
            rowHeight = max(rowHeight, size.height)
        }
        widestRow = max(widestRow, cursorX)
        return Arrangement(
            placements: placements,
            size: CGSize(width: widestRow, height: cursorY + rowHeight)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews: subviews, maxWidth: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = proposal.width ?? bounds.width
        let arrangement = arrange(subviews: subviews, maxWidth: width > 0 ? width : nil)
        for placement in arrangement.placements {
            subviews[placement.index].place(
                at: CGPoint(x: bounds.minX + placement.origin.x, y: bounds.minY + placement.origin.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(placement.size)
            )
        }
    }
}
