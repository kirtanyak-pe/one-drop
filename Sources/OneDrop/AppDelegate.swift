import AppKit
import ServiceManagement

enum Settings {
    private static let d = UserDefaults.standard

    static var showOnDrag: Bool {
        get { d.object(forKey: "showOnDrag") as? Bool ?? true }
        set { d.set(newValue, forKey: "showOnDrag") }
    }

    static var removeAfterDragOut: Bool {
        get { d.bool(forKey: "removeAfterDragOut") }
        set { d.set(newValue, forKey: "removeAfterDragOut") }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private let store = ShelfStore()
    private lazy var shelf = ShelfPanelController(store: store)
    private let watcher = DragWatcher()
    private var hotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "One Drop")
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Drop straight onto the menu bar icon. The status bar window passes drag events to its delegate.
        if let window = statusItem.button?.window {
            window.registerForDraggedTypes(ShelfStore.acceptedTypes)
            window.delegate = self
        }

        watcher.onStart = { [weak self] in
            guard Settings.showOnDrag else { return }
            self?.shelf.dragBegan()
        }
        watcher.onShake = { [weak self] in
            guard !Settings.showOnDrag else { return }
            self?.shelf.dragBegan()
        }
        watcher.onEnd = { [weak self] in self?.shelf.dragEnded() }
        watcher.start()

        hotKey = HotKey { [weak self] in self?.shelf.toggle() }

        if CommandLine.arguments.contains("--show") { shelf.show() }
    }

    // Rebuilt each time it opens, so every label and tick is current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let toggle = item(shelf.isVisible ? "Hide shelf" : "Show shelf", #selector(toggleShelf), key: HotKey.menuKey)
        toggle.keyEquivalentModifierMask = HotKey.menuModifiers
        menu.addItem(toggle)
        let clear = item("Clear shelf", #selector(clearShelf))
        clear.isEnabled = !store.items.isEmpty
        menu.addItem(clear)
        menu.addItem(.separator())
        let when = NSMenuItem(title: "Open the shelf", action: nil, keyEquivalent: "")
        when.isEnabled = false
        menu.addItem(when)
        menu.addItem(item("On every drag", #selector(setShowOnDrag), on: Settings.showOnDrag))
        menu.addItem(item("When I shake a drag", #selector(setShowOnShake), on: !Settings.showOnDrag))
        menu.addItem(.separator())
        menu.addItem(item("Remove items after dragging out", #selector(toggleRemoveAfter), on: Settings.removeAfterDragOut))
        menu.addItem(item("Open at login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())
        menu.addItem(item("Quit One Drop", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, on: Bool? = nil, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        mi.target = self
        if let on { mi.state = on ? .on : .off }
        return mi
    }

    @objc private func toggleShelf() { shelf.toggle() }
    @objc private func clearShelf() { store.clear() }
    @objc private func setShowOnDrag() { Settings.showOnDrag = true }
    @objc private func setShowOnShake() { Settings.showOnDrag = false }

    // MARK: Drops on the menu bar icon

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil else { return [] }   // not our own items
        statusItem.button?.highlight(true)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource == nil ? .copy : []
    }

    func draggingExited(_ sender: NSDraggingInfo?) { statusItem.button?.highlight(false) }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        statusItem.button?.highlight(false)
        guard sender.draggingSource == nil, store.ingest(sender.draggingPasteboard) else { return false }
        shelf.droppedElsewhere()
        return true
    }
    @objc private func toggleRemoveAfter() { Settings.removeAfterDragOut.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
