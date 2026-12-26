import Foundation
import TextCore

/// Recognizes one image in a separate, short-lived copy of this program (`CopyText --ocr-worker`).
///
/// Vision compiles its models into ~/Library/Caches. When something empties that folder, every later recognition
/// in a process that already loaded them fails until it restarts. A fresh process per capture cannot get stuck
/// like that, and one that hangs can be killed. It starts when the selection starts, so its models are normally
/// loaded before the drag ends.
///
/// Protocol: the worker loads the models and prints "ready\n"; it reads one mode byte and an image from stdin
/// until end of file, prints a JSON `Reply` and exits. Images only travel through the pipe, never through a file.
final class OCRWorker {
    struct Reply: Codable {
        var lines: [OCRLine] = []
        var width = 0
        var height = 0
        var error: String?
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let condition = NSCondition()
    private var received = Data()
    private var ended = false

    init() throws {
        guard let executable = Bundle.main.executableURL else { throw Failure("실행 파일을 찾지 못함") }
        process.executableURL = executable
        process.arguments = ["--ocr-worker"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        try process.run()
        Thread.detachNewThread { [self] in
            while true {
                let chunk = output.fileHandleForReading.availableData
                condition.lock()
                if chunk.isEmpty { ended = true } else { received.append(chunk) }
                condition.broadcast()
                condition.unlock()
                if chunk.isEmpty { return }
            }
        }
    }

    /// The models are loaded.
    var isReady: Bool {
        condition.lock()
        defer { condition.unlock() }
        return received.contains(0x0A)
    }

    /// Blocks until the models are loaded; false when that fails or takes too long.
    @discardableResult
    func waitUntilReady(timeout: TimeInterval) -> Bool {
        wait(timeout) { self.received.contains(0x0A) || self.ended }
        return isReady
    }

    /// Blocks until the image is recognized. Usable once.
    func recognize(_ image: Data, correctLanguage: Bool) throws -> Reply {
        defer { terminate() }
        // Compiling the models takes about 30 s when their cache is gone.
        guard waitUntilReady(timeout: 120) else { throw Failure("인식 모델 준비 실패") }
        // A stuck worker is killed, which also ends a write that is waiting for it.
        let watchdog = DispatchWorkItem { [self] in terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
        defer { watchdog.cancel() }

        try input.fileHandleForWriting.write(contentsOf: Data([correctLanguage ? 1 : 0]) + image)
        try input.fileHandleForWriting.close()
        wait(65) { self.ended }

        condition.lock()
        let body = received.drop { $0 != 0x0A }.dropFirst()
        condition.unlock()
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(body)) else {
            throw Failure("인식 프로세스가 응답 없이 끝남")
        }
        if let error = reply.error { throw Failure(error) }
        return reply
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    private func wait(_ timeout: TimeInterval, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        while !done(), condition.wait(until: deadline) {}
        condition.unlock()
    }

    /// The worker's side; never returns.
    static func runWorker() -> Never {
        // Keep the reply channel to ourselves in case a system framework prints to stdout.
        let reply = FileHandle(fileDescriptor: dup(STDOUT_FILENO))
        dup2(STDERR_FILENO, STDOUT_FILENO)

        OCR.warmUp()
        try? reply.write(contentsOf: Data("ready\n".utf8))

        let request = FileHandle.standardInput.readDataToEndOfFile()
        // Nothing sent: the app quit or no longer needs this worker.
        guard let mode = request.first else { exit(0) }

        var result = Reply()
        if let image = OCR.decode(Data(request.dropFirst())) {
            result.width = image.width
            result.height = image.height
            do {
                result.lines = try OCR.recognize(image, correctLanguage: mode == 1)
            } catch {
                let e = error as NSError
                result.error = "\(e.domain) \(e.code)"
            }
        } else {
            result.error = "이미지를 읽지 못함"
        }
        if let data = try? JSONEncoder().encode(result) { try? reply.write(contentsOf: data) }
        exit(0)
    }
}

/// Hands out workers and keeps the compiled models in place, so captures rarely wait for them. Main thread only.
final class OCRWorkers {
    static let shared = OCRWorkers()

    private var warming: OCRWorker?
    private var timer: Timer?

    /// Compiles the models now if needed, and again whenever their cache disappears.
    func start() {
        warmUp()
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            guard let self, !self.cacheExists else { return }
            Log.write("model cache is gone, rebuilding it")
            self.warmUp()
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The worker that is still loading models, if any, so the work is not done twice.
    func acquire() throws -> OCRWorker {
        defer { warming = nil }
        return try warming ?? OCRWorker()
    }

    /// Gives back a worker that got no image. One that is still compiling models is left to finish.
    func release(_ worker: OCRWorker) {
        if worker.isReady || warming != nil { worker.terminate() } else { finishWarming(worker) }
    }

    private func warmUp() {
        guard warming == nil else { return }
        do { finishWarming(try OCRWorker()) } catch { Log.write("worker failed to start: \(error.localizedDescription)") }
    }

    private func finishWarming(_ worker: OCRWorker) {
        warming = worker
        let start = Date()
        DispatchQueue.global(qos: .utility).async {
            let ready = worker.waitUntilReady(timeout: 180)
            DispatchQueue.main.async {
                guard self.warming === worker else { return } // a capture took it
                self.warming = nil
                worker.terminate()
                Log.write("models \(ready ? "ready" : "NOT ready") after \(Log.ms(since: start))")
                // The cache is somewhere else on this macOS version; checking for it would never succeed.
                if !self.cacheExists { self.timer?.invalidate() }
            }
        }
    }

    private var cacheExists: Bool {
        guard let id = Bundle.main.bundleIdentifier,
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return false }
        return FileManager.default.fileExists(atPath: caches.appendingPathComponent("\(id)/com.apple.e5rt.e5bundlecache").path)
    }
}
