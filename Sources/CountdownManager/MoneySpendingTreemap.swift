import CoreGraphics

package enum MoneySpendingTreemap {
    package struct Tile: Equatable {
        package let index: Int
        package let frame: CGRect
        package let toneIndex: Int
    }

    package static func tiles<Amount: BinaryInteger>(amounts: [Amount], size: CGSize) -> [Tile] {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return [] }
        let indices = amounts.indices.filter { amounts[$0] > 0 }.sorted {
            if amounts[$0] == amounts[$1] { return $0 < $1 }
            return amounts[$0] > amounts[$1]
        }
        let weights = indices.map { CGFloat(amounts[$0]) }
        let remainingWeights = suffixTotals(weights[...])
        var remaining = CGRect(origin: .zero, size: size)
        var tiles: [Tile] = []
        tiles.reserveCapacity(indices.count)

        var start = 0
        while start < weights.count {
            let splitsWidth = remaining.width >= remaining.height
            let total = remainingWeights[start]
            let end = stripEnd(startingAt: start, weights: weights, total: total, in: remaining)
            let stripWeights = suffixTotals(weights[start..<end])
            var strip: CGRect
            (strip, remaining) = split(remaining, leading: stripWeights[0], trailing: remainingWeights[end],
                                       total: total, splitsWidth: splitsWidth)
            for (offset, index) in (start..<end).enumerated() {
                let frame: CGRect
                (frame, strip) = split(strip, leading: weights[index], trailing: stripWeights[offset + 1],
                                       total: stripWeights[offset], splitsWidth: !splitsWidth)
                let tone = toneIndex(for: frame, after: tiles.suffix(12), preferred: index % 3)
                tiles.append(Tile(index: indices[index], frame: frame, toneIndex: tone))
            }
            start = end
        }
        return tiles
    }

    private static func suffixTotals(_ weights: ArraySlice<CGFloat>) -> [CGFloat] {
        var totals = [CGFloat](repeating: 0, count: weights.count + 1)
        for (offset, weight) in weights.reversed().enumerated() {
            let index = weights.count - offset - 1
            totals[index] = weight + totals[index + 1]
        }
        return totals
    }

    private static func stripEnd(startingAt start: Int, weights: [CGFloat], total: CGFloat, in frame: CGRect) -> Int {
        let short = min(frame.width, frame.height)
        guard short > 0 else { return weights.count }
        let aspect = max(frame.width, frame.height) / short
        let largestShare = weights[start] / total
        var stripShare = largestShare
        var score = worstAspect(stripShare: stripShare, largestShare: largestShare, smallestShare: largestShare, aspect: aspect)
        var end = start + 1
        while end < weights.count {
            let smallestShare = weights[end] / total
            let nextShare = stripShare + smallestShare
            let nextScore = worstAspect(stripShare: nextShare, largestShare: largestShare, smallestShare: smallestShare, aspect: aspect)
            guard nextScore <= score else { break }
            stripShare = nextShare
            score = nextScore
            end += 1
        }
        return end
    }

    private static func worstAspect(stripShare: CGFloat, largestShare: CGFloat, smallestShare: CGFloat, aspect: CGFloat) -> CGFloat {
        let scaledShare = aspect * stripShare * stripShare
        return max(scaledShare / smallestShare, largestShare / scaledShare)
    }

    private static func split(
        _ frame: CGRect, leading: CGFloat, trailing: CGFloat, total: CGFloat, splitsWidth: Bool
    ) -> (CGRect, CGRect) {
        let length = splitsWidth ? frame.width : frame.height
        let firstLength = length * min(1, leading / total)
        // Sum the trailing weights separately so small expenses survive a much larger neighbor.
        let tailLength = length * min(1, trailing / total)
        if splitsWidth {
            return (CGRect(x: frame.minX, y: frame.minY, width: firstLength, height: frame.height),
                    CGRect(x: frame.minX + firstLength, y: frame.minY, width: tailLength, height: frame.height))
        }
        return (CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: firstLength),
                CGRect(x: frame.minX, y: frame.minY + firstLength, width: frame.width, height: tailLength))
    }

    private static func toneIndex(for frame: CGRect, after neighbors: ArraySlice<Tile>, preferred: Int) -> Int {
        // Prefer different tones on recent shared edges while bounding work on unusually busy days.
        var sharedEdges: [CGFloat] = [0, 0, 0]
        for neighbor in neighbors {
            sharedEdges[neighbor.toneIndex] += sharedEdge(between: frame, and: neighbor.frame)
        }
        return (0..<3).reduce(preferred) { sharedEdges[$1] < sharedEdges[$0] ? $1 : $0 }
    }

    private static func sharedEdge(between first: CGRect, and second: CGRect) -> CGFloat {
        if meets(first.minX, second.maxX) || meets(first.maxX, second.minX) {
            return max(0, min(first.maxY, second.maxY) - max(first.minY, second.minY))
        }
        if meets(first.minY, second.maxY) || meets(first.maxY, second.minY) {
            return max(0, min(first.maxX, second.maxX) - max(first.minX, second.minX))
        }
        return 0
    }

    private static func meets(_ first: CGFloat, _ second: CGFloat) -> Bool {
        abs(first - second) <= max(first, second).ulp * 4
    }
}
