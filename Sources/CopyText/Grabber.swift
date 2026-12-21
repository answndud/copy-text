import AppKit
import TextCore
import ScreenCaptureKit
import Vision

/// Select a screen region, recognize its text and put it on the clipboard.
/// Every path ends in a HUD message except the user pressing Esc.
final class Grabber {
    enum Mode { case joined, raw }

    private var busy = false

    func grab(_ mode: Mode) {
        guard !busy else { return }
        busy = true
        Permissions.check { granted in
            guard granted else {
                self.busy = false
                CGRequestScreenCaptureAccess()
                HUD.shared.show("화면 기록 권한 필요", detail: "설정에서 켠 뒤 메뉴에서 다시 시작", isError: true)
                Permissions.openScreenRecordingSettings()
                return
            }
            self.capture(mode)
        }
    }

    private func capture(_ mode: Mode) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("copytext-\(UUID().uuidString).png")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -i: drag to select (Space toggles window mode, Esc cancels), -x: no sound, -r: no DPI metadata
        process.arguments = ["-i", "-x", "-r", url.path]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.global(qos: .userInitiated).async {
                self?.finish(imageAt: url, mode: mode)
            }
        }
        do {
            try process.run()
        } catch {
            busy = false
            HUD.shared.show("캡처 실패", detail: error.localizedDescription, isError: true)
        }
    }

    private func finish(imageAt url: URL, mode: Mode) {
        defer {
            try? FileManager.default.removeItem(at: url)
            DispatchQueue.main.async { self.busy = false }
        }

        // No file means the selection was cancelled with Esc.
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            HUD.shared.show("캡처 실패", detail: "이미지를 읽지 못함", isError: true)
            return
        }

        let lines: [OCRLine]
        do {
            // Language correction helps prose but "fixes" code, identifiers and abbreviations.
            lines = try Grabber.recognize(image, correctLanguage: mode == .joined)
        } catch {
            HUD.shared.show("인식 실패", detail: error.localizedDescription, isError: true)
            return
        }

        let text = mode == .joined ? LineJoiner.joined(lines, isWord: Spelling.isEnglishWord) : LineJoiner.raw(lines)
        guard !text.isEmpty else {
            HUD.shared.show("글자를 찾지 못함", isError: true)
            return
        }

        DispatchQueue.main.async {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let written = pasteboard.setString(text, forType: .string)
            if written, pasteboard.string(forType: .string) == text {
                HUD.shared.show(mode == .joined ? "복사됨" : "원문 복사됨", detail: "\(text.count.formatted())자")
            } else {
                HUD.shared.show("복사 실패", detail: "클립보드에 쓰지 못함", isError: true)
            }
        }
    }

    static func recognize(_ image: CGImage, correctLanguage: Bool) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = correctLanguage

        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

        let width = Double(image.width)
        let height = Double(image.height)
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            // Vision boxes are normalized with the origin at the bottom-left; flip to top-left pixels.
            let box = observation.boundingBox
            return OCRLine(text: text,
                           minX: box.minX * width,
                           minY: (1 - box.maxY) * height,
                           maxX: box.maxX * width,
                           maxY: (1 - box.minY) * height)
        }
    }
}

enum Permissions {
    /// CGPreflightScreenCaptureAccess alone has reported false while access was granted,
    /// so ScreenCaptureKit, which fails outright without access, gets the final say.
    /// Both answers go to ~/Library/Logs/CopyText.log.
    static func check(_ completion: @escaping (Bool) -> Void) {
        let preflight = CGPreflightScreenCaptureAccess()
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { _, error in
            let granted = preflight || error == nil
            let sck = error.map { "error \(($0 as NSError).domain) \(($0 as NSError).code): \($0.localizedDescription)" } ?? "ok"
            Log.write("access check: preflight=\(preflight) screencapturekit=\(sck) -> \(granted ? "granted" : "denied")")
            DispatchQueue.main.async { completion(granted) }
        }
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/CopyText.log")

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) pid \(getpid()) \(Bundle.main.bundlePath): \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        // Start over past 256 KB, so the log never grows without bound.
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 256_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

enum Spelling {
    /// Whether the system English dictionary knows the word; decides if a line-end hyphen was only a wrap.
    static func isEnglishWord(_ word: String) -> Bool {
        let check = {
            NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false,
                                                inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
        // NSSpellChecker is not thread-safe.
        return Thread.isMainThread ? check() : DispatchQueue.main.sync(execute: check)
    }
}
