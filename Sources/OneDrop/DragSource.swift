import AppKit
import SwiftUI

/// AppKit drag source behind each row (and the "Drag all" handle), so drag-out is fully controlled:
/// other apps always get a copy, never a move of the user's file.
struct DragSource: NSViewRepresentable {
    let ids: [UUID]
    let store: ShelfStore
    var menu = true

    func makeNSView(context: Context) -> DragSourceView {
        let v = DragSourceView()
        v.ids = ids
        v.store = store
        v.showsMenu = menu
        return v
    }

    func updateNSView(_ v: DragSourceView, context: Context) {
        v.ids = ids
        v.store = store
        v.showsMenu = menu
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var ids: [UUID] = []
    weak var store: ShelfStore?
    var showsMenu = true
    private var downEvent: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downEvent = event
        if event.clickCount == 2 { store?.open(ids) }
    }

    override func mouseUp(with event: NSEvent) { downEvent = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent, let store else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        downEvent = nil

        let start = convert(down.locationInWindow, from: nil)
        var dragItems: [NSDraggingItem] = []
        for (i, item) in store.items(for: ids).enumerated() {
            guard let writer = store.pasteboardWriter(item) else { continue }
            let d = NSDraggingItem(pasteboardWriter: writer)
            let offset = CGFloat(min(i, 4)) * 4
            let frame = NSRect(x: start.x - T.thumb / 2 + offset, y: start.y - T.thumb / 2 - offset,
                               width: T.thumb, height: T.thumb)
            d.setDraggingFrame(frame, contents: store.picture(item))
            dragItems.append(d)
        }
        let kinds = store.items(for: ids).map { item -> String in
            let ext = item.fileURL?.pathExtension ?? ""
            let attrs = item.fileURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
            let perms = (attrs?[.posixPermissions] as? Int).map { String($0, radix: 8) } ?? "-"
            return "\(item.kind.rawValue)/\(ext)/owned:\(item.owned)/exists:\(store.exists(item))/perm:\(perms)"
        }
        DiagLog.write("drag out start: \(kinds.joined(separator: "; ")), writers \(dragItems.count)")
        guard !dragItems.isEmpty else { NSSound.beep(); return }
        let session = beginDraggingSession(with: dragItems, event: down, source: self)
        session.draggingFormation = .stack
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let target = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        DiagLog.write("drag out end: operation \(operation.rawValue), front app \(target)")
        guard operation != [], Settings.removeAfterDragOut else { return }
        store?.remove(ids)
    }

    // MARK: Right-click menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard showsMenu, let store else { return nil }
        let items = store.items(for: ids)
        guard let item = items.first else { return nil }
        let m = NSMenu()
        if item.kind == .file, store.exists(item) { m.addItem(action("Quick Look", #selector(quickLookItem))) }
        m.addItem(action("Open", #selector(openItem)))
        if item.kind == .file, store.exists(item) { m.addItem(action("Show in Finder", #selector(revealItem))) }
        m.addItem(action("Copy", #selector(copyItem)))
        m.addItem(.separator())
        m.addItem(action("Remove from shelf", #selector(removeItem)))
        return m
    }

    private func action(_ title: String, _ sel: Selector) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        mi.target = self
        return mi
    }

    @objc private func openItem() { store?.open(ids) }
    @objc private func quickLookItem() {
        guard let store else { return }
        QuickLooker.shared.show(store.items(for: ids).filter { store.exists($0) }.compactMap(\.fileURL))
    }
    @objc private func revealItem() { store?.reveal(ids) }
    @objc private func copyItem() { store?.copy(ids) }
    @objc private func removeItem() { store?.remove(ids) }
}
