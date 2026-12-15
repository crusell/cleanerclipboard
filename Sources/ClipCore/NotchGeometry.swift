// CoreGraphics for its geometry types only.
import CoreGraphics

/// What `NotchGeometry` needs of an `NSScreen`, in AppKit's global coordinates (y up).
public struct ScreenInfo: Equatable, Sendable {
    public var frame: CGRect
    /// `safeAreaInsets.top`.
    public var safeAreaTop: CGFloat
    /// Widths of `auxiliaryTopLeftArea` and `auxiliaryTopRightArea`; nil when the screen has none.
    public var auxiliaryLeftWidth: CGFloat?
    public var auxiliaryRightWidth: CGFloat?

    public init(frame: CGRect, safeAreaTop: CGFloat = 0, auxiliaryLeftWidth: CGFloat? = nil, auxiliaryRightWidth: CGFloat? = nil) {
        self.frame = frame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryLeftWidth = auxiliaryLeftWidth
        self.auxiliaryRightWidth = auxiliaryRightWidth
    }
}

/// Frames of the closed, widened and open states on one screen. Pure: rebuilt when screens change.
public struct NotchGeometry: Equatable, Sendable {
    public static let panelWidth: CGFloat = 700
    public static let previewWidth: CGFloat = 900
    /// Extra width on each side after a copy and while a stack is on.
    public static let copiedWidening: CGFloat = 80
    public static let stackWidening: CGFloat = 70
    public static let pillSize = CGSize(width: 110, height: 24)
    public static let pillInset: CGFloat = 5
    /// How far below the top edge the panel hangs on a screen without a notch.
    public static let panelDrop: CGFloat = 8
    /// The small pill always shown at the top centre of a screen without a notch, in the menu bar. It sits
    /// inside the copied pill, so that covers it.
    public static let restingPillSize = CGSize(width: 72, height: 18)

    public let screen: CGRect
    /// The camera housing; nil on a screen without a notch (external, older, or rotated).
    public let notch: CGRect?

    public init(_ info: ScreenInfo) {
        screen = info.frame
        // A notch is the gap between the two auxiliary areas, as tall as the top safe area.
        if info.safeAreaTop > 0, let left = info.auxiliaryLeftWidth, let right = info.auxiliaryRightWidth {
            let width = info.frame.width - left - right
            notch = width > 0
                ? CGRect(x: info.frame.minX + left, y: info.frame.maxY - info.safeAreaTop, width: width, height: info.safeAreaTop)
                : nil
        } else {
            notch = nil
        }
    }

    public var hasNotch: Bool { notch != nil }

    /// Where the hover sensor sits: the notch itself, or the resting pill and the gap above it, so the pointer
    /// pushed against the top edge still finds it.
    public var hoverArea: CGRect {
        notch ?? centred(CGSize(width: Self.restingPillSize.width, height: Self.pillInset + Self.restingPillSize.height), top: 0)
    }

    /// The resting pill; nil under a notch, which stands in for it.
    public var restingPill: CGRect? {
        notch == nil ? centred(Self.restingPillSize, top: Self.pillInset) : nil
    }

    /// The black shape shown for a moment after a copy.
    public var copied: CGRect { widened(by: Self.copiedWidening) }

    /// The black shape shown while a stack is on.
    public var stack: CGRect { widened(by: Self.stackWidening) }

    /// A pill at the top centre with room for a longer message; the notch shape when there is a notch.
    public func copied(pillWidth: CGFloat) -> CGRect {
        notch == nil ? centred(CGSize(width: min(pillWidth, screen.width), height: Self.pillSize.height), top: Self.pillInset) : copied
    }

    /// The open panel: flush with the top under a notch, hanging just below the edge without one.
    public func panel(width: CGFloat = panelWidth, height: CGFloat) -> CGRect {
        let maxHeight = notch == nil ? screen.height - Self.panelDrop : screen.height
        let size = CGSize(width: min(width, screen.width), height: min(height, maxHeight))
        guard let notch else { return centred(size, top: Self.panelDrop) }
        return CGRect(x: notch.midX - size.width / 2, y: screen.maxY - size.height, width: size.width, height: size.height)
    }

    private func widened(by amount: CGFloat) -> CGRect {
        notch?.insetBy(dx: -amount, dy: 0) ?? centred(Self.pillSize, top: Self.pillInset)
    }

    private func centred(_ size: CGSize, top: CGFloat) -> CGRect {
        CGRect(x: screen.midX - size.width / 2, y: screen.maxY - top - size.height, width: size.width, height: size.height)
    }
}
