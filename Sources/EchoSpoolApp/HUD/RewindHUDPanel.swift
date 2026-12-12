import AppKit
import Foundation

/// Persistent, resizable, movable macOS Rewind window with a standard native titlebar
/// and working close (`red button`, `⌘W`, `Esc`, and HUD Close button).
@MainActor
public final class RewindHUDPanel: NSWindow, NSWindowDelegate {
    private let onDismiss: () -> Void
    private var hasPositionedOnce = false

    public var isPinnedOnTop: Bool = true {
        didSet {
            level = isPinnedOnTop ? .floating : .normal
        }
    }

    public init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        title = "EchoSpool Rewind"
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hasShadow = true
        minSize = NSSize(width: 580, height: 420)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func cancelOperation(_ sender: Any?) {
        hidePanel()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
                hidePanel()
                return true
            }
            if event.keyCode == 53 { // Escape
                hidePanel()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    public func showAndFocus() {
        if !hasPositionedOnce {
            positionOnActiveScreen()
            hasPositionedOnce = true
        }
        if isMiniaturized {
            deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    public func hidePanel() {
        orderOut(nil)
        onDismiss()
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        hidePanel()
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        onDismiss()
    }

    private func positionOnActiveScreen() {
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let screen = targetScreen else { return }

        let visible = screen.visibleFrame
        let size = frame.size
        let x = visible.midX - size.width / 2
        let y = visible.maxY - size.height - min(100, visible.height * 0.12)
        setFrameOrigin(NSPoint(x: x, y: max(visible.minY + 24, y)))
    }
}
