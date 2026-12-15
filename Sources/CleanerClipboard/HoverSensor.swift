import AppKit
import ClipCore

/// A transparent window over the notch (or the top centre strip of a display without one) with one tracking
/// area. No global mouse monitor and no timer while the pointer is elsewhere: it costs nothing until it arrives.
/// Resting there for 150 ms opens the panel; a click opens it at once; a right click shows the menu.
final class HoverSensor {
    static let dwell: Duration = .milliseconds(150)

    var onOpen: (NSScreen) -> Void = { _ in }
    var onMenu: (NSEvent, NSView) -> Void = { _, _ in }
    private var windows: [NSWindow] = []

    /// After the panel closes with the pointer still in the notch, it does not open again until the pointer has left.
    func disarmUnderPointer() {
        let point = NSEvent.mouseLocation
        for window in windows where NSMouseInRect(point, window.frame, false) {
            (window.contentView as? MouseTarget)?.isArmed = false
        }
    }

    /// The resting pills, hidden while the panel or the placeholder strip covers the top centre.
    private var pills: [NSView] = []
    var isCovered = false {
        didSet { for pill in pills { pill.isHidden = isCovered } }
    }

    /// Rebuilt when displays, Spaces or the settings change. Under a notch the sensor stays for clicks even
    /// with hover off. Without a notch it shows the resting pill, for clicks and hover, when the pill is on
    /// and the menu bar is visible.
    func rebuild(hover: Bool, noNotch: Settings.NoNotch) {
        for window in windows { window.orderOut(nil) }
        windows = []
        pills = []
        for screen in NSScreen.screens {
            let geometry = screen.geometry
            if !geometry.hasNotch {
                guard noNotch == .pill, screen.showsMenuBar else { continue }
            }
            let hovers = hover
            let window = NSPanel(contentRect: geometry.hoverArea, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = .notch
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            // Set on purpose: a clear window then still gets the pointer.
            window.ignoresMouseEvents = false
            let view = MouseTarget(frame: NSRect(origin: .zero, size: geometry.hoverArea.size))
            if hovers {
                view.onDwell = { [weak self, weak screen] in if let screen { self?.onOpen(screen) } }
            }
            view.onClick = { [weak self, weak screen] in if let screen { self?.onOpen(screen) } }
            view.onRightClick = { [weak self] event, view in self?.onMenu(event, view) }
            if let pill = geometry.restingPill {
                let shape = NSView(frame: pill.offsetBy(dx: -geometry.hoverArea.minX, dy: -geometry.hoverArea.minY))
                shape.wantsLayer = true
                shape.layer?.backgroundColor = NSColor.black.cgColor
                shape.layer?.cornerRadius = pill.height / 2
                shape.isHidden = isCovered
                view.addSubview(shape)
                pills.append(shape)
            }
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
        }
    }
}

/// A view that reports a click, a right click and, when `onDwell` is set, the pointer resting on it.
final class MouseTarget: NSView {
    var onClick: () -> Void = {}
    var onRightClick: (NSEvent, NSView) -> Void = { _, _ in }
    var onDwell: (() -> Void)? {
        didSet { updateTrackingAreas() }
    }
    /// False from a disarm until the pointer leaves.
    var isArmed = true
    private var dwell: Task<Void, Never>?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        guard onDwell != nil else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        dwell?.cancel()
        guard isArmed else { return }
        dwell = Task { [weak self] in
            try? await Task.sleep(for: HoverSensor.dwell)
            guard !Task.isCancelled, self?.isArmed == true else { return }
            self?.onDwell?()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isArmed = true
        dwell?.cancel()
        dwell = nil
    }

    override func mouseDown(with event: NSEvent) {
        dwell?.cancel()
        onClick()
    }

    override func rightMouseDown(with event: NSEvent) {
        dwell?.cancel()
        onRightClick(event, self)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
