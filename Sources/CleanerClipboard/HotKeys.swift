import Carbon.HIToolbox
import Observation
import ClipCore

/// System-wide hotkeys via Carbon. Needs no Accessibility permission.
@Observable
final class HotKeys {
    static let shared = HotKeys()
    /// Shortcuts that couldn't be registered because another app (or macOS) already owns them.
    private(set) var unavailable: Set<Shortcut> = []
    @ObservationIgnored private var actions: [UInt32: () -> Void] = [:]
    @ObservationIgnored private var refs: [EventHotKeyRef] = []
    @ObservationIgnored private var installed = false
    @ObservationIgnored private var isSuspended = false
    @ObservationIgnored private var bindings: [(Shortcut, () -> Void)] = []

    /// Replaces all hotkeys. While suspended they are registered later, by `resume`.
    func set(_ bindings: [(Shortcut, () -> Void)]) {
        self.bindings = bindings
        if !isSuspended { resume() }
    }

    /// Temporarily releases all hotkeys (e.g. while recording a new shortcut).
    func suspend() {
        isSuspended = true
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }

    func resume() {
        suspend()
        isSuspended = false
        let failed = Set(bindings.filter { !register($0.0, action: $0.1) }.map(\.0))
        if failed != unavailable { unavailable = failed }
    }

    /// Returns false if the combination is already taken.
    private func register(_ s: Shortcut, action: @escaping () -> Void) -> Bool {
        install()
        let id = UInt32(actions.count + 1)
        var ref: EventHotKeyRef?
        // Without the option macOS never reports a clash, and both apps would act on the keys.
        let status = RegisterEventHotKey(UInt32(s.keyCode), UInt32(s.modifiers), EventHotKeyID(signature: 0x4343_4C50, id: id),
                                         GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { return false }
        actions[id] = action
        refs.append(ref)
        return true
    }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), hotKeyHandler, 1, &spec, nil, nil)
    }
}

private nonisolated func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = hk.id
    MainActor.assumeIsolated { HotKeys.shared.fire(id) }   // Carbon delivers on the main thread
    return noErr
}
