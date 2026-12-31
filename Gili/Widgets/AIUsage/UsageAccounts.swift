import CryptoKit
import Foundation

// MARK: Claude Code accounts

/// One Claude Code sign-in. Each Claude Code config folder keeps its own Keychain item:
/// `Claude Code-credentials` for `~/.claude`, and `Claude Code-credentials-<8 hex>` for a
/// folder set with `CLAUDE_CONFIG_DIR`, where the hex starts the SHA-256 of the folder's path.
nonisolated struct ClaudeAccount: Equatable, Sendable {
    /// Nil for the first account, `~/.claude`. Else the item's 8-hex suffix.
    var account: String?
    /// The Keychain item's service name.
    var service: String
    /// The config folder, when Gili found the folder whose path hashes to the suffix.
    /// Nil for the first account, and for a suffix no folder matches.
    var configDir: URL?
    /// Who is signed in, from the folder's `.claude.json`: the email, else the display name.
    var name: String?

    var card: String { LimitID.card(ClaudeLimits.provider, account: account) }

    /// Claude Code in Terminal, in this account's config folder. Nil for a suffix no folder
    /// matches: starting Claude Code there would sign in the wrong account.
    var signIn: SignIn? {
        guard account != nil else { return ClaudeLimits.signIn }
        guard let configDir else { return nil }
        return .command("CLAUDE_CONFIG_DIR=\(ShellQuote.quote(configDir.path)) claude")
    }

    static let first = ClaudeAccount(account: nil, service: ClaudeCredentials.service)
}

nonisolated enum ClaudeAccounts {
    /// The account a Keychain item belongs to: nil for `Claude Code-credentials`, the suffix
    /// for `Claude Code-credentials-<8 hex>`. Any other item isn't Claude Code's.
    static func suffix(ofService service: String) -> String?? {
        let base = ClaudeCredentials.service
        if service == base { return .some(nil) }
        guard service.hasPrefix(base + "-") else { return nil }
        let suffix = String(service.dropFirst(base.count + 1))
        guard suffix.count == 8, suffix.allSatisfy(\.isHexDigit) else { return nil }
        return .some(suffix.lowercased())
    }

    /// The accounts from the Keychain's item names, the first account first, then the others
    /// by suffix. The first account is always there, so its card shows **Sign in** with no item.
    /// `folders` are the config folders to match against each suffix, and `name` reads who is
    /// signed in to a folder (nil for the first account's `~/.claude.json`).
    static func accounts(services: [String], folders: [URL], name: (URL?) -> String?) -> [ClaudeAccount] {
        var byHash: [String: URL] = [:]
        for folder in folders {
            let path = folder.standardizedFileURL.path
            byHash[AccountHash.short(path)] = byHash[AccountHash.short(path)] ?? folder
            byHash[AccountHash.short(path + "/")] = byHash[AccountHash.short(path + "/")] ?? folder
        }
        var first = ClaudeAccount.first
        first.name = name(nil)
        let suffixes = Set(services.compactMap { suffix(ofService: $0) ?? nil }).sorted()
        return [first] + suffixes.map { suffix in
            let folder = byHash[suffix]
            return ClaudeAccount(
                account: suffix,
                service: "\(ClaudeCredentials.service)-\(suffix)",
                configDir: folder,
                name: folder.flatMap { name($0) }
            )
        }
    }

    /// The email, else the display name, in a `.claude.json`'s `oauthAccount`.
    static func name(fromConfig data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = object["oauthAccount"] as? [String: Any] else { return nil }
        for key in ["emailAddress", "displayName"] {
            if let text = account[key] as? String, !text.isEmpty { return text }
        }
        return nil
    }

    /// Folders that may be Claude Code config folders: `~/.claude*` and `~/.config/claude*`,
    /// and `CLAUDE_CONFIG_DIR` if Gili was started with it.
    static func candidateFolders(home: URL = .homeDirectory) -> [URL] {
        let files = FileManager.default
        func folders(in parent: URL, prefix: String) -> [URL] {
            let names = (try? files.contentsOfDirectory(atPath: parent.path)) ?? []
            return names.filter { $0.hasPrefix(prefix) }.sorted().compactMap { name in
                var isFolder: ObjCBool = false
                let url = parent.appending(path: name, directoryHint: .isDirectory)
                return files.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? url : nil
            }
        }
        var found = folders(in: home, prefix: ".claude") + folders(in: home.appending(path: ".config"), prefix: "claude")
        if let configured = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !configured.isEmpty {
            found.append(URL(filePath: (configured as NSString).expandingTildeInPath, directoryHint: .isDirectory))
        }
        return found
    }

    /// Who is signed in to a config folder, from its `.claude.json`. The first account's is
    /// `~/.claude.json`. Read only.
    static func configName(_ folder: URL?, home: URL = .homeDirectory) -> String? {
        let file = folder?.appending(path: ".claude.json") ?? home.appending(path: ".claude.json")
        return (try? Data(contentsOf: file)).flatMap(name(fromConfig:))
    }

    /// Lists the Keychain's item names, never a password, and matches each to its folder.
    /// The Keychain call blocks, so this runs off the main actor.
    @concurrent
    static func discover() async -> [ClaudeAccount] {
        accounts(services: Keychain.genericPasswordServices(), folders: candidateFolders()) { configName($0) }
    }
}

