import AppKit

/// A small floating message near the top of the screen under the mouse, so every capture ends with visible feedback.
final class HUD {
    static let shared = HUD()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ message: String, isError: Bool = false) {
        DispatchQueue.main.async { self.present(message, isError: isError) }
    }

    private func present(_ message: String, isError: Bool) {
        hideWork?.cancel()
        panel?.orderOut(nil)

        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.preferredMaxLayoutWidth = 420
        label.maximumNumberOfLines = 4
        label.lineBreakMode = .byTruncatingTail
        let textSize = label.fittingSize

        let size = NSSize(width: max(textSize.width + 36, 160), height: textSize.height + 24)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 40)

        let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSView(frame: NSRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.backgroundColor = (isError
            ? NSColor(calibratedRed: 0.75, green: 0.18, blue: 0.16, alpha: 0.95)
            : NSColor(calibratedWhite: 0.12, alpha: 0.9)).cgColor
        label.frame = NSRect(x: 18, y: 12, width: size.width - 36, height: textSize.height)
        background.addSubview(label)
        panel.contentView = background
        panel.orderFrontRegardless()
        self.panel = panel

        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
                if self?.panel === panel { self?.panel = nil }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isError ? 4 : 1.6), execute: work)
    }
}
