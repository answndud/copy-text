import AppKit

/// A small one-line pill at the top center of the screen under the mouse, so every capture ends with visible feedback.
/// Success: ✓ 복사됨 128자   Failure: ! 인식 실패 reason   Working: ⧗ 인식 중…
final class HUD {
    static let shared = HUD()

    enum Style {
        case success, error
        /// Stays until the next message or `hide()`.
        case progress
    }

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ title: String, detail: String? = nil, style: Style = .success) {
        DispatchQueue.main.async { self.present(title, detail: detail, style: style) }
    }

    /// Main thread only.
    func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    /// The pill itself, sized to fit; also used to render a preview image.
    static func makeView(_ title: String, detail: String?, style: Style) -> NSView {
        let icon = NSImageView()
        let (symbol, color): (String, NSColor) = switch style {
        case .success: ("checkmark.circle.fill", NSColor(srgbRed: 0.30, green: 0.85, blue: 0.45, alpha: 1))
        case .error: ("exclamationmark.circle.fill", NSColor(srgbRed: 1.0, green: 0.42, blue: 0.38, alpha: 1))
        case .progress: ("hourglass", NSColor(white: 1, alpha: 0.8))
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        icon.contentTintColor = color

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .white

        var views: [NSView] = [icon, titleLabel]
        if let detail, !detail.isEmpty {
            let detailLabel = NSTextField(labelWithString: detail)
            detailLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            detailLabel.textColor = NSColor(white: 1, alpha: 0.55)
            detailLabel.lineBreakMode = .byTruncatingTail
            detailLabel.maximumNumberOfLines = 1
            detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            views.append(detailLabel)
        }

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.setCustomSpacing(7, after: icon)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 16)

        let height: CGFloat = 34
        let width = min(stack.fittingSize.width, 420)

        let background = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        background.wantsLayer = true
        background.layer?.cornerRadius = height / 2
        background.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.86).cgColor
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        background.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
        ])
        background.layoutSubtreeIfNeeded()
        return background
    }

    private func present(_ title: String, detail: String?, style: Style) {
        hide()

        let content = HUD.makeView(title, detail: detail, style: style)
        let size = content.frame.size
        // Centered horizontally, a fifth of the way down the screen the mouse is on:
        // high enough to stay out of the way, low enough not to sit against the menu bar.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.maxY - visible.height * 0.2 - size.height / 2)

        let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = content
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
        self.panel = panel
        if style == .progress { return }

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
        DispatchQueue.main.asyncAfter(deadline: .now() + (style == .error ? 3.5 : 1.2), execute: work)
    }
}
