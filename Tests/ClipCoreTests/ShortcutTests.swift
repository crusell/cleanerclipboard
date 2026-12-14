import ClipCore
import Testing

@Suite struct ShortcutTests {
    @Test func defaults() {
        #expect(ShortcutAction.openPanel.defaultShortcut.display == "⇧⌘V")
        #expect(ShortcutAction.toggleStack.defaultShortcut.display == "⌃⌘V")
        #expect(ShortcutTable.defaults[.openPanel] == ShortcutAction.openPanel.defaultShortcut)
    }

    @Test func recordingNeedsCommandOrControlAndOneMore() {
        let v = 0x09
        #expect(Shortcut(keyCode: v, modifiers: Shortcut.shift | Shortcut.command, characters: "v")?.display == "⇧⌘V")
        #expect(Shortcut(keyCode: v, modifiers: Shortcut.control | Shortcut.option, characters: "v")?.display == "⌃⌥V")
        #expect(Shortcut(keyCode: v, modifiers: Shortcut.command, characters: "v") == nil)
        #expect(Shortcut(keyCode: v, modifiers: Shortcut.option | Shortcut.shift, characters: "v") == nil)
        #expect(Shortcut(keyCode: v, modifiers: 0, characters: "v") == nil)
    }

    @Test func specialKeyLabels() {
        #expect(Shortcut(keyCode: 0x31, modifiers: Shortcut.control | Shortcut.command, characters: " ")?.key == "Space")
        #expect(Shortcut(keyCode: 0x7A, modifiers: Shortcut.control | Shortcut.command, characters: "")?.key == "F1")
        #expect(Shortcut(keyCode: 0x21, modifiers: Shortcut.control | Shortcut.command, characters: "")?.key == "Key 33")
    }

    @Test func aShortcutBelongsToOneAction() {
        var table = ShortcutTable.defaults
        table[.toggleStack] = ShortcutAction.openPanel.defaultShortcut
        #expect(table[.openPanel] == nil)
        #expect(table[.toggleStack] == ShortcutAction.openPanel.defaultShortcut)
    }

    @Test func clearedStaysClearedThroughSaving() {
        var table = ShortcutTable.defaults
        table[.openPanel] = nil
        let restored = ShortcutTable(saved: table.saved)
        #expect(restored[.openPanel] == nil)
        #expect(restored[.toggleStack] == ShortcutAction.toggleStack.defaultShortcut)
        #expect(ShortcutTable(saved: ["unknown": ShortcutAction.openPanel.defaultShortcut]) == ShortcutTable(saved: [:]))
    }
}
