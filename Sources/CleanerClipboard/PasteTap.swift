import AppKit
import Carbon.HIToolbox

/// Sees ⌘V pressed in other apps while a stack is on. Installed only while a stack is on and removed when it
/// ends. Its callback tests for ⌘V and nothing else, stores nothing, and passes every event through untouched.
///
/// A listen-only tap needs Input Monitoring. When that has not been granted, an active tap is used instead,
/// which Accessibility access covers; it still returns every event as it came. Neither is created without its
/// grant, so installing never brings up a system prompt.
final class PasteTap {
    /// How long the front app gets to read the pasteboard before the next item is put there.
    static let readDelay: Duration = .milliseconds(120)

    /// After a ⌘V in another app, once it has had time to read the pasteboard.
    var onPaste: () -> Void = {}
    /// While true, a ⌘V is not counted (it went to our own panel).
    var ignores: () -> Bool = { false }

    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    /// The key that types "v" in the layout in use when the tap was installed.
    private var keyCode = Int64(kVK_ANSI_V)

    var isInstalled: Bool { port != nil }

    @discardableResult
    func install() -> Bool {
        guard port == nil else { return true }
        let options: CGEventTapOptions
        if CGPreflightListenEventAccess() {
            options = .listenOnly
        } else if AXIsProcessTrusted() {
            options = .defaultTap
        } else {
            return false
        }
        keyCode = Int64(Paster.keyCode(for: "v") ?? kVK_ANSI_V)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: options,
                                           eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                                           callback: pasteTapCallback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        return true
    }

    func remove() {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(port)
        self.port = nil
        source = nil
    }

    /// macOS switches a tap off when it was slow or after some input; it is switched back on.
    fileprivate func reenable() {
        if let port { CGEvent.tapEnable(tap: port, enable: true) }
    }

    /// Exactly ⌘ and the "v" key, pressed by the person (our own ⌘V from the history is not a stack paste).
    fileprivate func keyDown(code: Int64, flags: CGEventFlags, fromUs: Bool) {
        let held = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        guard code == keyCode, held == .maskCommand, !fromUs, !ignores() else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.readDelay)
            self?.onPaste()
        }
    }
}

/// Called on the main run loop. Reads the key code, the modifiers and who posted the event; nothing else.
private nonisolated func pasteTapCallback(_: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                                          _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let info {
        let address = UInt(bitPattern: info)
        let disabled = type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
        let isKeyDown = type == .keyDown
        let code = isKeyDown ? event.getIntegerValueField(.keyboardEventKeycode) : 0
        let flags = isKeyDown ? event.flags : []
        let fromUs = isKeyDown && event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
        MainActor.assumeIsolated {
            guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
            let tap = Unmanaged<PasteTap>.fromOpaque(pointer).takeUnretainedValue()
            if disabled { tap.reenable() } else if isKeyDown { tap.keyDown(code: code, flags: flags, fromUs: fromUs) }
        }
    }
    return Unmanaged.passUnretained(event)
}
