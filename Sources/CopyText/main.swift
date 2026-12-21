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

        let yKey = kVK_ANSI_Y
        var failed: [String] = []
        if !HotKeyCenter.shared.register(keyCode: yKey, modifiers: cmdKey | shiftKey, handler: { [weak self] in
            self?.grabber.grab(.joined)
        }) { failed.append("⌘⇧Y") }
        if !HotKeyCenter.shared.register(keyCode: yKey, modifiers: cmdKey | shiftKey | optionKey, handler: { [weak self] in
            self?.grabber.grab(.raw)
        }) { failed.append("⌥⌘⇧Y") }
        if !failed.isEmpty {
            HUD.shared.show("단축키 \(failed.joined(separator: ", "))를 다른 앱이 쓰고 있어 등록하지 못했습니다.", isError: true)
        }

        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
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
        let granted = CGPreflightScreenCaptureAccess()
        permissionItem.title = granted ? "화면 기록 권한: 허용됨" : "화면 기록 권한: 없음 — 설정 열기"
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
            HUD.shared.show("자동 실행 설정을 바꾸지 못했습니다: \(error.localizedDescription)", isError: true)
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

// Debugging aid: `CopyText --ocr image.png` prints the joined and raw text without the menu bar app.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--ocr" {
    let url = URL(fileURLWithPath: CommandLine.arguments[2])
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        print("cannot read image"); exit(1)
    }
    let lines = try Grabber.recognize(image)
    print("--- joined ---\n" + LineJoiner.joined(lines) + "\n--- raw ---\n" + LineJoiner.raw(lines))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
