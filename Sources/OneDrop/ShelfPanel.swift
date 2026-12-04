import AppKit
import Combine
import SwiftUI

/// Borderless, non-activating floating panel: it never steals focus from the app you are working in.
final class ShelfPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: T.panelWidth, height: T.emptyHeight),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovableByWindowBackground = false   // only the header moves it (WindowMover)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        title = "One Drop"
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Root view of the panel: the drop target for everything dragged onto the shelf.
final class DropView: NSView {
    private let store: ShelfStore
    var onDropped: () -> Void = {}

    init(store: ShelfStore) {
        self.store = store
        super.init(frame: .zero)
        registerForDraggedTypes(ShelfStore.acceptedTypes)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { store.isTargeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { store.isTargeted = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        store.isTargeted = false
        guard sender.draggingSource == nil else { return false }
        let ok = store.ingest(sender.draggingPasteboard)
        if ok { onDropped() }
        return ok
    }

    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Drags that start on the shelf itself are not drops onto it.
        guard sender.draggingSource == nil else { return [] }
        if !store.isTargeted { store.isTargeted = true }
        return .copy
    }
}

/// Shows, hides, sizes and places the panel.
final class ShelfPanelController {
    let panel = ShelfPanel()
    private let store: ShelfStore
    private var cancellables = Set<AnyCancellable>()
    private var placing = false
    private var shownForDrag = false
    private var droppedDuringDrag = false

    init(store: ShelfStore) {
        self.store = store

        let drop = DropView(store: store)
        drop.onDropped = { [weak self] in self?.droppedDuringDrag = true }

        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = T.panelRadius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let host = NSHostingView(rootView: ShelfView(store: store, onHide: { [weak self] in self?.hide() }))
        if #available(macOS 13.0, *) { host.sizingOptions = [] }
        host.autoresizingMask = [.width, .height]

        panel.contentView = drop
        drop.addSubview(glass)
        glass.frame = drop.bounds
        glass.addSubview(host)
        host.frame = glass.bounds

        store.$items.map(\.count).removeDuplicates().dropFirst()
            .sink { [weak self] count in
                guard let self else { return }
                // An empty shelf has no reason to float on screen: once the last item is dragged out,
                // removed or cleared it hides, and the next drag brings it back.
                if count == 0, self.isVisible, !self.shownForDrag { self.hide() } else { self.resize(items: count) }
            }
            .store(in: &cancellables)

        store.onAdded = { [weak self] in
            guard let self, !self.isVisible || self.panel.alphaValue < 1 else { return }
            self.show()
        }

        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel)
            .sink { [weak self] _ in self?.rememberPosition() }
            .store(in: &cancellables)
    }

    var isVisible: Bool { panel.isVisible }

    /// The shortcut: hides the shelf when it is on the screen you're using, otherwise brings it there.
    func toggle() { isVisible && onMouseScreen ? hide() : show() }

    func show() {
        shownForDrag = false
        present()
    }

    func hide() {
        shownForDrag = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = T.fast
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.panel.alphaValue == 0 else { return }
            self.panel.orderOut(nil)
        })
    }

    /// Another app started a drag.
    func dragBegan() {
        droppedDuringDrag = false
        if isVisible {
            if !onMouseScreen { present() }   // follow the drag to the screen it started on
            return
        }
        shownForDrag = true
        present()
    }

    /// Something was dropped on the menu bar icon during this drag: the shelf stays up to show it.
    func droppedElsewhere() {
        droppedDuringDrag = true
        if !isVisible { show() }
    }

    /// That drag ended. If the shelf only opened for it and got nothing, it goes away again.
    func dragEnded() {
        store.isTargeted = false
        guard shownForDrag else { return }
        // File promises arrive a moment after the drop; give them time before deciding.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.shownForDrag else { return }
            self.shownForDrag = false
            // Nothing kept yet (no drop, or a slow file still arriving): hide. A late file shows it again.
            if !self.droppedDuringDrag || self.store.items.isEmpty { self.hide() }
        }
    }

    private func present() {
        let size = NSSize(width: T.panelWidth, height: T.panelHeight(items: store.items.count))
        placing = true
        panel.setFrame(NSRect(origin: origin(for: size), size: size), display: true)
        placing = false
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = T.fast
            panel.animator().alphaValue = 1
        }
    }

    private func resize(items: Int) {
        let h = T.panelHeight(items: items)
        var frame = panel.frame
        guard frame.height != h else { return }
        frame.origin.y = frame.maxY - h   // keep the top edge where it is
        frame.size.height = h
        placing = true
        panel.setFrame(frame, display: true, animate: panel.isVisible)
        placing = false
    }

    /// The screen the pointer is on: where the user is working right now.
    private static func mouseScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    private var onMouseScreen: Bool {
        guard let screen = Self.mouseScreen() else { return true }
        return screen.frame.intersects(panel.frame) && panel.screen == screen
    }

    private static func key(for screen: NSScreen) -> String {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0
        return "panelSpot.\(id)"
    }

    /// Always on the screen the pointer is on. Each screen remembers where the user last left the shelf
    /// (as a distance from its top-right corner); a screen with no memory gets the right edge.
    private func origin(for size: NSSize) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = Self.mouseScreen()
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = vf.maxX - size.width - T.screenInset
        var top = mouse.y + size.height / 2
        if let screen, let spot = UserDefaults.standard.array(forKey: Self.key(for: screen)) as? [Double], spot.count == 2 {
            x = vf.maxX - CGFloat(spot[0])
            top = vf.maxY - CGFloat(spot[1])
        }
        x = min(max(x, vf.minX + T.screenInset), vf.maxX - size.width - T.screenInset)
        top = min(max(top, vf.minY + size.height + T.screenInset), vf.maxY - T.screenInset)
        return NSPoint(x: x, y: top - size.height)
    }

    private func rememberPosition() {
        guard !placing, panel.isVisible, let screen = panel.screen else { return }
        let vf = screen.visibleFrame
        UserDefaults.standard.set([Double(vf.maxX - panel.frame.minX), Double(vf.maxY - panel.frame.maxY)],
                                  forKey: Self.key(for: screen))
    }
}

/// Drag here to move the shelf (the header and the empty box). Rows never move it: they drag their item.
struct WindowMover: NSViewRepresentable {
    func makeNSView(context: Context) -> MoverView { MoverView() }
    func updateNSView(_ v: MoverView, context: Context) {}

    final class MoverView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
