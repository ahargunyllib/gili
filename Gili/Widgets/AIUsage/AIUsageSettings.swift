import SwiftUI

/// The AI section in Settings: the keys for the keyed cards. Keys go in the Keychain only.
struct AIUsageSettings: View {
    let service: AIUsageService

    var body: some View {
        SecretKeyField(
            title: "OpenRouter key",
            account: OpenRouterClient.keyAccount,
            help: "A management key (openrouter.ai › Settings › Management keys) shows the balance and the whole account's spend. A standard API key shows its own spend, limit and free requests.",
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
        TypedKeySettings(service: service)
        PlanCardsSettings(service: service)
        AccountsSettings(service: service)
        NoticesSettings(service: service)
        PrivacySettings(service: service)
    }
}

/// Privacy mode: blur names and money while the screen is shared or recorded.
private struct PrivacySettings: View {
    @Bindable var service: AIUsageService

    var body: some View {
        Toggle("Blur names and money while the screen is shared", isOn: $service.privacyMode)
        Text("While a screen share or a screen recording runs, the AI page and its pops blur account names, emails and dollar amounts. Percents, counts and limit names stay readable.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// The tools read from keys I type. Each one with every key saved gets a card.
private struct TypedKeySettings: View {
    let service: AIUsageService

    var body: some View {
        Text("Tools with a typed key")
            .font(.headline)
        ForEach(service.typedKeyProviders, id: \.id) { provider in
            ForEach(provider.keyFields, id: \.account) { field in
                SecretKeyField(
                    title: provider.keyFields.count > 1 ? "\(provider.title) \(field.title.lowercased())" : field.title,
                    account: field.account,
                    help: field.help,
                    isSecret: field.isSecret
                ) { service.setKey($0, field: field, provider: provider.id) }
            }
            // Another account of the same tool, with its own keys and card.
            ForEach(service.keyAccounts[provider.id] ?? [], id: \.self) { account in
                let name = service.defaultName(of: LimitID.card(provider.id, account: account))
                ForEach(provider.keyFields, id: \.account) { field in
                    SecretKeyField(
                        title: "\(name) \(field.title.lowercased())",
                        account: PlanAccount.keychainAccount(field, account: account),
                        help: field.help,
                        isSecret: field.isSecret
                    ) { service.setKey($0, field: field, provider: provider.id, account: account) }
                }
                Button("Remove \(name)") { service.removeKeyAccount(provider: provider.id, account: account) }
            }
            Button("Add Another \(provider.title) Key") { service.addKeyAccount(provider: provider.id) }
                .controlSize(.small)
        }
        Text("Each key is saved in the Keychain and sent only to its own service. Gili only reads with it: it never spends, claims or changes anything. A tool with no key has no card. Another key gets its own card, like \"Ollama 2\".")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// Which coding tools have a card. Each one set up on this Mac joins the card list.
private struct PlanCardsSettings: View {
    let service: AIUsageService

    var body: some View {
        let tools = service.setUpPlans
        LabeledContent("Coding tools") {
            Text(tools.isEmpty ? "None set up on this Mac" : tools.map { service.defaultName(of: $0.id) }.joined(separator: ", "))
                .foregroundStyle(.secondary)
        }
        Text("A card shows for each tool signed in on this Mac: \(PlanProviders.all.filter(\.keyFields.isEmpty).map(\.title).joined(separator: ", ")). Gili reads each sign-in and never changes it.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .onAppear { service.findSetUpPlans() }
        LayoutSettings(service: service)
    }
}

/// More than one account: each Claude Code config folder, each Codex home folder, and the
/// Merge switch that turns a tool's accounts into one card.
private struct AccountsSettings: View {
    let service: AIUsageService

    var body: some View {
        Text("Accounts")
            .font(.headline)
        let claude = AIUsageService.Card.claude
        ForEach(service.claudeAccounts, id: \.service) { account in
            LabeledContent(service.defaultName(of: account.card)) {
                Text(account.name ?? (account.account == nil ? "~/.claude" : account.configDir?.path ?? "Config folder not found"))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        MergeToggle(service: service, provider: claude, title: "Claude")
        Text("Each Claude Code config folder (CLAUDE_CONFIG_DIR) has its own sign-in, and each gets a card. Gili finds them by their Keychain item names and reads each sign-in without changing it.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .task { await service.findClaudeAccounts() }

        ForEach(service.homeProviders, id: \.id) { provider in
            let accounts = service.accounts(for: provider)
            ForEach(accounts, id: \.id) { account in
                LabeledContent(service.defaultName(of: account.id)) {
                    HStack {
                        Text(account.name ?? account.provider.homeFolder?.path ?? "")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if account.account != nil, let home = account.provider.homeFolder {
                            Button("Remove") { service.removeHome(home.standardizedFileURL.path, provider: provider.id) }
                        }
                    }
                }
            }
            Button("Add \(provider.title) Folder…") { pickHome(for: provider) }
                .controlSize(.small)
            MergeToggle(service: service, provider: provider.id, title: provider.title)
            Text("Add another CODEX_HOME folder to see its account too. Gili reads its auth.json and never changes it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Asks for a home folder, hidden folders shown, like `~/.codex-work`.
    private func pickHome(for provider: any PlanProvider) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = .homeDirectory
        panel.message = "Pick a \(provider.title) home folder, the one with auth.json."
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.addHome(url, provider: provider.id)
    }
}

/// The Merge switch for one tool. It shows only while the tool has more than one account.
private struct MergeToggle: View {
    let service: AIUsageService
    let provider: String
    let title: String

    var body: some View {
        if service.accountCards(provider).count > 1 {
            Toggle("Merge \(title) accounts into one card", isOn: Binding(
                get: { service.merged.contains(provider) },
                set: { service.setMerged($0, provider: provider) }
            ))
            Text("Percent limits average what's left, money and counts add up, and the reset is the soonest one. Point at a row to see each account.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// The cards in page order, and the limits of each card. Drag a row to move it; the switch
/// hides or shows it. Hidden cards and limits stay in the lists, so a switch brings each back.
private struct LayoutSettings: View {
    let service: AIUsageService

    private static let rowHeight: CGFloat = 30

    var body: some View {
        let cards = service.orderedCards
        Text("Cards")
            .font(.headline)
        List {
            ForEach(cards, id: \.self) { card in
                LayoutRow(title: service.defaultName(of: card), isOn: Binding(
                    get: { service.layout.showsCard(card) },
                    set: { service.setShowsCard($0, card) }
                )) {
                    CardNameField(card: card, service: service)
                }
            }
            .onMove { service.moveCards(fromOffsets: $0, toOffset: $1) }
        }
        .frame(minHeight: CGFloat(cards.count) * Self.rowHeight + 8)
        Text("Drag a card to move it on the page. Type a name and press Return to rename it; an empty name goes back to its own. A hidden tool card isn't read. You can also right-click a card on the page.")
            .font(.caption)
            .foregroundStyle(.secondary)

        ForEach(cards.filter { !service.orderedLimits(of: $0).isEmpty }, id: \.self) { card in
            let limits = service.orderedLimits(of: card)
            Text("\(service.name(of: card)) limits")
                .font(.headline)
            List {
                ForEach(limits) { limit in
                    LayoutRow(title: limit.title, isOn: limitBinding(limit.id)) {
                        Text(limit.title)
                    }
                }
                .onMove { service.moveLimits(of: card, fromOffsets: $0, toOffset: $1) }
            }
            .frame(minHeight: CGFloat(limits.count) * Self.rowHeight + 8)
        }

        // Hidden limits the latest reads don't have, so they can still come back.
        let unread = service.layout.hiddenLimits
            .filter { id in !service.orderedLimits(of: id.card).contains { $0.id == id } }
            .sorted { $0.description < $1.description }
        if !unread.isEmpty {
            Text("Hidden limits not in the latest read")
                .font(.headline)
            ForEach(unread, id: \.self) { id in
                Toggle("\(service.name(of: id.card)): \(id.key)", isOn: limitBinding(id))
            }
        }
        Text("Drag a limit to move it in its card. Hidden limits leave the page and never pop. You can also right-click a limit on the page.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func limitBinding(_ id: LimitID) -> Binding<Bool> {
        Binding(
            get: { service.layout.hiddenLimits.contains(id) == false },
            set: { service.setShowsLimit($0, id) }
        )
    }
}

/// One row in a reorder list: a drag handle, its content, and a show switch.
private struct LayoutRow<Content: View>: View {
    let title: String
    let isOn: Binding<Bool>
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
            content
                .foregroundStyle(isOn.wrappedValue ? .primary : .secondary)
            Spacer()
            Toggle("Show \(title)", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.vertical, 2)
    }
}

/// A card's name. Return saves it.
private struct CardNameField: View {
    let card: String
    let service: AIUsageService
    @State private var text = ""

    var body: some View {
        TextField(service.defaultName(of: card), text: $text, prompt: Text(service.defaultName(of: card)))
            .textFieldStyle(.plain)
            .labelsHidden()
            .onAppear { text = service.layout.names[card] ?? "" }
            .onChange(of: service.layout.names[card]) { _, name in text = name ?? "" }
            .onSubmit { service.rename(card, to: text) }
    }
}

/// The limit notices, all off by default. They cover Claude, OpenRouter and the tool cards.
private struct NoticesSettings: View {
    @Bindable var service: AIUsageService

    var body: some View {
        Toggle("Pop at a warning level", isOn: $service.notices.warning)
        if service.notices.warning {
            Stepper(value: $service.notices.warningLevel, in: PlanNoticeSettings.warningRange, step: PlanNoticeSettings.levelStep) {
                Text("At \(Int(service.notices.warningLevel))% left")
            }
        }
        Toggle("Pop at a critical level", isOn: $service.notices.critical)
        if service.notices.critical {
            Stepper(value: $service.notices.criticalLevel, in: service.notices.criticalLevels, step: PlanNoticeSettings.levelStep) {
                Text("At \(Int(service.notices.criticalLevel))% left")
            }
        }
        Toggle("Pop when a limit is burning fast", isOn: $service.notices.burningFast)
        Toggle("Pop to use it or lose it", isOn: $service.notices.useItOrLoseIt)
        Toggle("Pop when a limit runs out", isOn: $service.notices.ranOut)
        Toggle("Pop when a limit is back after its reset", isOn: $service.notices.backAfterReset)
        Toggle("Pop when a balance falls under $1", isOn: $service.notices.lowBalance)
        Text("Critical stays at least 5 points under the warning. Burning fast means the limit runs out before its reset at this pace; it pops again only after the pace falls back to 90%. Use it or lose it pops when a limit with a window longer than a day resets within 24 hours and more than half is left; dollar caps never pop it. Each notice pops once per reset window, and a drop past two levels pops only the lower one.")
            .font(.caption)
            .foregroundStyle(.secondary)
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
    /// False for a value that isn't secret, like an organization name: it shows once saved.
    var isSecret = true
    let save: (String) -> Void

    @State private var draft = ""
    @State private var isSaved = false
    @State private var savedText: String?

    var body: some View {
        LabeledContent(title) {
            if isSaved {
                HStack {
                    Text(savedText ?? "Saved in Keychain")
                        .foregroundStyle(.secondary)
                    Button("Remove") {
                        save("")
                        isSaved = false
                    }
                }
            } else {
                HStack {
                    Group {
                        if isSecret {
                            SecureField("Paste key", text: $draft)
                        } else {
                            TextField("Type it", text: $draft)
                        }
                    }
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
            .task {
                let value = await Keychain.loadGiliSecret(account)
                isSaved = value != nil
                savedText = isSecret ? nil : value
            }
    }

    private func commit() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        save(key)
        draft = ""
        isSaved = true
        savedText = isSecret ? nil : key
    }
}
