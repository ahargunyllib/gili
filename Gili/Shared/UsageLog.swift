import Foundation

/// How much one widget was used, in one day or summed over a range.
struct WidgetUsage: Codable, Equatable {
    /// Times its tab showed in the open island.
    var tabViews = 0
    /// Seconds its tab was on screen.
    var tabSeconds: Double = 0
    /// Seconds its peek was on the closed island.
    var peekSeconds: Double = 0
    var pops = 0
    /// Times a pop's button was pressed.
    var popActions = 0
    /// Named feature uses, like "Play/pause" or "+1 glass".
    var actions: [String: Int] = [:]
    var lastUsed: Date?

    var actionCount: Int { actions.values.reduce(0, +) }

    /// True when I did something with the widget myself: opened its tab, pressed a
    /// pop button or used a feature. Peeks and pops alone don't count.
    var wasUsed: Bool { tabViews > 0 || popActions > 0 || actionCount > 0 }

    mutating func add(_ other: WidgetUsage) {
        tabViews += other.tabViews
        tabSeconds += other.tabSeconds
        peekSeconds += other.peekSeconds
        pops += other.pops
        popActions += other.popActions
        actions.merge(other.actions, uniquingKeysWith: +)
        lastUsed = [lastUsed, other.lastUsed].compactMap(\.self).max()
    }
}

/// One day of use.
struct DayUsage: Codable, Equatable {
    var islandOpens = 0
    var openSeconds: Double = 0
    var widgets: [String: WidgetUsage] = [:]

    mutating func add(_ other: DayUsage) {
        islandOpens += other.islandOpens
        openSeconds += other.openSeconds
        for (id, usage) in other.widgets {
            widgets[id, default: WidgetUsage()].add(usage)
        }
    }
}

/// Counts how I use Gili, so I can see which widgets earn their place. Local only:
/// it is saved as one JSON file in `~/Library/Application Support/Gili/usage/` and
/// never leaves the Mac.
@Observable
final class UsageLog {
    /// The log the app uses. Nil in tests, so nothing is counted there.
    static var shared: UsageLog?

    /// Days by "yyyy-MM-dd" in the Mac's time zone.
    private(set) var days: [String: DayUsage] = [:]

    /// When off, nothing new is counted. What's already saved stays.
    var isOn: Bool {
        didSet { defaults.set(isOn, forKey: "app.usageOn") }
    }

    /// Days older than this are dropped.
    static let keepDays = 400

    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var calendar = Calendar.current
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(file: URL?, defaults: UserDefaults = RuntimeEnvironment.defaults) {
        self.file = file
        self.defaults = defaults
        isOn = defaults.object(forKey: "app.usageOn") as? Bool ?? true
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder.usage.decode([String: DayUsage].self, from: data) {
            days = saved
        }
    }

    static var defaultFile: URL {
        WidgetStorage(widgetID: "usage").directory.appending(path: "usage.json")
    }

    // MARK: Counting

    func islandOpened(at date: Date = .now) {
        change(date) { $0.islandOpens += 1 }
    }

    func addOpenTime(_ seconds: Double, at date: Date = .now) {
        change(date) { $0.openSeconds += seconds }
    }

    func tabViewed(_ id: String, at date: Date = .now) {
        widget(id, date, used: true) { $0.tabViews += 1 }
    }

    func addTabTime(_ id: String, _ seconds: Double, at date: Date = .now) {
        widget(id, date) { $0.tabSeconds += seconds }
    }

    func addPeekTime(_ id: String, _ seconds: Double, at date: Date = .now) {
        widget(id, date) { $0.peekSeconds += seconds }
    }

    func popShown(_ id: String, at date: Date = .now) {
        widget(id, date) { $0.pops += 1 }
    }

    func popActionPressed(_ id: String, at date: Date = .now) {
        widget(id, date, used: true) { $0.popActions += 1 }
    }

    /// A named feature use, like "Play/pause".
    func record(_ id: String, _ action: String, at date: Date = .now) {
        widget(id, date, used: true) { $0.actions[action, default: 0] += 1 }
    }

    // MARK: Reading

    /// Everything since the start of the day `days` days ago, or all of it for nil.
    /// `0` is today only.
    func total(lastDays: Int?, now: Date = .now) -> DayUsage {
        var sum = DayUsage()
        let first = lastDays.flatMap { calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: now)) }
        let firstKey = first.map(key)
        for (day, usage) in days where firstKey.map({ day >= $0 }) ?? true {
            sum.add(usage)
        }
        return sum
    }

    /// Island opens per day for the last `count` days, oldest first.
    func dailyOpens(count: Int, now: Date = .now) -> [(day: Date, opens: Int)] {
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            return (day, days[key(day)]?.islandOpens ?? 0)
        }
    }

    /// The first day with any record.
    var firstDay: Date? {
        days.keys.min().flatMap { Self.formatter.date(from: $0) }
    }

    /// True when counting started at least `days` days before today, so a widget with
    /// no use in that range really went unused.
    func hasCounted(days: Int, now: Date = .now) -> Bool {
        guard let first = firstDay,
              let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) else { return false }
        return first <= start
    }

    func reset() {
        days = [:]
        save()
    }

    // MARK: Saving

    /// Writes the file now. Called on quit, and a few seconds after each change.
    func save() {
        saveTask?.cancel()
        guard let file else { return }
        let cutoff = calendar.date(byAdding: .day, value: -Self.keepDays, to: .now).map(key) ?? ""
        days = days.filter { $0.key >= cutoff }
        guard let data = try? JSONEncoder.usage.encode(days) else { return }
        try? data.write(to: file, options: .atomic)
    }

    private func scheduleSave() {
        guard file != nil, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            self?.saveTask = nil
            self?.save()
        }
    }

    private func change(_ date: Date, _ update: (inout DayUsage) -> Void) {
        guard isOn else { return }
        update(&days[key(date), default: DayUsage()])
        scheduleSave()
    }

    private func widget(_ id: String, _ date: Date, used: Bool = false, _ update: (inout WidgetUsage) -> Void) {
        change(date) { day in
            update(&day.widgets[id, default: WidgetUsage()])
            if used { day.widgets[id]?.lastUsed = date }
        }
    }

    private func key(_ date: Date) -> String { Self.formatter.string(from: date) }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

/// Counts a feature use: `Usage.record("water", "+1 glass")`. Does nothing in tests.
enum Usage {
    @MainActor static func record(_ widgetID: String, _ action: String) {
        UsageLog.shared?.record(widgetID, action)
    }
}

private extension JSONEncoder {
    static var usage: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var usage: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
