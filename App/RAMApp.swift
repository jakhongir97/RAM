import AppKit
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--dump") {
            Task {
                await Dump.run()
                exit(0)
            }
            dispatchMain()
        }
        RAMApp.main()
    }
}

struct RAMApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Both windows are made in AppDelegate. This only gives the app its menus.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {}
            }
    }
}

/// Shows the card on the desktop and opens the details window from it. The app is in the Dock only while that
/// window is open.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = MemoryStore()
    private var panel: NSPanel!
    private var details: NSWindow?
    private var activity: (any NSObjectProtocol)?
    private var savingPlace: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["keepOnTop": true])
        makePanel()
        store.start()
        // Without this macOS may pause a covered app, and the history would get holes.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Recording memory history")
    }

    /// Opening the app again, from Spotlight or the Dock.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showDetails()
        return false
    }

    // MARK: - Card

    private func makePanel() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: PanelView.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        // Cmd-H in the details window leaves the card alone.
        panel.canHide = false
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.delegate = self

        let content = PanelHostingView(rootView: PanelView(
            store: store,
            openDetails: { [weak self] in self?.showDetails() },
            setKeepOnTop: { [weak self] in self?.setKeepOnTop($0) },
            setButtonsFrame: { [weak self] in (self?.panel.contentView as? PanelHostingView)?.buttonsFrame = $0 }
        ))
        content.onClick = { [weak self] in self?.showDetails() }
        panel.contentView = content

        placePanel()
        setKeepOnTop(UserDefaults.standard.bool(forKey: "keepOnTop"))
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(
            self, selector: #selector(placePanel), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    /// Back to where it was left, or the top right corner when that place is no longer on a screen.
    @objc private func placePanel() {
        // Moves made here or by macOS are not saved, so the card returns when its display does.
        defer { savingPlace?.cancel() }
        if let saved = UserDefaults.standard.string(forKey: "panelTopLeft").map(NSPointFromString) {
            let frame = NSRect(x: saved.x, y: saved.y - PanelView.size.height, width: PanelView.size.width, height: PanelView.size.height)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersection(frame).width > 100 && $0.visibleFrame.intersection(frame).height > 60 }) {
                return panel.setFrameOrigin(frame.origin)
            }
        }
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: screen.maxX - PanelView.size.width - 20, y: screen.maxY - PanelView.size.height - 20))
    }

    private func setKeepOnTop(_ onTop: Bool) {
        // Otherwise just above the desktop icons and below every window, like a widget.
        panel.level = onTop ? .floating : NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    // MARK: - Details

    func showDetails() {
        if details == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 820),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true
            )
            window.title = "RAM"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            // An empty toolbar makes the title bar tall enough to line the window buttons up with the title.
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.isReleasedWhenClosed = false
            window.backgroundColor = NSColor(Ink.page)
            window.contentMinSize = NSSize(width: 940, height: 560)
            window.delegate = self
            window.contentView = NSHostingView(rootView: DetailsView(store: store))
            window.center()
            window.setFrameAutosaveName("Details")
            details = window
        }
        store.isWindowOpen = true
        store.isWindowVisible = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        details?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Window events

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === details else { return }
        details = nil
        store.isWindowOpen = false
        store.isWindowVisible = false
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidMove(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        // Saved a moment later, because a display that comes or goes moves the card first and tells placePanel after.
        savingPlace?.cancel()
        savingPlace = Task {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: panel.frame.minX, y: panel.frame.maxY)), forKey: "panelTopLeft")
        }
    }

    /// Reads less often what nobody can see.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let isVisible = window.occlusionState.contains(.visible)
        if window === panel { store.isPanelVisible = isVisible }
        if window === details { store.isWindowVisible = isVisible }
    }
}

/// Click for details, drag to move. Clicks on the hover buttons and right-clicks go to SwiftUI.
final class PanelHostingView: NSHostingView<PanelView> {
    /// Where the hover buttons are, measured from the top left like SwiftUI does.
    var buttonsFrame: CGRect?
    var onClick: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let window, !event.modifierFlags.contains(.control), buttonsFrame?.contains(point) != true else {
            return super.mouseDown(with: event)
        }
        // performDrag returns at once and may swallow the mouse-up, so wait to see whether this is a click or a drag.
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { return onClick() }
            let (from, to) = (event.locationInWindow, next.locationInWindow)
            if hypot(to.x - from.x, to.y - from.y) > 3 { return window.performDrag(with: event) }
        }
    }
}
