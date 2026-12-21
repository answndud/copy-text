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
    /// Lines as they appear on screen, one per row; side-by-side text columns are read one after the other.
    public static func raw(_ lines: [OCRLine]) -> String {
        blocks(lines)
            .map { rows($0).map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Lines wrapped inside a paragraph are joined into one; paragraph breaks and list items keep their own line.
    /// `isWord` answers whether an English word exists, to tell a wrap hyphen ("recog-nition") from a real one
    /// ("well-known"); without it every line-end hyphen is kept.
    public static func joined(_ lines: [OCRLine], isWord: ((String) -> Bool)? = nil) -> String {
        blocks(lines)
            .map { joinBlock($0, isWord: isWord) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func joinBlock(_ lines: [OCRLine], isWord: ((String) -> Bool)?) -> String {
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

        let breaks = zip(rows, rows.dropFirst()).map { prev, cur in
            startsNewParagraph(prev: prev, cur: cur, lineHeight: lineHeight, normalPitch: normalPitch,
                               left: left, fullWidth: fullWidth)
        }
        // Lines wrapped by character rather than by word all run to the right edge.
        let wrapped = zip(rows, breaks).filter { !$1 }.map(\.0)
        let reachesEdge = { (row: OCRLine) in row.maxX >= right - 0.6 * lineHeight }
        let packed = wrapped.count >= 2 && Double(wrapped.filter(reachesEdge).count) >= 0.8 * Double(wrapped.count)

        var out = first.text
        for (index, (prev, cur)) in zip(rows, rows.dropFirst()).enumerated() {
            if breaks[index] {
                out += "\n" + cur.text
            } else {
                let midWord = packed && reachesEdge(prev) && splitsKoreanWord(prev.text, cur.text)
                out = join(out, cur.text, midWord: midWord, isWord: isWord)
            }
        }
        return out
    }

    // MARK: - Columns

    /// Splits side-by-side text columns (a two-column PDF page) so each is read top to bottom.
    /// Lines spanning most of the width, such as a title, come before or after the columns.
    /// Anything else, including tables, stays one block.
    static func blocks(_ lines: [OCRLine]) -> [[OCRLine]] {
        guard lines.count >= 4 else { return [lines] }
        let lineHeight = median(lines.map(\.height))
        let left = lines.map(\.minX).min()!
        let width = lines.map(\.maxX).max()! - left

        let spanning = lines.filter { $0.maxX - $0.minX > 0.6 * width }
        let narrow = lines.filter { $0.maxX - $0.minX <= 0.6 * width }

        // Horizontal ranges covered by text; a gap wider than most of a line height is a gutter.
        var segments: [(minX: Double, maxX: Double)] = []
        for line in narrow.sorted(by: { $0.minX < $1.minX }) {
            if let last = segments.last, line.minX <= last.maxX + 0.8 * lineHeight {
                segments[segments.count - 1].maxX = max(last.maxX, line.maxX)
            } else {
                segments.append((line.minX, line.maxX))
            }
        }
        guard segments.count >= 2 else { return [lines] }

        let columns = segments.map { seg in narrow.filter { $0.minX >= seg.minX && $0.maxX <= seg.maxX } }
        // Table cells are short; columns of running text have long lines.
        let isText = columns.allSatisfy { column in
            column.count >= 2 && median(column.map { Double($0.text.count) }) >= 12
        }
        guard isText else { return [lines] }

        let top = narrow.map(\.minY).min()!
        let above = spanning.filter { $0.midY < top }
        let below = spanning.filter { $0.midY >= top }
        return ([above] + columns + [below]).filter { !$0.isEmpty }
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

    static func join(_ head: String, _ tail: String, midWord: Bool = false, isWord: ((String) -> Bool)? = nil) -> String {
        if midWord { return head + tail }

        // A line ending in a hyphen right after a letter: "recog-" + "nition", or "well-" + "known".
        if head.hasSuffix("-"), let beforeHyphen = head.dropLast().last, beforeHyphen.isLetter,
           let firstTail = tail.first, firstTail.isLetter {
            let headWord = head.dropLast().reversed().prefix { $0.isLetter }.reversed()
            let tailWord = tail.prefix { $0.isLetter }
            if firstTail.isLowercase, let isWord, isWord(String(headWord) + tailWord) {
                return String(head.dropLast()) + tail
            }
            return head + tail
        }
        return head + " " + tail
    }

    /// Final syllables that usually end a Korean word (particles, endings, common short words).
    /// A line ending in one of them was most likely wrapped at a space.
    private static let wordFinalSyllables = Set("은는이가을를에의도로와과고며서다요면나만께게지니데듯함음임됨것수때중후전및등들더또즉각")

    /// Both sides are Hangul and the line does not end in a typical word ending: "복사" + "하는".
    static func splitsKoreanWord(_ head: String, _ tail: String) -> Bool {
        guard let last = head.last, let first = tail.first, isHangul(last), isHangul(first) else { return false }
        return !wordFinalSyllables.contains(last)
    }

    static func isHangul(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) }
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
