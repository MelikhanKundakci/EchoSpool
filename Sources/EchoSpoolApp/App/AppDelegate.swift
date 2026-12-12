import AppKit
import Combine
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var _appState: AppState?
    public var appState: AppState {
        if let _appState { return _appState }
        let state = AppState()
        _appState = state
        return state
    }

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hudPanel: RewindHUDPanel?
    private var settingsWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-marketing-media"), idx + 1 < args.count {
            let outputDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            Task { @MainActor in
                do {
                    try await MarketingMediaRenderer.renderAll(to: outputDir)
                    NSApp.terminate(nil)
                    exit(0)
                } catch {
                    fputs("Marketing media render failed: \(error)\n", stderr)
                    exit(1)
                }
            }
            return
        }

        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupPopover()
        setupHUD()
        bindCallbacks()
        updateStatusIcon()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        _appState?.liveTranscriptionCoordinator.stop()
        _appState?.tapCoordinator.stop()
        _appState?.hotkeyManager.unregister()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.toolTip = "EchoSpool — Per-App Audio Rewind"
        }
        statusItem = item
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentSize = NSSize(width: 354, height: 440)
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(appState: appState)
        )
        popover = pop
    }

    private func setupHUD() {
        let panel = RewindHUDPanel(onDismiss: { [weak self] in
            self?._appState?.handleHUDClosed()
        })
        let host = NSHostingController(rootView: RewindHUDView(appState: appState))
        panel.contentViewController = host
        hudPanel = panel
    }

    private func bindCallbacks() {
        appState.onShowHUDRequested = { [weak self] in
            self?.popover?.performClose(nil)
            // Schedule on next run-loop turn so NSPopover teardown never steals window focus
            DispatchQueue.main.async {
                self?.hudPanel?.showAndFocus()
            }
        }
        appState.onHideHUDRequested = { [weak self] in
            self?.hudPanel?.hidePanel()
        }
        appState.onPinOnTopChanged = { [weak self] pinned in
            self?.hudPanel?.isPinnedOnTop = pinned
        }
        appState.onOpenSettingsRequested = { [weak self] in
            self?.popover?.performClose(nil)
            DispatchQueue.main.async {
                self?.openSettingsWindow()
            }
        }

        appState.objectWillChange
            .throttle(for: .milliseconds(150), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
            }
            .store(in: &cancellables)
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let name = appState.menuBarIconName
        if let image = NSImage(named: name) {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            button.image = image
        } else {
            button.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "EchoSpool")
            button.image?.isTemplate = true
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: false)
        }
    }

    public func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 650, height: 560),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "EchoSpool Settings & Models"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentViewController = NSHostingController(rootView: SettingsView(appState: appState))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
    }
}
