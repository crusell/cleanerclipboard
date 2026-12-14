import AppKit

Bench.checkSandbox()
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
