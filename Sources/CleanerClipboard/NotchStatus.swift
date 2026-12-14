import AppKit
import ClipCore
import SwiftUI

/// The closed states: the notch widened for a moment after a copy, or kept wider while a stack is on; or the
/// pill at the top centre of a display without a notch. A small black window, shown only while there is
/// something to say. A passing message shows over the stack count, which comes back after it.
final class NotchStatus {
    enum Message: Equatable {
        case copied(Kind)
        /// Without Accessibility access the item is on the pasteboard and the person presses ⌘V.
        case pressPaste
        /// A stack is on with this many left to paste. Stays until the stack ends.
        case stack(Int)
    }

    static let ear: CGFloat = 10
    var onOpen: (NSScreen) -> Void = { _ in }
    var onMenu: (NSEvent, NSView) -> Void = { _, _ in }
    /// The passing message showing, if any.
    private(set) var message: Message?
    /// While the panel is open nothing is shown: the panel covers the notch.
    var isCovered = false {
        didSet { if isCovered != oldValue { refresh() } }
    }
    private var messagePlace: (NSScreen, Settings.NoNotch)?
    private var stack: (count: Int, noNotch: Settings.NoNotch)?
    private var window: NSPanel?
    /// What the window shows, and where.
    private var shown: (Message, NSScreen, Settings.NoNotch)?
    private var hiding: Task<Void, Never>?

    func show(_ message: Message, on screen: NSScreen, noNotch: Settings.NoNotch) {
        hiding?.cancel()
        self.message = message
        messagePlace = (screen, noNotch)
        refresh()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: message == .pressPaste ? .seconds(2) : .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    /// The stack count beside the notch, on the display the pointer is on; nil when no stack is on.
    func setStack(_ count: Int?, noNotch: Settings.NoNotch) {
        stack = count.map { ($0, noNotch) }
        refresh()
    }

    /// Ends the passing message; the stack count, if any, stays.
    func hide() {
        hiding?.cancel()
        hiding = nil
        message = nil
        messagePlace = nil
        refresh()
    }

    /// Shows what should be showing now, on the current displays.
    func refresh() {
        var wanted: (Message, NSScreen, Settings.NoNotch)?
        if !isCovered {
            if let message, let place = messagePlace {
                wanted = (message, place.0, place.1)
            } else if let stack, let screen = NSScreen.underPointer {
                wanted = (.stack(stack.count), screen, stack.noNotch)
            }
        }
        if let wanted, let shown, wanted.0 == shown.0, wanted.1 === shown.1, wanted.2 == shown.2, window != nil { return }
        window?.orderOut(nil)
        window = nil
        shown = nil
        guard let wanted else { return }
        present(wanted.0, on: wanted.1, noNotch: wanted.2)
    }

    private func present(_ message: Message, on screen: NSScreen, noNotch: Settings.NoNotch) {
        let geometry = screen.geometry
        guard geometry.hasNotch || noNotch == .pill else { return }
        let ear = geometry.hasNotch ? Self.ear : 0
        let shape = switch message {
        case .pressPaste: geometry.copied(pillWidth: 170)
        case .stack: geometry.stack
        case .copied: geometry.copied
        }
        let frame = shape.insetBy(dx: -ear, dy: 0)
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .notch
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: StatusView(message: message, notched: geometry.hasNotch, ear: ear))
        hosting.sizingOptions = []
        window.contentView = hosting
        if geometry.hasNotch {
            // The hover sensor under it takes the pointer.
            window.ignoresMouseEvents = true
        } else {
            let target = MouseTarget(frame: hosting.bounds)
            target.autoresizingMask = [.width, .height]
            target.onClick = { [weak self, weak screen] in if let screen { self?.onOpen(screen) } }
            target.onRightClick = { [weak self] event, view in self?.onMenu(event, view) }
            hosting.addSubview(target)
        }
        window.orderFrontRegardless()
        self.window = window
        shown = (message, screen, noNotch)
    }
}

private struct StatusView: View {
    let message: NotchStatus.Message
    let notched: Bool
    let ear: CGFloat

    var body: some View {
        Group {
            if notched {
                HStack {
                    leading
                    Spacer()
                    trailing
                }
                .padding(.horizontal, 12 + ear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PanelShape(ear: ear, radius: 13, roundsTop: false).fill(.black))
            } else {
                HStack(spacing: 6) {
                    switch message {
                    case .copied(let kind):
                        KindSymbol(kind: kind, size: 11)
                        Text("Copied").fontWeight(.semibold)
                        tick
                    case .pressPaste:
                        Text("Copied. Press ⌘V.").fontWeight(.semibold)
                    case .stack(let count):
                        StackSymbol(size: 11)
                        Text("Stack")
                        Spacer(minLength: 0)
                        CountBadge(count: count, height: 16, size: 11)
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, message.isStack ? 5 : 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Capsule().fill(.black))
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.white)
    }

    @ViewBuilder private var leading: some View {
        switch message {
        case .copied(let kind):
            HStack(spacing: 7) {
                KindSymbol(kind: kind, size: 12)
                Text(kind.label)
            }
        case .pressPaste:
            Text("Copied.").fontWeight(.semibold)
        case .stack:
            HStack(spacing: 7) {
                StackSymbol(size: 12)
                Text("Stack")
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        switch message {
        case .copied:
            HStack(spacing: 6) {
                Text("Copied").fontWeight(.semibold)
                tick
            }
        case .pressPaste:
            Text("Press ⌘V").fontWeight(.semibold)
        case .stack(let count):
            CountBadge(count: count, height: 20, size: 12)
        }
    }

    private var tick: some View {
        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.lime)
    }
}

extension NotchStatus.Message {
    var isStack: Bool { if case .stack = self { true } else { false } }
}

/// The count left to paste, in lime: it is what the next paste will be.
private struct CountBadge: View {
    let count: Int
    let height: CGFloat
    let size: CGFloat

    var body: some View {
        Text("\(count)")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, height / 2 - size / 2.4)
            .frame(minWidth: height, minHeight: height)
            .background(Color.lime, in: Capsule())
            .accessibilityLabel("\(count) to paste")
    }
}

struct StackSymbol: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "square.3.layers.3d").font(.system(size: size))
    }
}

private struct KindSymbol: View {
    let kind: Kind
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol).font(.system(size: size))
    }

    private var symbol: String {
        switch kind {
        case .text, .richText: "textformat"
        case .image: "photo"
        case .file: "doc"
        case .link: "link"
        case .colour: "paintpalette"
        }
    }
}
