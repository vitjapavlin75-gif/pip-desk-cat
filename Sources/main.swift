import AppKit
import SwiftUI
import ServiceManagement

let pipPort: UInt16 = 47821

final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { true }   // so you can type into "Other…"
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = PetStore()
    let server = HookServer(port: pipPort)
    var panel: PetPanel!
    var statusItem: NSStatusItem!
    var hotRects: [CGRect] = []
    var mouseTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil); return
        }
        NSApp.setActivationPolicy(.accessory)
        buildPanel()
        buildStatusItem()

        let store = self.store
        server.onRequest = { req in store.handle(req) }
        server.onFailure = { err in
            let a = NSAlert()
            a.messageText = "Pip couldn't listen on port \(pipPort)"
            a.informativeText = "Is another copy of Pip already running?\n\n\(err.localizedDescription)"
            a.runModal()
        }
        do { try server.start() } catch { server.onFailure?(error) }

        // Only the pet, bubbles and card catch the mouse; the rest of the window is click-through.
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClickThrough() }
        }
    }

    // MARK: window

    func buildPanel() {
        let size = NSSize(width: Layout.width, height: Layout.height)
        panel = PetPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let root = RootView(
            store: store,
            onPetClick: { [weak self] in self?.petClicked() },
            onPetMenu: { [weak self] e, v in
                guard let self else { return }
                NSMenu.popUpContextMenu(self.makeMenu(), with: e, for: v)
            },
            onDragEnd: { [weak self] in self?.savePosition() },
            onHotRects: { [weak self] rects in
                self?.hotRects = rects
                self?.keepOnScreen()
            }
        )
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        panel.setFrameOrigin(savedOrigin() ?? defaultOrigin())
        panel.orderFrontRegardless()
    }

    func defaultOrigin() -> NSPoint {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        // pet sits on the right edge, halfway up, so bubbles fit above and the question card below
        let petCenterY = vf.midY
        return NSPoint(x: vf.maxX - Layout.width + 20,
                       y: petCenterY - Layout.bottomH - Layout.petH / 2)
    }

    func savedOrigin() -> NSPoint? {
        guard let s = UserDefaults.standard.string(forKey: "origin") else { return nil }
        let p = NSPointFromString(s)
        let petRect = NSRect(x: p.x + Layout.width / 2 - 40, y: p.y + Layout.bottomH + 20, width: 80, height: 80)
        return NSScreen.screens.contains { $0.frame.intersects(petRect) } ? p : nil
    }

    func savePosition() {
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "origin")
    }

    func updateClickThrough() {
        guard let panel, panel.isVisible else { return }
        let m = NSEvent.mouseLocation
        let f = panel.frame
        let p = CGPoint(x: m.x - f.minX, y: f.maxY - m.y)  // top-left origin, like SwiftUI
        let inside = hotRects.contains { $0.insetBy(dx: -4, dy: -4).contains(p) }
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
    }

    /// If a bubble or question card would spill off the screen, nudge the window back.
    func keepOnScreen() {
        guard let panel, !hotRects.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
        let f = panel.frame
        let union = hotRects.reduce(CGRect.null) { $0.union($1) }
        let screenRect = NSRect(x: f.minX + union.minX, y: f.maxY - union.maxY, width: union.width, height: union.height)
        guard let vf = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        var dy: CGFloat = 0, dx: CGFloat = 0
        if screenRect.minY < vf.minY { dy = vf.minY - screenRect.minY + 6 }
        else if screenRect.maxY > vf.maxY { dy = vf.maxY - screenRect.maxY - 6 }
        if screenRect.minX < vf.minX { dx = vf.minX - screenRect.minX + 6 }
        else if screenRect.maxX > vf.maxX { dx = vf.maxX - screenRect.maxX - 6 }
        if dx != 0 || dy != 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                panel.animator().setFrameOrigin(NSPoint(x: f.minX + dx, y: f.minY + dy))
            }
        }
    }

    func petClicked() {
        if let s = store.notices.first { store.open(s) }
    }

    // MARK: menu

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "Pip")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in makeMenu().items { menu.addItem(item.copy() as! NSMenuItem) }
    }

    func makeMenu() -> NSMenu {
        let m = NSMenu()
        let w = store.working.count, n = store.notices.count
        let status = NSMenuItem(title: w + n == 0 ? "Pip is waiting for Claude" : "\(w) working · \(n) to check", action: nil, keyEquivalent: "")
        status.isEnabled = false
        m.addItem(status)
        m.addItem(.separator())
        m.addItem(item(panel.isVisible ? "Hide Pip" : "Show Pip", #selector(toggleVisible)))
        m.addItem(item("Clear notifications", #selector(clearNotices)))
        m.addItem(.separator())
        m.addItem(item("Answer questions & permissions on Pip", #selector(toggleCatch), on: store.catchQuestions))
        let away = item("   …only when Claude's window isn't in front", #selector(toggleAway), on: store.onlyWhenAway)
        away.isEnabled = store.catchQuestions
        m.addItem(away)
        m.addItem(item("Sounds", #selector(toggleSounds), on: store.sounds))
        m.addItem(item("Open at login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        m.addItem(item("Reset position", #selector(resetPosition)))
        m.addItem(.separator())
        m.addItem(item("Quit Pip", #selector(quit)))
        return m
    }

    func item(_ title: String, _ sel: Selector, on: Bool? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        if let on { i.state = on ? .on : .off }
        return i
    }

    @objc func toggleVisible() { panel.isVisible ? panel.orderOut(nil) : panel.orderFrontRegardless() }
    @objc func clearNotices() { store.clearNotices() }
    @objc func toggleCatch() { store.catchQuestions.toggle() }
    @objc func toggleAway() { store.onlyWhenAway.toggle() }
    @objc func toggleSounds() { store.sounds.toggle() }
    @objc func resetPosition() {
        UserDefaults.standard.removeObject(forKey: "origin")
        panel.setFrameOrigin(defaultOrigin())
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Couldn't change login item"; a.informativeText = error.localizedDescription; a.runModal()
        }
    }
    @objc func quit() {
        for p in store.pending { p.request.respond(nil) }  // hand any open questions back to Claude
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
