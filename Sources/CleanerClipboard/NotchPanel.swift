import AppKit
import ClipCore
import SwiftUI

extension NSScreen {
    var geometry: NotchGeometry {
        NotchGeometry(ScreenInfo(frame: frame, safeAreaTop: safeAreaInsets.top,
                                 auxiliaryLeftWidth: auxiliaryTopLeftArea?.width, auxiliaryRightWidth: auxiliaryTopRightArea?.width))
    }

    /// The display the pointer is on.
    static var underPointer: NSScreen? {
        let point = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(point, $0.frame, false) } ?? main
    }

    /// False when the menu bar is hidden on this display, or an app is in full screen there.
    var showsMenuBar: Bool { frame.maxY - visibleFrame.maxY > 0.5 }
}

extension NSWindow.Level {
    /// Above the menu bar, so the panel can hang from the top edge over it.
    static let notch = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
}

/// Borderless and non-activating: it takes keys without activating the app, so the app in front keeps its
/// focus and selection and stays the paste target.
final class NotchPanel: NSPanel {
    var onResignKey: () -> Void = {}

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .notch
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey()
    }
}

/// The black shape: flush with the top edge, with small outward curves where it meets the menu bar (`ear`)
/// and rounded bottom corners. Without a notch, `ear` is 0 and every corner is rounded.
nonisolated struct PanelShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    var roundsTop: Bool

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let r = max(0, min(radius, h / 2, (w - 2 * ear) / 2))
        guard !roundsTop else { return Path(roundedRect: rect, cornerRadius: r, style: .continuous) }
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))
        p.addCurve(to: CGPoint(x: w - ear, y: ear), control1: CGPoint(x: w - ear * 7 / 12, y: 0), control2: CGPoint(x: w - ear, y: ear * 5 / 12))
        p.addLine(to: CGPoint(x: w - ear, y: h - r))
        p.addQuadCurve(to: CGPoint(x: w - ear - r, y: h), control: CGPoint(x: w - ear, y: h))
        p.addLine(to: CGPoint(x: ear + r, y: h))
        p.addQuadCurve(to: CGPoint(x: ear, y: h - r), control: CGPoint(x: ear, y: h))
        p.addLine(to: CGPoint(x: ear, y: ear))
        p.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: ear, y: ear * 5 / 12), control2: CGPoint(x: ear * 7 / 12, y: 0))
        p.closeSubpath()
        return p
    }
}

/// Grows from the notch outline (or the pill) to the panel in a 180 ms spring, the content fading in over
/// the last 80 ms. With Reduce Motion it only fades, in 80 ms.
struct PanelRoot: View {
    let model: HistoryModel
    /// The panel's size, and its width while previewing.
    let size: CGSize
    let previewWidth: CGFloat
    let start: CGSize
    let ear: CGFloat
    let notched: Bool
    @State private var open = false
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = model.previewing ? CGSize(width: previewWidth, height: size.height) : size
        let current = open ? size : start
        let shape = PanelShape(ear: ear, radius: notched ? 28 : 22, roundsTop: !notched)
        ZStack(alignment: .top) {
            shape.fill(.black).frame(width: current.width + 2 * ear, height: current.height)
            HistoryView(model: model)
                .padding(.horizontal, ear)
                .frame(width: size.width + 2 * ear, height: size.height)
                .opacity(shown ? 1 : 0)
                .mask(alignment: .top) { shape.frame(width: current.width + 2 * ear, height: current.height) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(reduceMotion && !shown ? 0 : 1)
        .environment(\.colorScheme, .dark)
        .onAppear {
            if reduceMotion {
                open = true
                withAnimation(.linear(duration: 0.08)) { shown = true }
            } else {
                withAnimation(.spring(duration: 0.18, bounce: 0)) { open = true }
                withAnimation(.easeOut(duration: 0.08).delay(0.1)) { shown = true }
            }
        }
    }
}

/// Opens and closes the panel. A new view and model for each opening, so no history is held while closed;
/// only the empty window is kept.
final class PanelController {
    static let height: CGFloat = 548
    static let ear: CGFloat = 12

    private(set) var panel: NotchPanel?
    private(set) var model: HistoryModel?
    /// The closed window, kept empty for the next opening: making a window is a few ms of each open.
    private var spare: NotchPanel?
    private var monitors: [Any] = []
    private let makeModel: () -> HistoryModel?
    /// After each close.
    var onClose: () -> Void = {}

    init(makeModel: @escaping () -> HistoryModel?) {
        self.makeModel = makeModel
    }

    var isOpen: Bool { panel != nil }

    func toggle() {
        if isOpen { close() } else if let screen = NSScreen.underPointer { open(on: screen) }
    }

    func open(on screen: NSScreen) {
        close()
        guard let model = makeModel() else { return }
        model.onClose = { [weak self] in self?.close() }
        let geometry = screen.geometry
        let ear = geometry.hasNotch ? Self.ear : 0
        let body = geometry.panel(height: Self.height)
        let wide = geometry.panel(width: NotchGeometry.previewWidth, height: Self.height)
        let start = geometry.notch?.size ?? NotchGeometry.pillSize
        let frame = body.insetBy(dx: -ear, dy: 0)
        let panel = spare ?? NotchPanel(frame: frame)
        spare = nil
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let hosting = NSHostingView(rootView: PanelRoot(model: model, size: body.size, previewWidth: wide.width, start: start, ear: ear, notched: geometry.hasNotch))
        hosting.sizingOptions = []
        panel.contentView = hosting
        // The window grows to the preview width and back; the content stays centred under the notch.
        model.onPreviewChange = { [weak panel] previewing in
            panel?.setFrame((previewing ? wide : body).insetBy(dx: -ear, dy: 0), display: true)
        }
        panel.onResignKey = { [weak self, weak panel] in
            if let panel, self?.panel === panel { self?.close() }
        }
        self.panel = panel
        self.model = model
        panel.orderFrontRegardless()
        panel.makeKey()

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let model = self.model, event.window === self.panel else { return event }
            return model.handlePreviewing(event) ? nil : event
        } as Any)
        // A click anywhere outside closes it. Only while open; nothing watches the mouse while closed.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.close()
        } as Any)
    }

    func close() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        guard let panel else { return }
        self.panel = nil
        model = nil
        panel.orderOut(nil)
        spare = panel
        // The view (and the history it shows) goes after the event that closed it, not inside it.
        DispatchQueue.main.async { [weak self] in
            if self?.spare === panel { panel.contentView = nil }
        }
        onClose()
    }
}
