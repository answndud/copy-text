import Foundation

/// Splits a large image into overlapping tiles and puts the lines recognized in each back together.
/// Here a line is the list of its words, each with its own box in whole-image coordinates.
public enum Tiles {
    /// Boxes of the same word differ by a few pixels between tiles; words this close to a seam are taken
    /// from both sides and the copy is dropped.
    static let margin = 8.0

    public static func ranges(length: Int, maxTile: Int, overlap: Int) -> [Range<Int>] {
        guard length > maxTile else { return [0..<length] }
        let step = maxTile - overlap
        let count = (length - overlap + step - 1) / step
        let size = (length + (count - 1) * overlap + count - 1) / count
        return (0..<count).map { i in
            let start = i * (size - overlap)
            return start..<min(start + size, length)
        }
    }

    /// The middle of each overlap: a word belongs to the tile on whose side its center lies.
    public static func seams(_ ranges: [Range<Int>]) -> [Double] {
        zip(ranges, ranges.dropFirst()).map { Double($0.upperBound + $1.lowerBound) / 2 }
    }

    /// Side-by-side tiles: a line cut by a seam becomes one line again.
    public static func mergeColumns(_ tiles: [[[OCRLine]]], seams: [Double]) -> [[OCRLine]] {
        var merged: [[OCRLine]] = []
        for (index, tile) in tiles.enumerated() {
            let low = index == 0 ? -Double.infinity : seams[index - 1] - margin
            let high = index < seams.count ? seams[index] + margin : .infinity
            var taken = Set<Int>()
            var added: [[OCRLine]] = []
            for line in tile {
                var words = line.filter { (low...high).contains(($0.minX + $0.maxX) / 2) }
                guard let first = words.first else { continue }
                // The part of this line that the tiles to the left already contain.
                let left = merged.indices.first { i in
                    guard !taken.contains(i), let last = merged[i].last, LineJoiner.sameRow(last, first) else { return false }
                    return first.minX - last.maxX < first.height && first.maxX > last.minX
                }
                guard let left else {
                    added.append(words)
                    continue
                }
                if overlapsHorizontally(merged[left].last!, first) { words.removeFirst() }
                merged[left] += words
                taken.insert(left)
            }
            merged += added
        }
        return merged
    }

    /// Stacked tiles, each already merged across its columns.
    public static func mergeRows(_ strips: [[[OCRLine]]], seams: [Double]) -> [OCRLine] {
        var merged: [OCRLine] = []
        for (index, strip) in strips.enumerated() {
            let low = index == 0 ? -Double.infinity : seams[index - 1] - margin
            let high = index < seams.count ? seams[index] + margin : .infinity
            let lines = strip.map(OCRLine.init(words:)).filter { (low...high).contains($0.midY) }
            merged += lines.filter { line in
                !merged.contains { LineJoiner.sameRow($0, line) && overlapsHorizontally($0, line) }
            }
        }
        return merged
    }

    private static func overlapsHorizontally(_ a: OCRLine, _ b: OCRLine) -> Bool {
        min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.5 * min(a.maxX - a.minX, b.maxX - b.minX)
    }
}

extension OCRLine {
    /// One line from its words; `words` must not be empty.
    public init(words: [OCRLine]) {
        self.init(text: words.map(\.text).joined(separator: " "),
                  minX: words.map(\.minX).min()!, minY: words.map(\.minY).min()!,
                  maxX: words.map(\.maxX).max()!, maxY: words.map(\.maxY).max()!)
    }

    public func offsetBy(x: Double, y: Double) -> OCRLine {
        OCRLine(text: text, minX: minX + x, minY: minY + y, maxX: maxX + x, maxY: maxY + y)
    }
}
