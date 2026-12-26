import Foundation

/// One line of recognized text with its box in image coordinates
/// (origin at the top-left, y grows downward; any unit, as long as all lines share it).
public struct OCRLine: Equatable, Codable {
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
    /// Lines as they appear on screen, one per row and indented as on screen;
    /// side-by-side text columns are read one after the other.
    public static func raw(_ lines: [OCRLine]) -> String {
        blocks(lines)
            .map { indented(rows($0).filter { !$0.text.isEmpty }).joined(separator: "\n") }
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
        let cells = rowCells(lines)
        let rows = cells.map(OCRLine.init(words:))
        guard let first = rows.first else { return "" }

        let lineHeight = median(rows.map(\.height))
        let left = rows.map(\.minX).min() ?? 0
        let right = rows.map(\.maxX).max() ?? 0
        let fullWidth = right - left
        // Vision's box heights vary a lot, so line spacing is measured between row centers.
        // The tightest spacing in the selection is taken as the normal spacing inside a paragraph.
        let pitches = zip(rows, rows.dropFirst()).map { $1.midY - $0.midY }
        let normalPitch = pitches.filter { $0 > 0.5 * lineHeight }.min() ?? 0

        // Rows with wide gaps between their cells; two or more of them make a table, whose rows stay apart.
        var tabular = cells.map { row in zip(row, row.dropFirst()).contains { $1.minX - $0.maxX > lineHeight } }
        if tabular.filter({ $0 }).count < 2 { tabular = tabular.map { _ in false } }

        // A selection only a few characters wide is a menu or a list of labels, not wrapped text.
        let isNarrow = fullWidth < 6 * lineHeight

        let breaks = rows.indices.dropFirst().map { i in
            isNarrow || tabular[i - 1] || tabular[i]
                || startsNewParagraph(prev: rows[i - 1], cur: rows[i], lineHeight: lineHeight, normalPitch: normalPitch,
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
                if reachesEdge(prev), splitsURL(prev.text, cur.text) {
                    out += cur.text
                    continue
                }
                let midWord = packed && reachesEdge(prev) && splitsKoreanWord(prev.text, cur.text)
                out = join(out, cur.text, midWord: midWord, isWord: isWord)
            }
        }
        return out
    }

    // MARK: - Columns

    /// Splits side-by-side text columns (a two-column PDF page) so each is read top to bottom.
    /// Lines spanning most of the width, such as a title, separate the columns above them from those below.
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

        let columns = { (lines: [OCRLine]) in
            segments.map { seg in lines.filter { $0.minX >= seg.minX && $0.maxX <= seg.maxX } }
        }
        // Table cells are short; columns of running text have long lines.
        let isText = columns(narrow).allSatisfy { column in
            column.count >= 2 && median(column.map { Double($0.text.count) }) >= 12
        }
        guard isText else { return [lines] }

        // From top to bottom: runs of spanning lines, and between them the columns, each read on its own.
        var result: [[OCRLine]] = []
        var titles: [OCRLine] = []
        var below = narrow
        for title in spanning.sorted(by: { $0.midY < $1.midY }) {
            let above = below.filter { $0.midY < title.midY }
            below.removeAll { $0.midY < title.midY }
            if !above.isEmpty {
                result += [titles] + columns(above)
                titles = []
            }
            titles.append(title)
        }
        result += [titles] + columns(below)
        return result.filter { !$0.isEmpty }
    }

    // MARK: - Rows

    /// Boxes that sit on the same row (e.g. table cells) merged into one line, rows ordered top to bottom.
    static func rows(_ lines: [OCRLine]) -> [OCRLine] {
        rowCells(lines).map(OCRLine.init(words:))
    }

    /// The same rows as separate cells, ordered left to right. Boxes without text are left out.
    static func rowCells(_ lines: [OCRLine]) -> [[OCRLine]] {
        let sorted = lines
            .map { line -> OCRLine in
                var l = line
                l.text = normalizeSpaces(l.text)
                return l
            }
            .filter { !$0.text.isEmpty }
            .sorted { $0.midY < $1.midY }

        var rows: [[OCRLine]] = []
        for line in sorted {
            if let anchor = rows.last?.first, sameRow(anchor, line) {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { $0.sorted { $0.minX < $1.minX } }
    }

    /// The rows' text with leading spaces for their distance from the leftmost row.
    static func indented(_ rows: [OCRLine]) -> [String] {
        // Very short lines give a poor estimate of the character width.
        let long = rows.filter { units($0.text) >= 4 }
        let unit = median((long.isEmpty ? rows : long).map { ($0.maxX - $0.minX) / max(units($0.text), 1) })
        guard unit > 0, let left = rows.map(\.minX).min() else { return rows.map(\.text) }

        // Left edges that differ by less than a character are the same indentation level.
        var levels: [Double] = []
        for x in rows.map(\.minX).sorted() where x - (levels.last ?? -.infinity) > 0.8 * unit { levels.append(x) }
        return rows.map { row in
            let level = levels.last { $0 <= row.minX } ?? left
            return String(repeating: " ", count: Int(((level - left) / unit).rounded())) + row.text
        }
    }

    /// Width in half-width characters; Hangul and other East Asian characters count as two.
    static func units(_ text: String) -> Double {
        text.unicodeScalars.reduce(0) { $0 + ((0x1100...0xFFDC).contains($1.value) && !(0x2000...0x2E7F).contains($1.value) ? 2 : 1) }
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

        // A line ending around the middle although the next word would have fitted was ended on purpose, not wrapped.
        // Nearer the edge it proves nothing: macOS moves words down early to avoid a lone last word.
        let firstWord = cur.text.prefix { $0 != " " }
        let unit = (cur.maxX - cur.minX) / max(units(cur.text), 1)
        if prev.maxX < left + 0.6 * fullWidth,
           prev.maxX + (units(String(firstWord)) + 1) * unit + 2 * lineHeight < left + fullWidth { return true }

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

    /// The line ends inside a web address that goes on in the next line. "…/docs" + "for details" stays apart:
    /// either the break sits at a separator or the next word itself looks like part of an address.
    static func splitsURL(_ head: String, _ tail: String) -> Bool {
        guard let address = head.split(separator: " ").last, let next = tail.split(separator: " ").first,
              address.contains("://") || address.hasPrefix("www."),
              next.allSatisfy({ $0.isASCII }) else { return false }
        if let last = address.last, "/-_=&?%#".contains(last) { return true }
        return next.dropLast().contains { "/=&?%_#".contains($0) }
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
