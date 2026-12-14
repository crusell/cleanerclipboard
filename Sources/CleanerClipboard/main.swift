import AppKit

Bench.checkSandbox()
Bench.benchLaunch()
Bench.benchStack()
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
