import CatalogCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var problem: String?
    @State private var isSaving = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Catalog") {
                TextField("MCP server", text: $address, prompt: Text(CatalogEndpoint.example))
                    .onSubmit(save)
                    .onChange(of: address) { problem = nil }
                HStack {
                    Spacer()
                    Button(address == model.address ? "Test Connection" : "Save", action: save).disabled(isSaving || address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let problem {
                    row(.red, problem)
                } else if address != model.address {
                    row(.gray, "Not saved yet", "Saving starts a new chat with this server.")
                } else if !model.hasServer {
                    row(.orange, "No server yet", "Enter the address of your library catalog’s MCP server.")
                } else if isSaving {
                    row(.gray, "Connecting…")
                } else {
                    switch model.endpointStatus {
                    case .up(let server, let tools): row(.green, "Connected to \(server)", "\(tools.count) tools: \(tools.joined(separator: ", "))")
                    case .down(let reason): row(.red, "This server isn’t answering", reason)
                    case nil: row(.gray, "Not checked yet")
                    }
                }
                Toggle(isOn: $model.opensRecordsOnServerSite) {
                    Text("Open records on this server’s site")
                    Text("Record links point to the production catalog. When on, they open at \(model.hasServer ? model.endpoint.site.absoluteString : "this server’s own site") instead.")
                }
            }
            Section("From any app") {
                Picker("Quick question shortcut", selection: Binding(get: { QuickAsk.shared.shortcut }, set: { QuickAsk.shared.shortcut = $0 })) {
                    ForEach(QuickAsk.Shortcut.allCases) { Text($0.label).tag($0) }
                }
                if QuickAsk.shared.isTaken { row(.orange, "Another app is using this shortcut", "Pick a different one.") }
                Text("Opens a small question box over whatever you’re doing. While it’s on, the app keeps running after you close its window. You can also select a title in any app and choose Services → Find at Cornell.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("AI agents") {
                ForEach(AgentID.allCases) { agent in agentRow(agent) }
                CheckAgain()
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .frame(minHeight: 460)
        .onAppear { address = model.address }
        .task { await model.checkIfNeeded() }
    }

    private func save() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.setAddress(address)
                address = model.address
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func agentRow(_ agent: AgentID) -> some View {
        let status = model.statuses[agent]
        let run = model.setups[agent]
        return HStack {
            row(status?.state == .ready ? .green : status == nil ? .gray : .orange,
                agent.name, [status?.label ?? "Checking…", status?.version.map { "version \($0)" }].compactMap { $0 }.joined(separator: " · "))
            Spacer()
            if run?.isRunning == true {
                ProgressView().controlSize(.small)
                Button("Cancel") { model.cancelSetup(agent) }
            } else if status?.state == .notInstalled {
                Button("Install") { model.install(agent) }
            } else if status != nil {
                Button(status?.state == .ready ? "Sign In Again" : "Sign In") { model.signIn(agent) }
            }
        }
    }

    private func row(_ color: Color, _ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
    }
}
