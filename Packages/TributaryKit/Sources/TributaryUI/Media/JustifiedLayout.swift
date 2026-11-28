import SwiftUI

/// Album layout: rows of tiles whose widths follow each item's aspect ratio and fill the width
/// exactly, similar to how Telegram arranges grouped media.
struct JustifiedLayout: Layout {
    let aspectRatios: [CGFloat]
    var spacing: CGFloat = 2
    var maxRowHeight: CGFloat = 520

    static func rowSizes(for count: Int) -> [Int] {
        switch count {
        case 0: []
        case 1: [1]
        case 2: [2]
        case 3: [1, 2]
        case 4: [1, 3]
        case 5: [2, 3]
        case 6: [3, 3]
        case 7: [2, 2, 3]
        case 8: [2, 3, 3]
        case 9: [3, 3, 3]
        case 10: [2, 2, 3, 3]
        default: stride(from: 0, to: count, by: 3).map { min(3, count - $0) }
        }
    }

    private func frames(width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var y: CGFloat = 0
        var start = 0
        for rowCount in Self.rowSizes(for: aspectRatios.count) {
            let ratios = aspectRatios[start..<min(start + rowCount, aspectRatios.count)]
            let available = width - spacing * CGFloat(ratios.count - 1)
            let height = min(available / max(ratios.reduce(0, +), 0.01), maxRowHeight)
            let totalRatio = ratios.reduce(0, +)
            var x: CGFloat = 0
            for ratio in ratios {
                let tileWidth = available * ratio / totalRatio
                frames.append(CGRect(x: x, y: y, width: tileWidth, height: height))
                x += tileWidth + spacing
            }
            y += height + spacing
            start += rowCount
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        let height = frames(width: width).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in frames(width: bounds.width).enumerated() where index < subviews.count {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}
