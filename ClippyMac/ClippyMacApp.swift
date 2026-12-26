import AppKit
import SwiftUI

@main
struct ClippyMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Everything lives inside the single NSStatusItem + NSPopover managed by AppDelegate.
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var store: ClipStore!
    private var watcher: PasteboardWatcher!
    private var server: SyncServer!
    private var uiState: PopoverUIState!
    private var hotkey: GlobalHotkey?
    private var previouslyActiveApp: NSRunningApplication?
    private var iconResetTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let clipStore = ClipStore()
        let pbWatcher = PasteboardWatcher(store: clipStore)
        let syncServer = SyncServer(store: clipStore)
        let state = PopoverUIState()

        clipStore.onLocalUpsert = { [weak syncServer] item, imageData in
            syncServer?.broadcastUpsert(item, imageData: imageData)
        }
        clipStore.onLocalDelete = { [weak syncServer] id, updatedAt in
            syncServer?.broadcastDelete(id: id, updatedAt: updatedAt)
        }

        self.store = clipStore
        self.watcher = pbWatcher
        self.server = syncServer
        self.uiState = state

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Clippy")
            button.action = #selector(statusBarButtonClicked)
            button.target = self
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.contentSize = NSSize(width: 380, height: 500)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                store: clipStore,
                watcher: pbWatcher,
                server: syncServer,
                uiState: state,
                onDismissAndPaste: { [weak self] in
                    self?.dismissAndPaste()
                },
                onDismiss: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.flashCopiedStatusIcon()
                }
            )
        )
        self.popover = pop

        let hk = GlobalHotkey { [weak self] in
            self?.togglePopover(focusSearch: true)
        }
        _ = hk.registerDefaultShiftCommandV()
        self.hotkey = hk

        pbWatcher.start()
        syncServer.start()
    }

    @objc private func statusBarButtonClicked() {
        togglePopover(focusSearch: false)
    }

    private func togglePopover(focusSearch: Bool) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            previouslyActiveApp = NSWorkspace.shared.frontmostApplication
            uiState.resetToClips(focusSearch: focusSearch)
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let window = popover.contentViewController?.view.window {
                window.makeKey()
                if !focusSearch {
                    window.makeFirstResponder(nil)
                    DispatchQueue.main.async {
                        window.makeFirstResponder(nil)
                    }
                }
            }
        }
    }

    private func dismissAndPaste() {
        popover.performClose(nil)
        flashCopiedStatusIcon()
        let targetApp = previouslyActiveApp
        targetApp?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            GlobalHotkey.sendCommandV()
        }
    }

    private func flashCopiedStatusIcon() {
        guard let button = statusItem.button else { return }
        iconResetTask?.cancel()
        button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        iconResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled else { return }
            self.statusItem.button?.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Clippy")
        }
    }
}
