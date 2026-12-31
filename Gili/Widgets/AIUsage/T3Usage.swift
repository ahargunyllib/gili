import Foundation

/// Reads T3 Code's usage summary cache. Read only: Gili never writes to it.
///
/// The file is `~/.t3/userdata/usage-summary-cache-v1.json`. It holds one or more entries,
/// each with a `summary` of daily buckets per provider and model, already priced by T3.
enum T3Usage {
    /// The contract version this reader understands. Any other version shows "T3 format changed".
    static let contractVersion = 6

    static var cacheURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".t3/userdata/usage-summary-cache-v1.json")
    }

    enum Failure: Error, Equatable {
        /// No cache file: T3 Code hasn't scanned usage on this Mac yet.
        case missing
        /// The file isn't the shape or version this reader knows.
        case formatChanged
    }

    struct Totals: Decodable, Equatable {
        var uncachedInputTokens: Int
        var cachedInputTokens: Int
        var cacheCreationTokens: Int
        var outputTokens: Int
        var reasoningTokens: Int

        static let zero = Totals(uncachedInputTokens: 0, cachedInputTokens: 0, cacheCreationTokens: 0, outputTokens: 0, reasoningTokens: 0)

        var all: Int { uncachedInputTokens + cachedInputTokens + cacheCreationTokens + outputTokens + reasoningTokens }

        static func + (lhs: Totals, rhs: Totals) -> Totals {
            Totals(
                uncachedInputTokens: lhs.uncachedInputTokens + rhs.uncachedInputTokens,
                cachedInputTokens: lhs.cachedInputTokens + rhs.cachedInputTokens,
                cacheCreationTokens: lhs.cacheCreationTokens + rhs.cacheCreationTokens,
                outputTokens: lhs.outputTokens + rhs.outputTokens,
                reasoningTokens: lhs.reasoningTokens + rhs.reasoningTokens
            )
        }
    }

    /// One day of one model's usage. `day` is `yyyy-MM-dd` in the summary's time zone.
    struct Bucket: Decodable, Equatable {
        var day: String
        var provider: String
        var model: String
        var totals: Totals
        var costUsd: Double
    }

    private struct File: Decodable {
        var contractVersion: Int
        var entries: [Entry]
    }

    private struct Entry: Decodable {
        var summary: Summary
    }

    private struct Summary: Decodable {
        var contractVersion: Int
        var readAt: Date
        var timeZone: String
        /// The first day the summary covers, `yyyy-MM-dd`. About 30 days back.
        var sinceDay: String?
        var buckets: [Bucket]
    }

    /// The newest summary in the cache file.
    struct Snapshot: Equatable {
        var readAt: Date
        var timeZone: TimeZone
        var buckets: [Bucket]
        /// The first day the summary covers, when T3 says.
        var sinceDay: String? = nil
    }

    static func read(from url: URL = cacheURL) throws(Failure) -> Snapshot {
        guard let data = try? Data(contentsOf: url) else { throw .missing }
        return try parse(data)
    }

    static func parse(_ data: Data) throws(Failure) -> Snapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 date"))
        }
        guard let file = try? decoder.decode(File.self, from: data),
              file.contractVersion == contractVersion else { throw .formatChanged }
        let summaries = file.entries.map(\.summary)
        guard let newest = summaries.max(by: { $0.readAt < $1.readAt }),
              newest.contractVersion == contractVersion,
              let timeZone = TimeZone(identifier: newest.timeZone) else { throw .formatChanged }
        return Snapshot(readAt: newest.readAt, timeZone: timeZone, buckets: newest.buckets, sinceDay: newest.sinceDay)
    }
}

/// The numbers the T3 card shows, worked out from a snapshot.
struct T3UsageReport: Equatable {
    struct ModelRow: Equatable, Identifiable {
        var provider: String
        var model: String
        var costUsd: Double
        var tokens: Int
        var id: String { "\(provider)/\(model)" }
    }

