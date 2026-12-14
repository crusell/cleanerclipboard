import AppKit

Bench.checkSandbox()
Bench.benchLaunch()
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
