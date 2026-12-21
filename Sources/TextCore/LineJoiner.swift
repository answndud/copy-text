import Foundation

/// One line of recognized text with its box in image coordinates
/// (origin at the top-left, y grows downward; any unit, as long as all lines share it).
public struct OCRLine: Equatable {
    public var text: String
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(text: String, minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.text = text
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public var height: Double { maxY - minY }
    public var midY: Double { (minY + maxY) / 2 }
}

public enum LineJoiner {
    /// Lines as they appear on screen, one per row.
    public static func raw(_ lines: [OCRLine]) -> String {
        rows(lines).map { $0.text }.joined(separator: "\n")
    }

    /// Lines wrapped inside a paragraph are joined into one; paragraph breaks and list items keep their own line.
    public static func joined(_ lines: [OCRLine]) -> String {
        let rows = rows(lines).filter { !$0.text.isEmpty }
        guard let first = rows.first else { return "" }

        let lineHeight = median(rows.map(\.height))
        let left = rows.map(\.minX).min() ?? 0
        let right = rows.map(\.maxX).max() ?? 0
        let fullWidth = right - left
        // Vision's box heights vary a lot, so line spacing is measured between row centers.
        // The tightest spacing in the selection is taken as the normal spacing inside a paragraph.
        let pitches = zip(rows, rows.dropFirst()).map { $1.midY - $0.midY }
        let normalPitch = pitches.filter { $0 > 0.5 * lineHeight }.min() ?? 0

        var out = first.text
        for (prev, cur) in zip(rows, rows.dropFirst()) {
            if startsNewParagraph(prev: prev, cur: cur, lineHeight: lineHeight, normalPitch: normalPitch,
                                  left: left, fullWidth: fullWidth) {
                out += "\n" + cur.text
            } else {
                out = join(out, cur.text)
            }
        }
        return out
    }

    // MARK: - Rows

    /// Groups boxes that sit on the same row (e.g. table cells) and orders rows top to bottom.
    static func rows(_ lines: [OCRLine]) -> [OCRLine] {
        let sorted = lines
            .map { line -> OCRLine in
                var l = line
                l.text = normalizeSpaces(l.text)
                return l
            }
            .sorted { $0.midY < $1.midY }

        var rows: [[OCRLine]] = []
        for line in sorted {
            if let last = rows.last, let anchor = last.first, sameRow(anchor, line) {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { cells in
            let ordered = cells.sorted { $0.minX < $1.minX }
            return OCRLine(
                text: ordered.map(\.text).filter { !$0.isEmpty }.joined(separator: " "),
                minX: ordered.map(\.minX).min()!,
                minY: ordered.map(\.minY).min()!,
                maxX: ordered.map(\.maxX).max()!,
                maxY: ordered.map(\.maxY).max()!
            )
        }
    }

    static func sameRow(_ a: OCRLine, _ b: OCRLine) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap > 0.5 * min(a.height, b.height)
    }

    // MARK: - Paragraph rules

    static func startsNewParagraph(prev: OCRLine, cur: OCRLine, lineHeight: Double, normalPitch: Double,
                                   left: Double, fullWidth: Double) -> Bool {
        // Spacing clearly wider than between lines of the same paragraph.
        if normalPitch > 0, cur.midY - prev.midY > 1.3 * normalPitch { return true }

        // A whole blank line, which also covers a selection of only two lines.
        if cur.minY - prev.maxY > 1.0 * lineHeight { return true }

        // A clearly different font size, such as a heading followed by body text.
        let ratio = max(prev.height, cur.height) / max(min(prev.height, cur.height), 0.0001)
        if ratio > 1.6 { return true }

        // A list item.
        if isListItem(cur.text) { return true }

        // The previous line ends a sentence well before the right edge: the last line of a paragraph.
        if endsSentence(prev.text), fullWidth > 0, prev.maxX < left + 0.8 * fullWidth { return true }

        return false
    }

    private static let listPattern = try! NSRegularExpression(pattern:
        #"^(?:[•·∙◦▪▫■□●○◆◇►▶➢➤✓✔※*\-–—]\s|\d{1,3}[.)]\s|\(\d{1,3}\)\s|[①-⑳]|[가-하][.)]\s|[a-zA-Z][.)]\s)"#)

    static func isListItem(_ text: String) -> Bool {
        listPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func endsSentence(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return ".!?。…:;\"”’)".contains(last)
    }

    // MARK: - Joining

    static func join(_ head: String, _ tail: String) -> String {
        // "infor-" + "mation" → "information"
        if head.hasSuffix("-"),
           let beforeHyphen = head.dropLast().last, beforeHyphen.isLetter, beforeHyphen.isASCII,
           let firstTail = tail.first, firstTail.isLowercase, firstTail.isASCII {
            return String(head.dropLast()) + tail
        }
        return head + " " + tail
    }

    static func normalizeSpaces(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }

    static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
