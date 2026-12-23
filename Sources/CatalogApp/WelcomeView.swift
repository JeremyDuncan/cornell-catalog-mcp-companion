import CatalogCore
import SwiftUI

/// The Cornell insignia, in Cornell red. The picture itself is white, so it's used for its shape only.
struct CornellInsignia: View {
    var size: CGFloat

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .renderingMode(.template)
                .foregroundStyle(Color.cornellRed)
                .frame(width: size, height: size)
                .accessibilityLabel("Cornell University insignia")
        }
    }

    private static let image = Bundle.main.url(forResource: "cornell-insignia", withExtension: "png").flatMap(NSImage.init(contentsOf:))
}

/// The first thing a new user sees: where is the catalog's MCP server? The rest of the app opens once it answers.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var problem: String?
    @State private var isConnecting = false
    @FocusState private var isTyping: Bool

    private var isEmpty: Bool { address.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 18) {
            CornellInsignia(size: 84)
            Text("Welcome to \(AppModel.title)").font(.title.bold())
            Text("To start, enter the address of the library catalog’s MCP server. If you don’t have it, ask whoever gave you this app.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("MCP server address", text: $address, prompt: Text(CatalogEndpoint.example))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .autocorrectionDisabled()
                    .focused($isTyping)
                    .onSubmit(connect)
                    .onChange(of: address) { problem = nil }
                Button("Connect", action: connect)
                    .buttonStyle(.borderedProminent)
                    .disabled(isEmpty || isConnecting)
            }
            .controlSize(.large)
            if isConnecting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting…").foregroundStyle(.secondary)
                }
            } else if let problem {
                Notice(text: problem)
            }
            Text("It’s kept on this Mac only. You can change it later in Settings.").font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 480)
        .padding(32)
        .frame(minWidth: 560, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .navigationTitle(AppModel.title)
        .onAppear { isTyping = true }
    }

    private func connect() {
        guard !isEmpty, !isConnecting else { return }
        isConnecting = true
        problem = nil
        Task {
            defer { isConnecting = false }
            do { try await model.connect(to: address) } catch { problem = error.localizedDescription }
        }
    }
}
