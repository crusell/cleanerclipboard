import AppKit
import ApplicationServices
import ClipCore
import SwiftUI

/// What the guide shows. Re-read once a second while it is open, as macOS reports neither setting reliably.
@Observable
final class GuideStatus {
    private(set) var pasteAccess: NSPasteboard.AccessBehavior = .default
    private(set) var trusted = false

    /// Assigns only on change, so polling does not redraw the guide every second.
    func update(pasteAccess: NSPasteboard.AccessBehavior, trusted: Bool) {
        if pasteAccess != self.pasteAccess { self.pasteAccess = pasteAccess }
        if trusted != self.trusted { self.trusted = trusted }
    }
}

/// The welcome guide: what the app does, "Paste from other apps", Accessibility, the shortcuts and Launch at login.
final class OnboardingWindow: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindow()
    private var window: NSWindow?
    private var timer: Timer?
    private let status = GuideStatus()

    /// `pasteboard` is the watched one; its access setting is what the guide explains.
    func show(pasteboard: NSPasteboard, askForAccess: @escaping () -> Void) {
        Settings.shared.readLaunchAtLogin()
        NSApp.activate()
        if let window {
            window.level = .floating
            return window.present()
        }
        let status = status
        let recheck: @MainActor @Sendable () -> Void = { status.update(pasteAccess: pasteboard.accessBehavior, trusted: AXIsProcessTrusted()) }
        recheck()
        let t = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { recheck() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let w = Self.make(status, askForAccess: askForAccess) { [weak self] in self?.window?.performClose(nil) }
        w.delegate = self
        w.level = .floating   // stays above System Settings
        w.center()
        w.present()
        window = w
    }

    /// Lets the other windows open in front of the guide.
    func stopFloating() { window?.level = .normal }

    static func make(_ status: GuideStatus, askForAccess: @escaping () -> Void, done: @escaping () -> Void) -> NSWindow {
        let host = NSHostingController(rootView: OnboardingView(status: status, askForAccess: askForAccess, done: done))
        host.sizingOptions = [.preferredContentSize]
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.title = "Welcome to CleanerClipboard"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.setContentSize(host.view.fittingSize)
        return w
    }

    func windowDidBecomeKey(_ notification: Notification) { Settings.shared.readLaunchAtLogin() }

    /// Closed by the person, with Done or the close button: it does not open at launch again.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        Settings.shared.guideSeen = true
        return true
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        window?.giveBackFocus()
        window = nil
    }
}

enum SystemSettings {
    /// Where "Paste from other apps" is set.
    static func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(url) }
    }

    /// The Accessibility list, where CleanerClipboard is switched on.
    static func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }
}

private struct OnboardingView: View {
    let status: GuideStatus
    let askForAccess: () -> Void
    let done: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(width: 520)
        .frame(maxHeight: NSWindow.maxContentHeight)
    }

    private var content: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("Welcome to CleanerClipboard").font(.title.bold())
                Text("Everything you copy, kept in the notch. Open it, find what you need and press ↩ to paste it.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            NotchPicture().frame(height: 150)
            GlassEffectContainer(spacing: 10) {
                VStack(spacing: 10) {
                    pasteRow
                    accessRow
                }
            }
            shortcuts
            HStack {
                LaunchAtLoginToggle()
                Spacer()
                Button("Done", action: done).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 18)
        .frame(width: 520)
    }

    private var pasteRow: some View {
        let detail = switch status.pasteAccess {
        case .alwaysAllow: "Allowed, so copies from every app are recorded."
        case .alwaysDeny: "Set to deny, so nothing you copy is recorded. In Privacy & Security, set Paste from other apps to Allow for CleanerClipboard."
        default: "macOS asks before an app reads what another app copied. In Privacy & Security, set Paste from other apps to Allow for CleanerClipboard, or copies are not recorded."
        }
        return StepRow(symbol: "doc.on.clipboard", title: "Paste from other apps", detail: detail,
                       isDone: status.pasteAccess == .alwaysAllow, isNext: true, button: "Open Settings", action: SystemSettings.openPrivacy)
    }

    private var accessRow: some View {
        StepRow(symbol: "accessibility", title: "Accessibility access (optional)",
                detail: "Lets CleanerClipboard press ⌘V for you and see ⌘V while a stack is on. Nothing else is read. Without it, press ⌘V yourself.",
                isDone: status.trusted, isNext: status.pasteAccess == .alwaysAllow, button: "Grant access", action: askForAccess)
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Two shortcuts").font(.headline)
            ForEach(ShortcutAction.allCases, id: \.self) { action in
                HStack(spacing: 10) {
                    Text(Settings.shared.shortcuts[action]?.display ?? "None").foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                    Text(action.label)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Change them in Settings. With a stack on, each ⌘V pastes the next thing you copied.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StepRow: View {
    let symbol: String
    let title: String
    let detail: String
    let isDone: Bool
    /// The step to do now, if it is not done.
    let isNext: Bool
    let button: String
    let action: () -> Void

    var body: some View {
        let highlight = isNext && !isDone
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 28)
                .foregroundStyle(isDone ? .green : highlight ? Color.accentColor : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isDone {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green).accessibilityLabel("Done")
            } else if highlight {
                Button(button, action: action).buttonStyle(.glassProminent)
            } else {
                Button(button, action: action).buttonStyle(.glass)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .glassEffect(highlight ? .regular.tint(.accentColor.opacity(0.12)) : .regular, in: .rect(cornerRadius: 16))
    }
}

/// The notch with the history hanging from it: what the app does, in one picture.
private struct NotchPicture: View {
    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0xBE1565))
            Rectangle().fill(.black.opacity(0.25)).frame(height: 14)
            VStack(spacing: 4) {
                ForEach(0..<3) { row in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.key).frame(width: 14, height: 14)
                        RoundedRectangle(cornerRadius: 2).fill(Color.grey.opacity(0.6)).frame(width: [120, 90, 105][row], height: 5)
                        Spacer()
                        if row == 0 {
                            Text("↩").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.ink)
                                .frame(width: 18, height: 11).background(Color.lime, in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    .padding(.horizontal, 6).frame(height: 20)
                    .background(row == 0 ? Color.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(EdgeInsets(top: 28, leading: 8, bottom: 10, trailing: 8))
            .frame(width: 230)
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14).fill(.black))
        }
        .accessibilityElement()
        .accessibilityLabel("The history hangs from the notch, with the next paste marked.")
    }
}