    struct Day: Equatable {
        var date: Date
        var costUsd: Double
    }

    var readAt: Date
    var todayUsd: Double
    var weekUsd: Double
    var monthUsd: Double
    var todayTokens: Int
    var monthTokens: Int
    /// The first day the month figures cover, when T3's window starts after the 1st.
    /// The window is about 30 days, so on the 31st it can miss the 1st.
    var monthSince: Date?
    /// "This month", or "Since 2 Dec" when the month figures miss its first days.
    var monthLabel: String
    /// This month, most expensive first.
    var models: [ModelRow]
    /// The last 30 days, oldest first, with zero for days without usage.
    var days: [Day]
    /// Today, this week and this month, each with its models, for the details view.
    var history: [UsageHistoryRow]

    /// Builds the report for `now`. Weeks start on Monday. Days use the summary's time zone.
    init(_ snapshot: T3Usage.Snapshot, now: Date = .now) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = snapshot.timeZone
        calendar.firstWeekday = 2

        let key = { (date: Date) in
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }

        let today = calendar.startOfDay(for: now)
        let todayKey = key(today)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now).map { key($0.start) } ?? todayKey
        let monthStart = calendar.dateInterval(of: .month, for: now).map { key($0.start) } ?? todayKey
        monthSince = nil
        if let since = snapshot.sinceDay, since > monthStart, since <= todayKey {
            let parts = since.split(separator: "-").compactMap { Int($0) }
            if parts.count == 3 {
                monthSince = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            }
        }
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = calendar.timeZone
        monthLabel = monthSince.map { "Since \($0.formatted(style))" } ?? "This month"

        // `yyyy-MM-dd` strings sort in date order, so ranges compare as strings.
        let todayBuckets = snapshot.buckets.filter { $0.day == todayKey }
        let weekBuckets = snapshot.buckets.filter { $0.day >= weekStart && $0.day <= todayKey }
        let monthBuckets = snapshot.buckets.filter { $0.day >= monthStart && $0.day <= todayKey }

        readAt = snapshot.readAt
        todayUsd = todayBuckets.reduce(0) { $0 + $1.costUsd }
        weekUsd = weekBuckets.reduce(0) { $0 + $1.costUsd }
        monthUsd = monthBuckets.reduce(0) { $0 + $1.costUsd }
        todayTokens = todayBuckets.reduce(0) { $0 + $1.totals.all }
        monthTokens = monthBuckets.reduce(0) { $0 + $1.totals.all }

        var rows: [String: ModelRow] = [:]
        for bucket in monthBuckets {
            let id = "\(bucket.provider)/\(bucket.model)"
            var row = rows[id] ?? ModelRow(provider: bucket.provider, model: bucket.model, costUsd: 0, tokens: 0)
            row.costUsd += bucket.costUsd
            row.tokens += bucket.totals.all
            rows[id] = row
        }
        models = rows.values.sorted { ($0.costUsd, $1.id) > ($1.costUsd, $0.id) }

        let usageDays = snapshot.buckets.map { bucket in
            UsageDay(day: bucket.day, cost: bucket.costUsd, tokens: bucket.totals.all, models: [
                ModelUsage(model: bucket.model, cost: bucket.costUsd, tokens: bucket.totals.all, turns: nil),
            ])
        }
        history = [
            .summing(usageDays, period: .today, from: todayKey, through: todayKey),
            .summing(usageDays, period: .thisWeek, from: weekStart, through: todayKey),
            .summing(usageDays, period: .thisMonth, from: monthStart, through: todayKey),
        ]

        var costByDay: [String: Double] = [:]
        for bucket in snapshot.buckets {
            costByDay[bucket.day, default: 0] += bucket.costUsd
        }
        days = (0..<30).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return Day(date: date, costUsd: costByDay[key(date)] ?? 0)
        }
    }
}