// MARK: Tool accounts

/// One account of a plan tool: the tool, and which account it reads. A second Codex
/// account reads another `CODEX_HOME`; a second typed-key account reads its own keys.
nonisolated struct PlanAccount: Sendable {
    var provider: any PlanProvider
    /// Nil for the first account. A home folder's hash, or a typed key's number like "2".
    var account: String?
    /// Who is signed in, like an email, when the sign-in says.
    var name: String?

    /// The card id: `codex`, or `codex@<account>`.
    var id: String { LimitID.card(provider.id, account: account) }

    /// The Keychain account a typed key is saved under: the field's own for the first
    /// account, and `<field>@<account>` for another.
    static func keychainAccount(_ field: PlanKeyField, account: String?) -> String {
        account.map { "\(field.account)@\($0)" } ?? field.account
    }
}

/// Short, stable ids from paths.
nonisolated enum AccountHash {
    /// The first 8 hex digits of the text's SHA-256, as Claude Code names its Keychain items.
    static func short(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// A home folder's account id.
    static func folder(_ url: URL) -> String {
        short(url.standardizedFileURL.path)
    }
}

/// Quotes text for a shell command line.
nonisolated enum ShellQuote {
    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: Merge

/// Turns a provider's accounts into one reading, for its merged card.
///
/// - **Percent limits** average what is left over the accounts that have them.
/// - **Money and counts** add up, each currency on its own. The cap adds up too, when every
///   account has one.
/// - **The reset** is the soonest one.
/// - **Each limit** keeps every account's part, for the hover text.
/// - **The plan** is the accounts' plan, or "Multiple" when they differ.
/// - **The read time** is the oldest, so the stale clock shows while any account is behind.
nonisolated enum AccountMerge {
    /// One account's reading, with its card name.
    struct Part: Sendable {
        var name: String
        var usage: PlanUsage
    }

    static let multiplePlans = "Multiple"

    static func merge(_ parts: [Part], provider: String) -> PlanUsage? {
        guard let first = parts.first else { return nil }
        return PlanUsage(
            plan: plan(parts.map(\.usage.plan)),
            limits: limits(parts, provider: provider),
            balances: balances(parts, provider: provider),
            history: history(parts.map(\.usage)),
            fetchedAt: parts.map(\.usage.fetchedAt).min() ?? first.usage.fetchedAt
        )
    }

    /// One plan, or "Multiple" when the accounts' plans differ. Accounts that name none don't count.
    static func plan(_ plans: [String?]) -> String? {
        var seen: [String] = []
        for plan in plans.compactMap(\.self) where !seen.contains(plan) {
            seen.append(plan)
        }
        return seen.count > 1 ? multiplePlans : seen.first
    }

    /// A limit or balance group: one key in one unit, in the order the accounts give them.
    private struct Group<Item> {
        var key: String
        var unit: LimitUnit
        var items: [(name: String, item: Item)]
    }

    private static func grouped<Item>(_ parts: [Part], _ items: (PlanUsage) -> [Item], key: (Item) -> String, unit: (Item) -> LimitUnit) -> [Group<Item>] {
        var groups: [Group<Item>] = []
        for part in parts {
            for item in items(part.usage) {
                if let index = groups.firstIndex(where: { $0.key == key(item) && $0.unit == unit(item) }) {
                    groups[index].items.append((part.name, item))
                } else {
                    groups.append(Group(key: key(item), unit: unit(item), items: [(part.name, item)]))
                }
            }
        }
        return groups
    }

    /// The merged id key: the key, or the key and its currency or noun when another unit
    /// already took it, like `extra_eur` beside `extra` in dollars.
    private static func idKey<Item>(_ group: Group<Item>, among groups: [Group<Item>]) -> String {
        let firstOfKey = groups.first { $0.key == group.key }
        guard let firstOfKey, firstOfKey.unit != group.unit else { return group.key }
        switch group.unit {
        case .percent: return "\(group.key)_percent"
        case .dollars: return "\(group.key)_usd"
        case .money(let code): return "\(group.key)_\(code.lowercased())"
        case .count(let noun): return "\(group.key)_\(ClaudeLimits.idKey(noun))"
        }
    }

    static func limits(_ parts: [Part], provider: String) -> [PlanLimit] {
        let groups = grouped(parts, \.limits, key: \.id.key, unit: \.unit)
        return groups.map { group in
            let limits = group.items.map(\.item)
            let first = limits[0]
            let used: Double
            let cap: Double?
            if group.unit == .percent {
                used = limits.map(\.used).reduce(0, +) / Double(limits.count)
                cap = nil
            } else {
                used = limits.map(\.used).reduce(0, +)
                let caps = limits.compactMap(\.cap)
                cap = caps.count == limits.count ? caps.reduce(0, +) : nil
            }
            var merged = PlanLimit(
                id: LimitID(provider, idKey(group, among: groups), account: LimitID.merged),
                title: first.title,
                unit: group.unit,
                used: used,
                cap: cap,
                resetsAt: limits.compactMap(\.resetsAt).min(),
                window: limits.compactMap(\.window).first
            )
            merged.shares = group.items.map { LimitShare(name: $0.name, used: $0.item.used, cap: $0.item.cap) }
            return merged
        }
    }

    static func balances(_ parts: [Part], provider: String) -> [PlanBalance] {
        let groups = grouped(parts, \.balances, key: \.id.key, unit: \.unit)
        return groups.map { group in
            let balances = group.items.map(\.item)
            let totals = balances.compactMap(\.total)
            return PlanBalance(
                id: LimitID(provider, idKey(group, among: groups), account: LimitID.merged),
                amount: balances.map(\.amount).reduce(0, +),
                unit: group.unit,
                total: totals.count == balances.count ? totals.reduce(0, +) : nil,
                title: balances[0].title
            )
        }
    }

    /// Each period's cost and tokens added up, and each model's share added up by name.
    static func history(_ usages: [PlanUsage]) -> [UsageHistoryRow] {
        UsageHistoryRow.Period.allCases.compactMap { period in
            let rows = usages.compactMap { $0.history(period) }
            guard !rows.isEmpty else { return nil }
            let models = rows.compactMap(\.models)
            return UsageHistoryRow(
                period: period,
                cost: sum(rows.map(\.cost)),
                tokens: sum(rows.map(\.tokens)),
                through: rows.compactMap(\.through).min(),
                models: models.isEmpty ? nil : mergedModels(models.flatMap(\.self))
            )
        }
    }

    private static func mergedModels(_ models: [ModelUsage]) -> [ModelUsage] {
        var order: [String] = []
        var byName: [String: [ModelUsage]] = [:]
        for model in models {
            if byName[model.model] == nil { order.append(model.model) }
            byName[model.model, default: []].append(model)
        }
        return order.map { name in
            let same = byName[name] ?? []
            return ModelUsage(model: name, cost: sum(same.map(\.cost)), tokens: sum(same.map(\.tokens)), turns: sum(same.map(\.turns)))
        }
    }

    /// The sum of the values that are there, or nil when none is.
    private static func sum<Value: AdditiveArithmetic>(_ values: [Value?]) -> Value? {
        let present = values.compactMap(\.self)
        return present.isEmpty ? nil : present.reduce(.zero, +)
    }

    /// The merged card: the ready accounts merged, still loading while any account loads
    /// and none is ready, or the first account's message when none can read.
    @MainActor static func state(_ parts: [(name: String, state: UsageCardState<PlanUsage>)], provider: String) -> UsageCardState<PlanUsage> {
        let ready = parts.compactMap { part in part.state.value.map { Part(name: part.name, usage: $0) } }
        if let usage = merge(ready, provider: provider) { return .ready(usage) }
        if parts.isEmpty || parts.contains(where: { $0.state == .loading }) { return .loading }
        for part in parts {
            if case .unavailable(let message) = part.state { return .unavailable("\(part.name): \(message)") }
        }
        return .loading
    }
}
