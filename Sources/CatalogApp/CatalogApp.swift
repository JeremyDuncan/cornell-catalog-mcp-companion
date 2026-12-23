import AppKit
import CatalogCore
import SwiftUI

@main
struct CatalogApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window(AppModel.title, id: "main") {
            MainView()
                .environment(model)
                .tint(.cornellRed)
                .onAppear { delegate.connect(model) }
        }
        .defaultSize(width: 980, height: 760)
        .commands { AppCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
                .tint(.cornellRed)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?

    func connect(_ model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        QuickAsk.shared.start { model.askFromElsewhere($0) }
        NSRegisterServicesProvider(self, "AskTheCornellCatalog") // NSPortName in Info.plist
        NSUpdateDynamicServices()
    }

    /// Services → Find at Cornell, on text selected in any app
    @objc func findAtCornell(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let text = (pasteboard.string(forType: .string) ?? "").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return error.pointee = "No text was selected." }
        model?.askFromElsewhere("Does Cornell have this, and is it available now? “\(text.prefix(300))”")
    }

    /// With the question box on, the app stays open so its shortcut keeps working
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { QuickAsk.shared.shortcut == .off }
    func applicationWillTerminate(_ notification: Notification) { CLIProcess.stopAll() }
}

struct AppCommands: Commands {
    let model: AppModel
    @AppStorage("keepOnTop") private var keepOnTop = false

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { model.newChat() }.keyboardShortcut("n")
            Button("Quick Question…") { QuickAsk.shared.toggle() }
        }
        CommandGroup(replacing: .saveItem) {
            Menu("Save Conversation As") {
                ForEach(ConversationFormat.allCases) { format in
                    Button(format.label) { Saver.save(model.current, as: format, links: model.links) }
                }
            }
            .disabled(model.current == nil || model.isAnswering)
        }
        CommandGroup(before: .windowArrangement) {
            Toggle("Keep on Top of Other Windows", isOn: $keepOnTop).keyboardShortcut("t", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .help) {
            Button("Ask a Librarian…") { model.askLibrarian() }
            Divider()
            ForEach(AgentID.allCases) { agent in Link("\(agent.name) Help", destination: agent.docs) }
        }
    }
}

extension ShapeStyle where Self == Color {
    /// Cornell red, lighter in dark mode so that text in it stays readable
    static var cornellRed: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 0.93, green: 0.42, blue: 0.40, alpha: 1)
                : NSColor(srgbRed: 0xB3 / 255, green: 0x1B / 255, blue: 0x1B / 255, alpha: 1)
        })
    }
}
