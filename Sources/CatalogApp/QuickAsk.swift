import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A small question box that a keyboard shortcut opens over any app
@MainActor @Observable
final class QuickAsk {
    static let shared = QuickAsk()

    enum Shortcut: String, CaseIterable, Identifiable {
        case letterL, letterC, space, off

        var id: String { rawValue }
        var label: String {
            switch self {
            case .letterL: "⌃⌥⌘L"
            case .letterC: "⌃⌥⌘C"
            case .space: "⌥⇧Space"
            case .off: "Off"
            }
        }
        var key: (code: Int, modifiers: Int)? {
            switch self {
            case .letterL: (kVK_ANSI_L, controlKey | optionKey | cmdKey)
            case .letterC: (kVK_ANSI_C, controlKey | optionKey | cmdKey)
            case .space: (kVK_Space, optionKey | shiftKey)
            case .off: nil
            }
        }
    }

    var shortcut: Shortcut {
        didSet {
            UserDefaults.standard.set(shortcut.rawValue, forKey: "quickAsk")
            register()
        }
    }
    private(set) var isTaken = false

    private var ask: (String) -> Void = { _ in }
    @ObservationIgnored private var hotKey: EventHotKeyRef?
    @ObservationIgnored private var panel: NSPanel?

    private init() { shortcut = UserDefaults.standard.string(forKey: "quickAsk").flatMap(Shortcut.init) ?? .letterL }

    func start(_ ask: @escaping (String) -> Void) {
        self.ask = ask
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { QuickAsk.shared.toggle() }
            return noErr
        }, 1, &pressed, nil, nil)
        register()
    }

    private func register() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        isTaken = false
        guard let key = shortcut.key else { return }
        let id = EventHotKeyID(signature: 0x434F524E, id: 1) // "CORN"
        isTaken = RegisterEventHotKey(UInt32(key.code), UInt32(key.modifiers), id, GetApplicationEventTarget(), 0, &hotKey) != noErr
    }

    func toggle() {
        if panel?.isVisible == true { return close() }
        let panel = QuestionPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        let box = NSHostingView(rootView: QuestionBox { [weak self] text in
            self?.close()
            if let text { self?.ask(text) }
        }.tint(.cornellRed))
        box.safeAreaRegions = [] // no room for a title bar, which is hidden
        panel.contentView = box
        panel.setContentSize(box.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + screen.height * 0.68))
        }
        panel.onResign = { [weak self] in self?.close() }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func close() {
        let closing = panel
        panel = nil
        closing?.orderOut(nil)
    }
}

private final class QuestionPanel: NSPanel {
    var onResign: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        onResign()
    }
}

private struct QuestionBox: View {
    let done: (String?) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "books.vertical").foregroundStyle(Color.cornellRed)
            TextField("Ask the Cornell catalog…", text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit { if !text.trimmingCharacters(in: .whitespaces).isEmpty { done(text) } }
        }
        .font(.title2)
        .padding(18)
        .frame(width: 560)
        .onExitCommand { done(nil) }
        .onAppear { isFocused = true }
    }
}
