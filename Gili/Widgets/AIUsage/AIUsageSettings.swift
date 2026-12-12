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
