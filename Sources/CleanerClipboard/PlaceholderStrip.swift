import AppKit
import ClipCore
import Observation
import SwiftUI

/// What the strip shows: the request built from the digits typed, the style, and the text written for them.
@Observable
final class PlaceholderModel {
    private(set) var request = PlaceholderRequest()
    /// Starts as the setting; ⇥ changes it for this opening only.
    private(set) var style: PlaceholderStyle
    private(set) var text: PlaceholderText?
    /// Apple Intelligence is writing.
    private(set) var isWriting = false
    /// Said under the preview, e.g. when Apple Intelligence could not write and classic was used.
    private(set) var note: String?

    @ObservationIgnored private let topic: String
    @ObservationIgnored private var writing: Task<Void, Never>?
    /// ↩ was pressed while writing: paste once it is done.
    @ObservationIgnored private var pastesWhenWritten = false
    @ObservationIgnored var onPaste: (PlaceholderText) -> Void = { _ in }
    @ObservationIgnored var onClose: () -> Void = {}

    init(style: PlaceholderStyle, topic: String) {
        self.style = style
        self.topic = topic
        write()
    }

    /// Digits, ⇥, Space, ↩ and ⎋. Every other key is taken too, so it does not beep or type into the app behind.
    func handle(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case 0x24, 0x4C: paste()
        case 0x35: cancel()
        case 0x30:
            style = style.next
            write()
        case 0x31: write()
        default:
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let digit = event.charactersIgnoringModifiers.flatMap(Int.init) else { return !event.modifierFlags.contains(.command) }
            request.type(digit)
            write()
        }
        return true
    }

    func paste() {
        if isWriting { pastesWhenWritten = true } else if let text { onPaste(text) }
    }

    func cancel() {
        onClose()
    }

    /// The strip closed: an answer still being written is not wanted.
    func stop() {
        writing?.cancel()
    }

    private func write() {
        writing?.cancel()
        note = nil
        pastesWhenWritten = false
        guard style == .appleIntelligence else {
            isWriting = false
            text = PlaceholderWriter.write(request, style: style)
            return
        }
        isWriting = true
        let request = request, topic = topic
        writing = Task { [weak self] in
            // Each digit typed would start a new answer; wait for a pause first.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let result = await AIWriter.write(request, topic: topic)
            guard !Task.isCancelled, let self else { return }
            switch result {
            case .success(let text): self.text = text
            case .failure(let reason):
                self.text = PlaceholderWriter.write(request, style: .classic)
                self.note = "\(reason.message) Lorem ipsum instead."
            }
            self.isWriting = false
            if self.pastesWhenWritten, let text = self.text { self.onPaste(text) }
        }
    }
}

struct PlaceholderView: View {
    let model: PlaceholderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(model.style.label)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.lime, in: Capsule())
                Text(model.request.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                if model.isWriting { ProgressView().controlSize(.small) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let headline = model.text?.headline {
                        Text(headline).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    }
                    ForEach(Array((model.text?.paragraphs ?? []).enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph).font(.system(size: 12)).foregroundStyle(Color.lightGrey)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.disabled)
            }
            .opacity(model.isWriting ? 0.4 : 1)
            .scrollIndicators(.never)
            if let note = model.note {
                Text(note).font(.system(size: 11)).foregroundStyle(.orange)
            }
            HStack(spacing: 14) {
                hint("1–9", "paragraphs")
                hint("2×", "no headline")
                hint("⇥", "style")
                hint("Space", "new")
                Spacer()
                hint("↩", "copy and paste")
            }
        }
        .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 16)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.lightGrey)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Color.key, in: RoundedRectangle(cornerRadius: 4))
            Text(label).font(.system(size: 11)).foregroundStyle(Color.grey)
        }
    }
}

/// Grows from the notch like the history panel.
private struct PlaceholderRoot: View {
    let model: PlaceholderModel
    let size: CGSize
    let start: CGSize
    let ear: CGFloat
    let notched: Bool
    @State private var open = false
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = open ? size : start
        let shape = PanelShape(ear: ear, radius: notched ? 24 : 20, roundsTop: !notched)
        ZStack(alignment: .top) {
            shape.fill(.black).frame(width: current.width + 2 * ear, height: current.height)
            PlaceholderView(model: model)
                .padding(.top, notched ? 30 : 0)
                .padding(.horizontal, ear)
                .frame(width: size.width + 2 * ear, height: size.height)
                .opacity(shown ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .onAppear {
            if reduceMotion {
                open = true
                withAnimation(.linear(duration: 0.08)) { shown = true }
            } else {
                withAnimation(.spring(duration: 0.18, bounce: 0)) { open = true }
                withAnimation(.easeOut(duration: 0.08).delay(0.1)) { shown = true }
            }
        }
    }
}

/// Opens and closes the strip. Like the history panel it takes keys without activating the app, so the
/// app in front stays the paste target.
final class PlaceholderController {
    static let size = CGSize(width: 620, height: 300)

    private var panel: NotchPanel?
    private var model: PlaceholderModel?
    private var monitors: [Any] = []
    var onPaste: (PlaceholderText, NSScreen?) -> Void = { _, _ in }
    var onClose: () -> Void = {}

    var isOpen: Bool { panel != nil }

    func toggle(style: PlaceholderStyle, topic: String) {
        if isOpen { close() } else if let screen = NSScreen.underPointer { open(on: screen, style: style, topic: topic) }
    }

    private func open(on screen: NSScreen, style: PlaceholderStyle, topic: String) {
        let model = PlaceholderModel(style: style, topic: topic)
        model.onClose = { [weak self] in self?.close() }
        model.onPaste = { [weak self, weak screen] text in
            self?.close()
            self?.onPaste(text, screen)
        }
        let geometry = screen.geometry
        let ear = geometry.hasNotch ? PanelController.ear : 0
        let height = Self.size.height + (geometry.hasNotch ? 30 : 0)
        let body = geometry.panel(width: Self.size.width, height: height)
        let start = geometry.notch?.size ?? NotchGeometry.pillSize
        let panel = NotchPanel(frame: body.insetBy(dx: -ear, dy: 0))
        let hosting = NSHostingView(rootView: PlaceholderRoot(model: model, size: body.size, start: start, ear: ear, notched: geometry.hasNotch))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.onResignKey = { [weak self, weak panel] in
            if let panel, self?.panel === panel { self?.close() }
        }
        self.panel = panel
        self.model = model
        panel.orderFrontRegardless()
        panel.makeKey()
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let model = self.model, event.window === self.panel else { return event }
            return model.handle(event) ? nil : event
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.close()
        } as Any)
    }

    func close() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        guard let panel else { return }
        self.panel = nil
        model?.stop()
        model = nil
        panel.orderOut(nil)
        onClose()
    }
}
