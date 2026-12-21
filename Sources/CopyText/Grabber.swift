import AppKit
import TextCore
import Vision

/// Select a screen region, recognize its text and put it on the clipboard.
/// Every path ends in a HUD message except the user pressing Esc.
final class Grabber {
    enum Mode { case joined, raw }

    private var busy = false

    func grab(_ mode: Mode) {
        guard !busy else { return }

        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            HUD.shared.show("화면 기록 권한이 없습니다.\n시스템 설정에서 CopyText를 켠 뒤, 메뉴바에서 '다시 시작'을 누르세요.", isError: true)
            Permissions.openScreenRecordingSettings()
            return
        }

        busy = true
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
            HUD.shared.show("화면 캡처를 시작하지 못했습니다: \(error.localizedDescription)", isError: true)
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
            HUD.shared.show("캡처한 이미지를 읽지 못했습니다.", isError: true)
            return
        }

        let lines: [OCRLine]
        do {
            lines = try Grabber.recognize(image)
        } catch {
            HUD.shared.show("글자 인식에 실패했습니다: \(error.localizedDescription)", isError: true)
            return
        }

        let text = mode == .joined ? LineJoiner.joined(lines) : LineJoiner.raw(lines)
        guard !text.isEmpty else {
            HUD.shared.show("인식된 글자가 없습니다.", isError: true)
            return
        }

        DispatchQueue.main.async {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let written = pasteboard.setString(text, forType: .string)
            if written, pasteboard.string(forType: .string) == text {
                let preview = text.count > 60 ? String(text.prefix(60)) + "…" : text
                let label = mode == .joined ? "복사됨" : "원문 복사됨"
                HUD.shared.show("\(label) · \(text.count)자\n\(preview)")
            } else {
                HUD.shared.show("클립보드에 쓰지 못했습니다.", isError: true)
            }
        }
    }

    static func recognize(_ image: CGImage) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = true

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
    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
