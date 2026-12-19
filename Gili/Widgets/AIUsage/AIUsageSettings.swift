import SwiftUI

/// The AI section in Settings: the keys for the keyed cards. Keys go in the Keychain only.
struct AIUsageSettings: View {
    let service: AIUsageService

    var body: some View {
        SecretKeyField(
            title: "OpenRouter management key",
            account: OpenRouterClient.keyAccount,
            help: "Create one at openrouter.ai › Settings › Management keys. Inference keys can't read the balance.",
            save: service.setOpenRouterKey
        )
        SecretKeyField(
            title: "Anthropic Admin key",
            account: AnthropicSpendClient.keyAccount,
            help: "An sk-ant-admin… key from Console › Settings › Admin keys. It shows this month's spend; Anthropic has no balance API.",
            save: service.setAnthropicKey
        )
        Text("Claude plan limits use Claude Code's sign-in. T3 Code needs no setup.")
            .font(.caption)
            .foregroundStyle(.secondary)
        PlanCardsSettings(service: service)
        NoticesSettings(service: service)
    }
}

/// A switch per coding tool card. Only tools set up on this Mac are listed.
private struct PlanCardsSettings: View {
    let service: AIUsageService

    var body: some View {
        let tools = service.setUpPlans
        LabeledContent("Coding tools") {
            if tools.isEmpty {
                Text("None set up on this Mac")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing) {
                    ForEach(tools, id: \.id) { provider in
                        Toggle(provider.title, isOn: Binding(
                            get: { !service.hiddenPlans.contains(provider.id) },
                            set: { service.setShowsPlan($0, id: provider.id) }
                        ))
                    }
                }
            }
        }
        Text("A card shows for each tool signed in on this Mac: \(PlanProviders.all.map(\.title).joined(separator: ", ")). Gili reads each sign-in and never changes it.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .onAppear { service.findSetUpPlans() }
    }
}

/// The limit notices, all off by default. They cover Claude, OpenRouter and the tool cards.
private struct NoticesSettings: View {
    @Bindable var service: AIUsageService

    var body: some View {
        Toggle(isOn: $service.notices.nearlyUsed) {
            Text("Pop when a limit is nearly used up")
        }
        if service.notices.nearlyUsed {
            Stepper(value: $service.notices.threshold, in: 50...99, step: 5) {
                Text("At \(Int(service.notices.threshold))%")
            }
        }
        Toggle("Pop when a limit runs out", isOn: $service.notices.ranOut)
        Toggle("Pop when a limit is back after its reset", isOn: $service.notices.backAfterReset)
        Toggle("Pop when a balance falls under $1", isOn: $service.notices.lowBalance)
        Text("While a notice is on, Gili reads the tool cards every 10 minutes, even with the island closed.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// A key field that saves to the Keychain and never shows the saved key.
struct SecretKeyField: View {
    let title: String
    let account: String
    let help: String
    let save: (String) -> Void

    @State private var draft = ""
    @State private var isSaved = false

    var body: some View {
        LabeledContent(title) {
            if isSaved {
                HStack {
                    Text("Saved in Keychain")
                        .foregroundStyle(.secondary)
                    Button("Remove") {
                        save("")
                        isSaved = false
                    }
                }
            } else {
                HStack {
                    SecureField("Paste key", text: $draft)
                        .frame(minWidth: 160)
                        .onSubmit(commit)
                    Button("Save", action: commit)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        Text(help)
            .font(.caption)
            .foregroundStyle(.secondary)
            .task { isSaved = await Keychain.loadGiliSecret(account) != nil }
    }

    private func commit() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        save(key)
        draft = ""
        isSaved = true
    }
}
