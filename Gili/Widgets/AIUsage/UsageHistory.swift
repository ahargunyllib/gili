import Foundation

/// One day of usage from a source's daily report, keyed by its `yyyy-MM-dd` date.
/// History rows add these up over their period.
nonisolated struct UsageDay: Equatable, Sendable {
    var day: String
    var cost: Double?
    var tokens: Int?
    var models: [ModelUsage] = []
}

nonisolated extension UsageHistoryRow {
    /// Adds up the days from `first` through `last`, both `yyyy-MM-dd`. A period with no
    /// days reads 0 tokens. Cost stays nil unless some day has one.
    static func summing(_ days: [UsageDay], period: Period, from first: String, through last: String) -> UsageHistoryRow {
        // `yyyy-MM-dd` strings sort in date order, so ranges compare as strings.
        let inRange = days.filter { $0.day >= first && $0.day <= last }
        var models: [String: ModelUsage] = [:]
        for model in inRange.flatMap(\.models) {
            models[model.model] = models[model.model].map { $0.adding(model) } ?? model
        }
        return UsageHistoryRow(
            period: period,
            cost: ModelUsage.sum(inRange.map(\.cost)),
            tokens: ModelUsage.sum(inRange.map(\.tokens)) ?? 0,
            through: nil,
            models: models.isEmpty ? nil : Array(models.values)
        )
    }

    /// A day's `yyyy-MM-dd` key in the calendar's time zone.
    static func dayKey(_ date: Date, in calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// What the details rank the models by: cost when any model has one, else tokens, else turns.
    var rankedBy: ModelUsage.Measure? {
        let models = models ?? []
        return ModelUsage.Measure.allCases.first { measure in models.contains { $0.value(measure) != nil } }
    }

    static let otherModel = "Other"

    /// The top models, most used first, then one "Other" row for the rest.
    func topModels(_ count: Int = 5) -> [ModelUsage] {
        guard let measure = rankedBy, let models else { return [] }
        let sorted = models.sorted {
            let (a, b) = ($0.value(measure) ?? 0, $1.value(measure) ?? 0)
            return a != b ? a > b : $0.model < $1.model
        }
        guard sorted.count > count else { return sorted }
        var other = sorted[count...].reduce(ModelUsage(model: Self.otherModel)) { $0.adding($1) }
        other.model = Self.otherModel
        return Array(sorted.prefix(count)) + [other]
    }

    /// A model's share of the row, from 0 to 1, by the measure the models are ranked by.
    func share(of model: ModelUsage) -> Double? {
        guard let measure = rankedBy else { return nil }
        let total = (models ?? []).reduce(0) { $0 + ($1.value(measure) ?? 0) }
        guard total > 0, let value = model.value(measure) else { return nil }
        return value / total
    }
}

nonisolated extension ModelUsage {
    enum Measure: CaseIterable, Sendable {
        case cost, tokens, turns
    }

    init(model: String) {
        self.init(model: model, cost: nil, tokens: nil, turns: nil)
    }

    func value(_ measure: Measure) -> Double? {
        switch measure {
        case .cost: cost
        case .tokens: tokens.map(Double.init)
        case .turns: turns.map(Double.init)
        }
    }

    /// Both models' numbers added up, under this model's name. A number only one side has
    /// is kept; one neither has stays nil.
    func adding(_ other: ModelUsage) -> ModelUsage {
        ModelUsage(
            model: model,
            cost: Self.sum([cost, other.cost]),
            tokens: Self.sum([tokens, other.tokens]),
            turns: Self.sum([turns, other.turns])
        )
    }

    /// The sum of the numbers that are there, or nil when none is.
    static func sum<Number: AdditiveArithmetic>(_ values: [Number?]) -> Number? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(.zero, +)
    }
}
