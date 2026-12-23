import AppKit
import CatalogCore
import SwiftUI

/// Shown above the conversation when nothing can answer yet: the agent isn't installed or signed in,
/// or the catalog's MCP server doesn't answer.
struct SetupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.statuses.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for your AI agent…").foregroundStyle(.secondary)
            }
        } else if !model.isReady {
            if model.anyAgentReady {
                Notice(text: "\(model.agent.name) isn’t available yet. Set it up below, or pick the agent marked green above.")
            } else {
                Notice(text: "No AI agent is available, so questions can’t be answered yet. Set up \(model.agent.name) below, or pick the other agent above. You need only one.")
            }
            AgentSetup(agent: model.agent)
        } else if case .down(let reason) = model.endpointStatus {
            Card {
                Text("The catalog isn’t answering").font(.headline)
                Text("The MCP server at \(model.endpoint.url.absoluteString) isn’t working. \(reason)").textSelection(.enabled)
                Text("Check your connection. If the catalog’s MCP server has moved, change its address in Settings.").foregroundStyle(.secondary)
                HStack {
                    CheckAgain()
                    SettingsLink { Text("Settings…") }
                }
            }
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 11))
    }
}

struct CheckAgain: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(model.isChecking ? "Checking…" : "Check Again") { Task { await model.check() } }
            .disabled(model.isChecking)
    }
}

/// Installs an agent and signs in to it, one button each
struct AgentSetup: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    @State private var code = ""

    var body: some View {
        let state = model.statuses[agent]?.state ?? .notInstalled
        let run = model.setups[agent]
        Card {
            HStack(spacing: 8) {
                AgentIcon(agent: agent, size: 22)
                Text("Set up \(agent.name)").font(.title3.bold())
            }
            Text("\(agent.name) is \(agent.company)’s AI agent. This app asks it your questions and gives it the catalog’s search tools. \(agent.accountNote)")
                .foregroundStyle(.secondary)
            if agent == .claude, state == .notInstalled, Self.hasClaudeDesktop {
                Text("You have the Claude desktop app. This app needs Claude Code, which is a separate free download for the same account.")
                    .foregroundStyle(.secondary)
            }

            step(1, "Install \(agent.name)", done: state != .notInstalled,
                 detail: "Runs \(agent.company)’s own installer from \(agent.installerURL.host() ?? ""), into your home folder. No administrator password.") {
                Button("Install") { model.install(agent) }
                    .buttonStyle(.borderedProminent)
                    .disabled(run?.isRunning == true)
            }
            step(2, "Sign in with your \(agent.accountName) account", done: state == .ready,
                 detail: "Opens your browser. Come back here when you’ve signed in.") {
                if state == .notInstalled {
                    Button("Sign In") {}.disabled(true)
                } else {
                    Button("Sign In") { model.signIn(agent) }
                        .buttonStyle(.borderedProminent)
                        .disabled(run?.isRunning == true)
                }
            }

            if let run { progress(run) }

            DisclosureGroup("Use Terminal instead") {
                VStack(alignment: .leading, spacing: 8) {
                    if state == .notInstalled { CommandLine(command: agent.installCommand) }
                    CommandLine(command: agent.signInCommand)
                    HStack {
                        CheckAgain()
                        Link("\(agent.name) documentation", destination: agent.docs)
                    }
                }
                .padding(.top, 6)
            }
            .font(.callout)
        }
    }

    private static let hasClaudeDesktop = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil

    private func step(_ number: Int, _ title: String, done: Bool, detail: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title3)
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .accessibilityLabel(done ? "Done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if !done { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            if !done { button() }
        }
    }

    @ViewBuilder
    private func progress(_ run: AppModel.SetupRun) -> some View {
        if run.isRunning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(run.step == .install ? "Installing. This can take a minute or two…" : "Waiting for you to sign in in your browser…")
                Spacer()
                Button("Cancel") { model.cancelSetup(agent) }
            }
            if run.step == .signIn {
                if let page = run.page { Link("Browser didn’t open? Open the sign-in page", destination: page).font(.callout) }
                if agent == .claude {
                    HStack {
                        TextField("If the page shows a code, paste it here", text: $code).textFieldStyle(.roundedBorder)
                        Button("Continue") {
                            model.sendSignInCode(code, to: agent)
                            code = ""
                        }
                        .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        } else if let failed = run.failed {
            Notice(text: "\(failed) Try again, or use Terminal below.")
        }
        if run.step == .install || run.failed != nil, !run.log.isEmpty {
            Text(run.log.trimmingCharacters(in: .whitespacesAndNewlines).suffix(1200))
                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

private struct CommandLine: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack {
            Text(command).font(.callout.monospaced()).textSelection(.enabled)
            Spacer()
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
    }
}
