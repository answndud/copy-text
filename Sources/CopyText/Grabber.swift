import AppKit
import ScreenCaptureKit
import TextCore

/// Select a screen region, recognize its text and put it on the clipboard. Main thread only.
/// Every path ends in a HUD message except the user pressing Esc.
final class Grabber {
    enum Mode { case joined, raw }

    private enum State {
        case idle, checking
        case selecting(Process, since: Date)
        case recognizing(OCRWorker)
    }

    private var state = State.idle

    func grab(_ mode: Mode) {
        switch state {
        case .idle:
            break
        case .checking:
            return
        case .selecting(let process, let since):
            // Normally the selection is on screen. If it is stuck, a later press ends it, so the hotkey is never dead.
            if Date().timeIntervalSince(since) > 10 { process.terminate() }
            return
        case .recognizing(let worker):
            showProgress(worker)
            return
        }

        state = .checking
        Permissions.check { granted in
            guard granted else {
                self.state = .idle
                CGRequestScreenCaptureAccess()
                HUD.shared.show("화면 기록 권한 필요", detail: "설정에서 켠 뒤 메뉴에서 다시 시작", style: .error)
                Permissions.openScreenRecordingSettings()
                return
            }
            self.capture(mode)
        }
    }

    /// For app termination: ends a running selection so it cannot write a picture later.
    func cancelSelection() {
        if case .selecting(let process, _) = state, process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func capture(_ mode: Mode) {
        HUD.shared.hide() // or it could end up in the picture
        do {
            let url = try CaptureFile.prepare()
            // Loads its models while the user drags.
            let worker = try OCRWorkers.shared.acquire()

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            // -i: drag to select (Space toggles window mode, Esc cancels), -x: no sound, -r: no DPI metadata
            process.arguments = ["-i", "-x", "-r", url.path]
            let errors = Pipe()
            process.standardError = errors
            process.terminationHandler = { process in
                let image = CaptureFile.take(url)
                let message = String(decoding: errors.fileHandleForReading.availableData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async {
                    self.captured(image, status: process.terminationStatus, message: message, mode: mode, worker: worker)
                }
            }
            do {
                try process.run()
            } catch {
                OCRWorkers.shared.release(worker)
                throw error
            }
            state = .selecting(process, since: Date())
        } catch {
            state = .idle
            Log.write("capture failed to start: \(error.localizedDescription)")
            HUD.shared.show("캡처 실패", detail: error.localizedDescription, style: .error)
        }
    }

    private func captured(_ image: Data?, status: Int32, message: String, mode: Mode, worker: OCRWorker) {
        guard let image else {
            state = .idle
            OCRWorkers.shared.release(worker)
            // No picture usually means Esc; screencapture explains itself only when something went wrong.
            let failed = message.range(of: "could not|cannot|can't|failed", options: [.regularExpression, .caseInsensitive]) != nil
            Log.write("no picture: status=\(status) \(message)")
            if failed { HUD.shared.show("캡처 실패", detail: "다시 시도해 주세요", style: .error) }
            return
        }

        state = .recognizing(worker)
        let start = Date()
        let progress = DispatchWorkItem { self.showProgress(worker) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: progress)

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> OCRWorker.Reply in
                do {
                    return try worker.recognize(image, correctLanguage: mode == .joined)
                } catch {
                    // For example the model cache was emptied a moment ago; a new worker rebuilds it.
                    Log.write("recognition failed, trying once more: \(error.localizedDescription)")
                    let second = try OCRWorker()
                    DispatchQueue.main.async {
                        if case .recognizing = self.state { self.state = .recognizing(second) }
                    }
                    return try second.recognize(image, correctLanguage: mode == .joined)
                }
            }
            DispatchQueue.main.async {
                progress.cancel()
                self.state = .idle
                self.deliver(result, mode: mode, start: start)
            }
        }
    }

    private func deliver(_ result: Result<OCRWorker.Reply, Error>, mode: Mode, start: Date) {
        switch result {
        case .failure(let error):
            Log.write("recognition failed after \(Log.ms(since: start)): \(error.localizedDescription)")
            HUD.shared.show("인식 실패", detail: error.localizedDescription, style: .error)
        case .success(let reply):
            Log.write("recognized \(reply.lines.count) lines in \(reply.width)x\(reply.height) after \(Log.ms(since: start))")
            let text = mode == .joined
                ? LineJoiner.joined(reply.lines, isWord: Spelling.isEnglishWord)
                : LineJoiner.raw(reply.lines)
            guard !text.isEmpty else {
                HUD.shared.show("글자를 찾지 못함", style: .error)
                return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if pasteboard.setString(text, forType: .string) {
                HUD.shared.show(mode == .joined ? "복사됨" : "원문 복사됨", detail: "\(text.count.formatted())자")
            } else {
                HUD.shared.show("복사 실패", detail: "클립보드에 쓰지 못함", style: .error)
            }
        }
    }

    private func showProgress(_ worker: OCRWorker) {
        if worker.isReady {
            HUD.shared.show("인식 중…", style: .progress)
        } else {
            HUD.shared.show("인식 모델 준비 중…", detail: "처음 한 번, 최대 1분", style: .progress)
        }
    }
}

enum Permissions {
    /// CGPreflightScreenCaptureAccess alone has reported false while access was granted,
    /// so ScreenCaptureKit, which fails outright without access, gets the final say.
    /// The answer goes to ~/Library/Logs/CopyText.log.
    static func check(_ completion: @escaping (Bool) -> Void) {
        if CGPreflightScreenCaptureAccess() { return completion(true) }

        var answered = false // main thread only
        let answer = { (granted: Bool, reason: String) in
            DispatchQueue.main.async {
                guard !answered else { return }
                answered = true
                Log.write("access check: preflight=false screencapturekit=\(reason) -> \(granted ? "granted" : "denied")")
                completion(granted)
            }
        }
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { _, error in
            answer(error == nil, error.map { "error \(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "ok")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { answer(false, "no answer") }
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

    private static let queue = DispatchQueue(label: "log")

    static func ms(since start: Date) -> String { "\(Int(Date().timeIntervalSince(start) * 1000)) ms" }

    /// Never pass recognized text: the log holds only sizes, times and errors.
    static func write(_ message: String) {
        queue.sync { append(message) }
    }

    private static func append(_ message: String) {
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
