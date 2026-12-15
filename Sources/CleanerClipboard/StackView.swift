import AppKit
import ClipCore
import ClipStore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The Stack tab: the order switch, start or end, and the rows in copy order with their turn. One per opening.
@Observable
final class StackModel {
    let controller: StackController
    /// Accessibility access, without which a stack cannot see ⌘V.
    let trusted: Bool
    /// The shortcut that starts or ends a stack; nil when cleared.
    let shortcut: String?
    /// The selected row, by position; nil selects the next one.
    var selection: Int?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var items: [Int64: Item] = [:]
    @ObservationIgnored var onAskForAccess: () -> Void = {}

    init(controller: StackController, store: Store, trusted: Bool, shortcut: String?) {
        self.controller = controller
        self.store = store
        self.trusted = trusted
        self.shortcut = shortcut
    }

    var machine: StackMachine { controller.machine }

    /// The highlighted row: the one chosen with the arrows, or else the next one.
    var selectedIndex: Int? {
        if let selection, machine.entries.indices.contains(selection) { return selection }
        return machine.entries.indices.first { machine.turn(ofEntryAt: $0) == 1 }
    }

    func item(_ id: Int64) -> Item? {
        if let item = items[id] { return item }
        let item = try? store.item(id)
        items[id] = item
        return item
    }

    func setOrder(_ order: StackOrder) {
        controller.send(.setOrder(order))
    }

    func toggle() {
        selection = nil
        controller.toggle()
    }

    /// The row being dragged, and the row it would land on.
    var dragging: Int?
    var dropTarget: Int?

    func move(from: Int, to: Int) {
        controller.send(.moveEntry(from: from, to: to))
        selection = to
    }

    func remove(at index: Int) {
        controller.send(.removeEntry(at: index))
        let count = machine.entries.count
        selection = count == 0 ? nil : min(index, count - 1)
    }

    /// ↑ ↓ select, ⌘⌫ removes. Other keys without ⌘ are taken so they do not beep.
    func handle(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command)
        let count = machine.entries.count
        switch event.keyCode {
        case 126, 125:
            guard count > 0 else { return true }
            let at = selectedIndex ?? 0
            let to = min(max(at + (event.keyCode == 126 ? -1 : 1), 0), count - 1)
            // ⌥⌘↑ ⌥⌘↓ move the selected row, as dragging does.
            if command, event.modifierFlags.contains(.option) { move(from: at, to: to) } else { selection = to }
        case 51 where command:
            if let index = selectedIndex { remove(at: index) }
        default:
            return !command
        }
        return true
    }
}

struct StackView: View {
    @Bindable var model: StackModel

    var body: some View {
        VStack(spacing: 0) {
            controls.padding(.top, 8)
            Text(model.machine.order.explanation)
                .font(.system(size: 13)).foregroundStyle(Color.grey)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 8)
            if !model.trusted { access.padding(.top, 10) }
            list.padding(.top, 10)
            footer
        }
    }

    private var controls: some View {
        HStack {
            HStack(spacing: 0) {
                ForEach(StackOrder.allCases, id: \.self) { order in
                    let on = model.machine.order == order
                    Button { model.setOrder(order) } label: {
                        Text(order.label)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .foregroundStyle(on ? Color.ink : Color.lightGrey)
                            .background(on ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.field, in: RoundedRectangle(cornerRadius: 10))
            Spacer()
            Button { model.toggle() } label: {
                Text(model.machine.isOn ? "End stack" : "Start a stack")
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .foregroundStyle(Color.lightGrey)
                    .background(Color.field, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 32)
    }

    /// Without Accessibility access a stack collects copies but cannot see ⌘V, so it never moves on.
    private var access: some View {
        HStack(spacing: 12) {
            Text("A stack needs Accessibility access to see each ⌘V. CleanerClipboard looks for ⌘V and nothing else.")
                .font(.system(size: 13)).foregroundStyle(Color.lightGrey)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.onAskForAccess() } label: {
                Text("Allow access")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .foregroundStyle(Color.ink)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.field, in: RoundedRectangle(cornerRadius: 12))
    }

    private var list: some View {
        let entries = model.machine.entries
        let selected = model.selectedIndex
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { index, id in
                        if let item = model.item(id) {
                            StackRow(item: item, turn: model.machine.turn(ofEntryAt: index) ?? 0, selected: index == selected)
                                .overlay(alignment: model.dragging.map { $0 < index } == true ? .bottom : .top) {
                                    if model.dropTarget == index, model.dragging != index {
                                        Capsule().fill(Color.lime).frame(height: 2).padding(.horizontal, 10)
                                    }
                                }
                                .opacity(model.dragging == index && model.dropTarget != nil ? 0.4 : 1)
                                .id(index)
                                .onTapGesture { model.selection = index }
                                .onDrag {
                                    model.dragging = index
                                    return NSItemProvider(object: StackRowDrop.marker as NSString)
                                }
                                .onDrop(of: [.plainText], delegate: StackRowDrop(model: model, index: index))
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .overlay {
                if entries.isEmpty {
                    Text(model.machine.isOn
                         ? "The stack is empty. Copy something and it lands here.\nUntil then ⌘V pastes as it always does."
                         : "Start a stack, then everything you copy lands here\nand each ⌘V pastes the next one.")
                        .font(.system(size: 14)).foregroundStyle(Color.grey).multilineTextAlignment(.center).lineSpacing(3)
                }
            }
            .onChange(of: model.selection) { _, index in
                if let index { proxy.scrollTo(index) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 18) {
            Hint(key: "⌘C", label: "Add to the stack")
            Hint(key: "⌘V", label: "Paste the next one")
            Hint(key: "⌘⌫", label: "Remove")
            Hint(key: "Drag", label: "Reorder")
            Hint(key: "Esc", label: model.machine.isOn ? "Close, the stack stays on" : "Close")
            Spacer()
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.grey)
        .padding(.horizontal, 6)
        .frame(height: 30)
    }
}

/// A row dropped on another row takes its place. The drag carries plain text: a type of our own would need
/// declaring in Info.plist, and undeclared it is never accepted. Text dragged in from elsewhere is refused,
/// since only a drag from this list sets `dragging`.
struct StackRowDrop: DropDelegate {
    static let marker = "CleanerClipboard stack row"
    let model: StackModel
    let index: Int

    func validateDrop(info: DropInfo) -> Bool { model.dragging != nil }

    func dropEntered(info: DropInfo) { model.dropTarget = index }

    func dropExited(info: DropInfo) {
        if model.dropTarget == index { model.dropTarget = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            model.dragging = nil
            model.dropTarget = nil
        }
        guard let from = model.dragging else { return false }
        model.move(from: from, to: index)
        return true
    }
}

/// One copy waiting in the stack: its turn, or the lime "Next" for the one ⌘V pastes.
struct StackRow: View {
    let item: Item
    let turn: Int
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            KindGlyph(item: item).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 14)).lineLimit(1)
                Text(HistoryModel.meta(item)).font(.system(size: 12)).foregroundStyle(Color.grey).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if turn == 1 {
                HStack(spacing: 6) {
                    Text("Next").fontWeight(.bold)
                    Text("⌘V").fontWeight(.semibold)
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Color.lime, in: RoundedRectangle(cornerRadius: 6))
            } else {
                Text("\(turn)").font(.system(size: 12)).foregroundStyle(Color.grey)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 34, minHeight: 22).background(Color.field, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Turn \(turn)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(selected ? Color.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}
