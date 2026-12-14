import AppKit
import ClipCore
import SwiftUI

/// The closed states: the notch widened for a moment after a copy, or the pill at the top centre of a
/// display without a notch. A small black window, shown only while there is something to say.
final class NotchStatus {
    enum Message: Equatable {
        case copied(Kind)
        /// Without Accessibility access the item is on the pasteboard and the person presses ⌘V.
        case pressPaste
    }

    static let ear: CGFloat = 10
    var onOpen: (NSScreen) -> Void = { _ in }
    var onMenu: (NSEvent, NSView) -> Void = { _, _ in }
    /// What is showing, if anything.
    private(set) var message: Message?
    private var window: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(_ message: Message, on screen: NSScreen, noNotch: Settings.NoNotch) {
        let geometry = screen.geometry
        guard geometry.hasNotch || noNotch == .pill else { return }
        hide()
        let ear = geometry.hasNotch ? Self.ear : 0
        let shape = message == .pressPaste ? geometry.copied(pillWidth: 170) : geometry.copied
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
        self.message = message
        hiding = Task { [weak self] in
            try? await Task.sleep(for: message == .pressPaste ? .seconds(2) : .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hiding?.cancel()
        hiding = nil
        window?.orderOut(nil)
        window = nil
        message = nil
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
                    }
                }
                .padding(.horizontal, 10)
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
        }
    }

    private var tick: some View {
        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.lime)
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
