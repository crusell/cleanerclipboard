import AppKit

/// An agent app: no Dock icon and no main window. The notch panel arrives in a later phase.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
