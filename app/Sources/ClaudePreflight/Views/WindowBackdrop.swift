import AppKit
import SwiftUI

struct WindowBackdrop: NSViewRepresentable {
    let enabled: Bool

    func makeNSView(context: Context) -> BackdropView {
        let view = BackdropView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.apply(enabled: enabled)
        return view
    }

    func updateNSView(_ view: BackdropView, context: Context) {
        view.apply(enabled: enabled)
    }

    static func dismantleNSView(_ view: BackdropView, coordinator: Void) {
        view.restoreWindow()
    }
}

final class BackdropView: NSVisualEffectView {
    private struct WindowAppearance {
        let color: NSColor?
        let isOpaque: Bool
    }

    private var enabled = false
    private var previous: WindowAppearance?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { restoreWindow() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply(enabled: enabled)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(enabled: Bool) {
        self.enabled = enabled
        isHidden = !enabled
        guard enabled, let window else {
            restoreWindow()
            return
        }

        if previous == nil {
            previous = WindowAppearance(
                color: window.backgroundColor,
                isOpaque: window.isOpaque
            )
        }
        window.isOpaque = false
        window.backgroundColor = .clear
    }

    func restoreWindow() {
        guard let previous else { return }
        window?.backgroundColor = previous.color
        window?.isOpaque = previous.isOpaque
        self.previous = nil
    }
}
