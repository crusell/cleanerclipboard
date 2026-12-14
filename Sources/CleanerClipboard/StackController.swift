import AppKit
import ClipCore
import ClipStore
import Observation

/// Stack mode wired up: feeds `StackMachine` its inputs and carries out its outputs. The machine is saved on
/// every change, so a stack survives quitting, and the paste tap exists only while a stack is on.
@Observable
final class StackController {
    private(set) var machine: StackMachine
    @ObservationIgnored let tap = PasteTap()
    /// After every change, so the notch and the watcher can follow.
    @ObservationIgnored var onChange: () -> Void = {}
    /// False in benchmarks: they report pastes themselves and never watch the keyboard.
    @ObservationIgnored var watchesKeys = true

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let write: ([Representation]) -> Void

    /// The saved stack, if any. `write` puts representations on the watched pasteboard.
    init(store: Store, endsWhenEmpty: Bool, write: @escaping ([Representation]) -> Void) {
        self.store = store
        self.write = write
        var machine = (try? store.loadStack()) ?? StackMachine()
        machine.endsWhenEmpty = endsWhenEmpty
        self.machine = machine
        tap.onPaste = { [weak self] in self?.send(.pasteSeen) }
    }

    var isOn: Bool { machine.isOn }

    /// The setting "End the stack when it is empty".
    var endsWhenEmpty: Bool {
        get { machine.endsWhenEmpty }
        set {
            guard newValue != machine.endsWhenEmpty else { return }
            machine.endsWhenEmpty = newValue
            save()
        }
    }

    /// At launch: a stack that was on when the app quit carries on, with its next item back on the pasteboard.
    func resume() {
        let outputs = machine.resume()
        save()
        carryOut(outputs)
        changed()
    }

    func toggle() {
        send(machine.isOn ? .end : .start)
    }

    func send(_ input: StackMachine.Input) {
        var machine = machine
        let outputs = machine.handle(input)
        guard machine != self.machine || !outputs.isEmpty else { return }
        self.machine = machine
        save()
        carryOut(outputs)
        changed()
    }

    /// Accessibility access was granted or taken away.
    func accessChanged() {
        updateTap()
    }

    private func carryOut(_ outputs: [StackMachine.Output]) {
        for output in outputs {
            // The count and the end are shown by whoever follows `onChange`.
            guard case .load(let id) = output, let reps = try? store.representations(of: id), !reps.isEmpty else { continue }
            write(reps)
        }
    }

    private func save() {
        try? store.saveStack(machine)
    }

    private func changed() {
        updateTap()
        onChange()
    }

    private func updateTap() {
        if machine.isOn, watchesKeys { tap.install() } else { tap.remove() }
    }
}
