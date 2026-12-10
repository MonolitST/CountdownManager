import CoreGraphics
import CountdownCore

package enum MoneySpendingTreemap {
    package struct Tile: Equatable {
        package let index: Int
        package let frame: CGRect
        package let toneIndex: Int
    }

    package static func tiles<Amount: BinaryInteger>(amounts: [Amount], size: CGSize) -> [Tile] {
        guard isUsableCanvas(size) else { return [] }
        let indices = amounts.indices.filter { amounts[$0] > 0 }.sorted {
            if amounts[$0] == amounts[$1] { return $0 < $1 }
            return amounts[$0] > amounts[$1]
        }
        let weights = indices.map { CGFloat(amounts[$0]) }
        var tiles: [Tile] = []
        tiles.reserveCapacity(indices.count)
        appendPackedTiles(indices: indices, weights: weights, in: CGRect(origin: .zero, size: size), to: &tiles)
        return tiles
    }

    // The caller supplies consecutive entries for each chronological bucket.
    // The map reads top to bottom within a column and then moves to the next column.
    package static func mosaicTiles<Bucket: Equatable>(
        entries: [(amount: Int64, kind: MoneyOperation.Kind, bucket: Bucket)], size: CGSize
    ) -> [Tile] {
        guard isUsableCanvas(size) else { return [] }
        let indices = entries.indices.filter { entries[$0].amount > 0 }
        let kindTotals = indices.reduce(into: [MoneyOperation.Kind: CGFloat]()) { totals, index in
            let entry = entries[index]
            totals[entry.kind, default: 0] += CGFloat(entry.amount)
        }
        // Each active kind contributes one unit of weight, irrespective of its currency total.
        let weights = indices.map { index in
            let entry = entries[index]
            return CGFloat(entry.amount) / kindTotals[entry.kind, default: 1]
        }
        var buckets: [WeightedBucket] = []
        var start = 0
        while start < indices.count {
            let bucket = entries[indices[start]].bucket
            let end = indices[(start + 1)...].firstIndex { entries[$0].bucket != bucket } ?? indices.endIndex
            let order = (start..<end).sorted {
                if weights[$0] == weights[$1] { return $0 < $1 }
                return weights[$0] > weights[$1]
            }
            buckets.append(WeightedBucket(indices: order.map { indices[$0] }, weights: order.map { weights[$0] }))
            start = end
        }
        return layoutMosaic(buckets, size: size, tileCount: indices.count)
    }

    private struct WeightedBucket {
        let indices: [Int]
        let weights: [CGFloat]
        let total: CGFloat

        init(indices: [Int], weights: [CGFloat]) {
            self.indices = indices
            self.weights = weights
            total = weights.reduce(0, +)
        }
    }

    private static func layoutMosaic(_ buckets: [WeightedBucket], size: CGSize, tileCount: Int) -> [Tile] {
        let bucketWeights = buckets.map(\.total)
        let remainingWeights = suffixTotals(bucketWeights[...])
        let columnEnds = mosaicColumnEnds(bucketWeights, total: remainingWeights[0], size: size)
        var remaining = CGRect(origin: .zero, size: size)
        var tiles: [Tile] = []
        tiles.reserveCapacity(tileCount)

        var start = 0
        while start < buckets.count {
            let end = columnEnds[start]
            let columnWeights = suffixTotals(bucketWeights[start..<end])
            var column: CGRect
            (column, remaining) = split(remaining, leading: columnWeights[0], trailing: remainingWeights[end],
                                        total: remainingWeights[start], splitsWidth: true)
            for (offset, index) in (start..<end).enumerated() {
                let bucket = buckets[index]
                let frame: CGRect
                (frame, column) = split(column, leading: bucket.total, trailing: columnWeights[offset + 1],
                                        total: columnWeights[offset], splitsWidth: false)
                appendMosaicBucket(bucket, in: frame, to: &tiles)
            }
            start = end
        }
        return tiles
    }

    private static func mosaicColumnEnds(_ weights: [CGFloat], total: CGFloat, size: CGSize) -> [Int] {
        // Price close-to-square period frames and a readable short side. Limiting each
        // column to six neighboring periods keeps the look-ahead bounded on long histories.
        let maxPeriodsPerColumn = 6
        var next = weights.indices.map { $0 + 1 }
        var loss = [CGFloat](repeating: .infinity, count: weights.count + 1)
        loss[weights.count] = 0
        for start in weights.indices.reversed() {
            var weight: CGFloat = 0
            for end in (start + 1)...min(start + maxPeriodsPerColumn, weights.count) {
                weight += weights[end - 1]
                let width = size.width * (weight / total)
                var score = loss[end] + 0.1
                for index in start..<end {
                    let height = size.height * (weights[index] / weight)
                    score += mosaicFrameLoss(width: width, height: height)
                }
                if score < loss[start] {
                    loss[start] = score
                    next[start] = end
                }
            }
        }
        return next
    }

    private static func mosaicFrameLoss(width: CGFloat, height: CGFloat) -> CGFloat {
        let targetShortSide: CGFloat = 38
        let aspect = log2(width) - log2(height)
        let shortfall = max(0, targetShortSide - min(width, height)) / targetShortSide
        return aspect * aspect + 4 * shortfall * shortfall
    }

    private static func appendMosaicBucket(_ bucket: WeightedBucket, in frame: CGRect, to tiles: inout [Tile]) {
        if bucket.indices.count == 2 {
            let (first, second) = split(frame, leading: bucket.weights[0], trailing: bucket.weights[1],
                                        total: bucket.total, splitsWidth: frame.height <= frame.width * 1.35)
            appendTile(index: bucket.indices[0], frame: first, to: &tiles)
            appendTile(index: bucket.indices[1], frame: second, to: &tiles)
        } else {
            appendPackedTiles(indices: bucket.indices, weights: bucket.weights, in: frame, to: &tiles)
        }
    }

    private static func isUsableCanvas(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func appendPackedTiles(indices: [Int], weights: [CGFloat], in frame: CGRect, to tiles: inout [Tile]) {
        let remainingWeights = suffixTotals(weights[...])
        var remaining = frame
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
                appendTile(index: indices[index], frame: frame, to: &tiles)
            }
            start = end
        }
    }

    private static func appendTile(index: Int, frame: CGRect, to tiles: inout [Tile]) {
        let tone = toneIndex(for: frame, after: tiles.suffix(12), preferred: tiles.count % 3)
        tiles.append(Tile(index: index, frame: frame, toneIndex: tone))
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
