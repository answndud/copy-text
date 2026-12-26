import AppKit
import ImageIO
import TextCore
import Vision

/// Text recognition itself; runs inside the worker process (see OCRWorker).
enum OCR {
    // Vision finds nothing when text is small relative to a very wide image (14 pt text on a full 5K screen),
    // so large images are read in overlapping tiles. A word up to `overlap` wide is whole in at least one tile.
    private static let maxTile = 2900
    private static let overlap = 600

    static func recognize(_ image: CGImage, correctLanguage: Bool) throws -> [OCRLine] {
        let columns = Tiles.ranges(length: image.width, maxTile: maxTile, overlap: overlap)
        let rows = Tiles.ranges(length: image.height, maxTile: maxTile, overlap: overlap)
        guard columns.count > 1 || rows.count > 1 else {
            return try lines(in: image, correctLanguage: correctLanguage).map(OCRLine.init(words:))
        }

        let strips = try rows.map { row in
            let tiles = try columns.map { try recognize(tile: $0, row, of: image, correctLanguage: correctLanguage) }
            return Tiles.mergeColumns(tiles, seams: Tiles.seams(columns))
        }
        return Tiles.mergeRows(strips, seams: Tiles.seams(rows))
    }

    /// One tile's lines in whole-image coordinates.
    private static func recognize(tile x: Range<Int>, _ y: Range<Int>, of image: CGImage,
                                  correctLanguage: Bool) throws -> [[OCRLine]] {
        guard let tile = image.cropping(to: CGRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count)) else {
            return []
        }
        // Only a line reaching into the overlap with a neighbor can be cut by the seam.
        let left = x.lowerBound == 0 ? 0 : overlap
        let right = x.upperBound == image.width ? x.count : x.count - overlap
        return try lines(in: tile, correctLanguage: correctLanguage, wholeWithin: Double(left)...Double(right)).map { line in
            line.map { $0.offsetBy(x: Double(x.lowerBound), y: Double(y.lowerBound)) }
        }
    }

    /// Recognized lines with boxes in top-left pixels. A line not inside `wholeWithin` is returned as its words
    /// (finding their boxes is slow), any other as a single piece.
    private static func lines(in image: CGImage, correctLanguage: Bool,
                              wholeWithin: ClosedRange<Double> = -.infinity...(.infinity)) throws -> [[OCRLine]] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        // Language correction helps prose but "fixes" code, identifiers and abbreviations.
        request.usesLanguageCorrection = correctLanguage
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

        let width = Double(image.width)
        let height = Double(image.height)
        // Vision boxes are normalized with the origin at the bottom-left; flip to top-left pixels.
        func line(_ text: String, _ box: CGRect) -> OCRLine {
            OCRLine(text: text, minX: box.minX * width, minY: (1 - box.maxY) * height,
                    maxX: box.maxX * width, maxY: (1 - box.minY) * height)
        }
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string
            let whole = line(text, observation.boundingBox)
            let words = text.split(separator: " ")
            let isInside = whole.minX >= wholeWithin.lowerBound && whole.maxX <= wholeWithin.upperBound
            guard words.count > 1, !isInside else { return [whole] }
            return words.map { word in
                let box = try? candidate.boundingBox(for: word.startIndex..<word.endIndex)
                var part = box.map { line(String(word), $0.boundingBox) } ?? whole
                part.text = String(word)
                // Keep the line's own vertical extent: the paragraph rules are tuned to it.
                part.minY = whole.minY
                part.maxY = whole.maxY
                if word.startIndex == words.first!.startIndex { part.minX = whole.minX }
                if word.endIndex == words.last!.endIndex { part.maxX = whole.maxX }
                return part
            }
        }
    }

    static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// A small picture of text; recognizing it makes Vision compile and load its models.
    static func warmUp() {
        guard let context = CGContext(data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 120))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("화면의 글자 Hello" as NSString).draw(at: NSPoint(x: 20, y: 40), withAttributes: [
            .font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black,
        ])
        if let image = context.makeImage() { _ = try? recognize(image, correctLanguage: true) }
    }
}
