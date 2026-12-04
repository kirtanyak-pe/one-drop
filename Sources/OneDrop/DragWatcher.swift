import AppKit

/// Notices when any app starts a drag, and when that drag ends.
///
/// macOS has no "drag started" event. A drag writes to the shared drag pasteboard, so its change count
/// goes up. While the left button is held (seen through a global mouse monitor, which needs no
/// Accessibility permission) we check that count a few times a second. Nothing runs while the mouse is idle.
final class DragWatcher {
    var onStart: () -> Void = {}
    var onEnd: () -> Void = {}
    /// The pointer was shaken side to side during a drag (fires once per drag).
    var onShake: () -> Void = {}

    private let pasteboard = NSPasteboard(name: .drag)
    private var baseline = 0
    private var timer: Timer?
    private var monitor: Any?
    private(set) var isDragging = false
    private var shake = ShakeDetector()
    private var shaken = false

    func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.mouseDown()
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        timer?.invalidate()
        timer = nil
    }

    private func mouseDown() {
        baseline = pasteboard.changeCount
        timer?.invalidate()
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let held = NSEvent.pressedMouseButtons & 1 == 1
        if held, !isDragging, pasteboard.changeCount != baseline {
            isDragging = true
            shaken = false
            shake = ShakeDetector()
            onStart()
        }
        if held, isDragging, !shaken, shake.add(NSEvent.mouseLocation.x, at: ProcessInfo.processInfo.systemUptime) {
            shaken = true
            onShake()
        }
        if !held {
            timer?.invalidate()
            timer = nil
            if isDragging {
                isDragging = false
                onEnd()
            }
        }
    }
}

/// Spots a quick side-to-side shake: three changes of direction, each after at least 40 pt of travel,
/// within 0.8 s. Small wobbles and slow back-and-forth moves don't count.
struct ShakeDetector {
    static let minTravel: CGFloat = 40
    static let turns = 3
    static let window: TimeInterval = 0.8

    private var lastX: CGFloat?
    private var direction: CGFloat = 0
    private var anchor: CGFloat = 0
    private var turnTimes: [TimeInterval] = []

    /// Feeds one pointer x position; true when this sample completes a shake.
    mutating func add(_ x: CGFloat, at t: TimeInterval) -> Bool {
        defer { lastX = x }
        guard let lastX else { anchor = x; return false }
        let dx = x - lastX
        guard abs(dx) > 1 else { return false }
        let dir: CGFloat = dx > 0 ? 1 : -1
        if direction == 0 { direction = dir; anchor = lastX; return false }
        if dir != direction {
            if abs(lastX - anchor) >= Self.minTravel {
                turnTimes.append(t)
                turnTimes.removeAll { t - $0 > Self.window }
            }
            direction = dir
            anchor = lastX
        }
        return turnTimes.count >= Self.turns
    }
}
