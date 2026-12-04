import AppKit
import Carbon.HIToolbox

/// A system-wide keyboard shortcut through Carbon's hot-key API, which needs no Accessibility permission.
final class HotKey {
    /// ⌃⌥D: "D" for drop. Not used by macOS itself.
    static let keyCode = UInt32(kVK_ANSI_D)
    static let modifiers = UInt32(controlKey | optionKey)
    static let menuKey = "d"
    static let menuModifiers: NSEvent.ModifierFlags = [.control, .option]

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
            guard let user else { return noErr }
            let hk = Unmanaged<HotKey>.fromOpaque(user).takeUnretainedValue()
            DispatchQueue.main.async { hk.action() }
            return noErr
        }, 1, &spec, me, &handler)
        let id = EventHotKeyID(signature: OSType(0x4F4E4450), id: 1) // "ONDP"
        let status = RegisterEventHotKey(Self.keyCode, Self.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        DiagLog.write("hot key registered: \(status == noErr)")
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
