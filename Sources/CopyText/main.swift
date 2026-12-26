import AppKit
import Carbon
import ServiceManagement
import TextCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let grabber = Grabber()
    private var statusItem: NSStatusItem!
    private let permissionItem = NSMenuItem()
    private let loginItem = NSMenuItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenu()
        CaptureFile.deleteAll()

        let yKey = kVK_ANSI_Y
        var failed: [String] = []
        if !HotKeyCenter.shared.register(keyCode: yKey, modifiers: cmdKey | shiftKey, handler: { [weak self] in
            self?.grabber.grab(.joined)
        }) { failed.append("⌘⇧Y") }
        if !HotKeyCenter.shared.register(keyCode: yKey, modifiers: cmdKey | shiftKey | optionKey, handler: { [weak self] in
            self?.grabber.grab(.raw)
        }) { failed.append("⌥⌘⇧Y") }
        if !failed.isEmpty {
            HUD.shared.show("단축키 등록 실패", detail: "\(failed.joined(separator: ", ")) 다른 앱이 사용 중", style: .error)
        }

        Log.write("launched, preflight=\(CGPreflightScreenCaptureAccess())")
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
        OCRWorkers.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        grabber.cancelSelection()
        CaptureFile.deleteAll()
    }

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "CopyText")

        let menu = NSMenu()
        menu.delegate = self

        let joined = NSMenuItem(title: "텍스트 복사 (줄 이어 붙이기)", action: #selector(grabJoined), keyEquivalent: "y")
        joined.keyEquivalentModifierMask = [.command, .shift]
        let raw = NSMenuItem(title: "원문 그대로 복사", action: #selector(grabRaw), keyEquivalent: "y")
        raw.keyEquivalentModifierMask = [.command, .shift, .option]
        menu.addItem(joined)
        menu.addItem(raw)
        menu.addItem(.separator())

        permissionItem.action = #selector(openPermissionSettings)
        menu.addItem(permissionItem)
        loginItem.title = "로그인 시 자동 실행"
        loginItem.action = #selector(toggleLoginItem)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "다시 시작", action: #selector(relaunch), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) {
            item.target = self
        }
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        // The same check a capture uses, so the menu never disagrees with what ⌘⇧Y does.
        permissionItem.title = "화면 기록 권한: 확인 중…"
        Permissions.check { [weak self] granted in
            self?.permissionItem.title = granted ? "화면 기록 권한: 허용됨" : "화면 기록 권한: 없음 — 설정 열기"
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    // Menu actions run while the menu is closing; a short delay lets it disappear before the capture starts.
    @objc private func grabJoined() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.grabber.grab(.joined) }
    }

    @objc private func grabRaw() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.grabber.grab(.raw) }
    }

    @objc private func openPermissionSettings() {
        Permissions.openScreenRecordingSettings()
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            HUD.shared.show("자동 실행 설정 실패", detail: error.localizedDescription, style: .error)
        }
    }

    /// macOS reports a newly granted screen recording permission only to a fresh process.
    @objc private func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}

// Writing to a worker that died must fail with an error, not end the app.
signal(SIGPIPE, SIG_IGN)

if CommandLine.arguments.dropFirst() == ["--ocr-worker"] {
    OCRWorker.runWorker()
}

// Debugging aid: `CopyText --ocr image.png` prints the joined and raw text without the menu bar app.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--ocr" {
    guard let image = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])) else {
        print("cannot read image"); exit(1)
    }
    let joined = LineJoiner.joined(try OCRWorker().recognize(image, correctLanguage: true).lines, isWord: Spelling.isEnglishWord)
    let raw = LineJoiner.raw(try OCRWorker().recognize(image, correctLanguage: false).lines)
    print("--- joined ---\n" + joined + "\n--- raw ---\n" + raw)
    exit(0)
}

// `CopyText --login-item on|off|status`: the same setting as the menu's 로그인 시 자동 실행.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--login-item" {
    let service = SMAppService.mainApp
    switch CommandLine.arguments[2] {
    case "on": try service.register()
    case "off": try service.unregister()
    default: break
    }
    print(service.status == .enabled ? "enabled" : "not enabled (status \(service.status.rawValue))")
    exit(0)
}

// Debugging aid: `CopyText --hud-preview out.png` renders the HUD variants to an image.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--hud-preview" {
    let samples: [(String, String?, HUD.Style)] = [
        ("복사됨", "128자", .success),
        ("원문 복사됨", "1,024자", .success),
        ("글자를 찾지 못함", nil, .error),
        ("화면 기록 권한 필요", "설정에서 켠 뒤 메뉴에서 다시 시작", .error),
        ("인식 모델 준비 중…", "처음 한 번, 최대 1분", .progress),
    ]
    let views = samples.map { HUD.makeView($0.0, detail: $0.1, style: $0.2) }
    let width = (views.map(\.frame.width).max() ?? 0) + 48
    let height = views.reduce(24) { $0 + $1.frame.height + 16 }
    let canvas = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    canvas.wantsLayer = true
    canvas.layer?.backgroundColor = NSColor(white: 0.93, alpha: 1).cgColor
    var y = height - 20
    for v in views {
        y -= v.frame.height
        v.frame.origin = NSPoint(x: 24, y: y)
        canvas.addSubview(v)
        y -= 16
    }
    let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
    canvas.cacheDisplay(in: canvas.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
