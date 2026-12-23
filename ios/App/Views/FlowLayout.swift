import SwiftUI

/// Small things in a row that go on in the next one when the width is used up (the tags on the page of a document).
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    /// Where each of them begins, and the size of all; one that is wider than the row gets the whole row.
    static func arrange(_ sizes: [CGSize], spacing: CGFloat, width: CGFloat) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var (x, y, row, widest) = (CGFloat.zero, CGFloat.zero, CGFloat.zero, CGFloat.zero)
        for size in sizes {
            let own = min(size.width, width)
            if x > 0, x + own > width {
                (x, y) = (0, y + row + spacing)
                row = 0
            }
            places.append(CGPoint(x: x, y: y))
            widest = max(widest, x + own)
            row = max(row, size.height)
            x += own + spacing
        }
        return (places, CGSize(width: widest, height: y + row))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        Self.arrange(sizes(subviews, proposal.width), spacing: spacing, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let sizes = sizes(subviews, bounds.width)
        for (index, place) in Self.arrange(sizes, spacing: spacing, width: bounds.width).places.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y),
                                  proposal: ProposedViewSize(width: min(sizes[index].width, bounds.width), height: sizes[index].height))
        }
    }

    private func sizes(_ subviews: Subviews, _ width: CGFloat?) -> [CGSize] {
        subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            guard let width, size.width > width else { return size }
            return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }
}
