import Foundation

/// The clock every time in Gili follows: macOS's own setting, 12-hour or 24-hour.
enum ClockStyle: String, CaseIterable, Identifiable {
    case system
    case twelveHour
    case twentyFourHour
    var id: Self { self }
    var label: String {
        switch self {
        case .system: "Follow macOS"
        case .twelveHour: "12-hour"
        case .twentyFourHour: "24-hour"
        }
    }
}

/// Formats times of day for the whole app, so one switch in Settings › General changes
/// them all. Views that read it update when the switch changes.
///
/// Show the result as a string: `Text(date.formatted(style))`. `Text(date, format:)` swaps in
/// the view's locale, which drops the 12- or 24-hour choice.
@Observable
final class TimeFormat {
    static let shared = TimeFormat()

    /// Set by `AppSettings`.
    var clock: ClockStyle = .system

    /// "14:30" or "2:30 PM", in the chosen clock.
    func string(_ date: Date, seconds: Bool = false, timeZone: TimeZone? = nil) -> String {
        date.formatted(style(seconds: seconds, timeZone: timeZone))
    }

    func style(seconds: Bool = false, timeZone: TimeZone? = nil) -> Date.FormatStyle {
        Self.style(for: clock, locale: .current, seconds: seconds, timeZone: timeZone)
    }

    /// The format for a clock style. The locale keeps its own separators, like "14.30".
    nonisolated static func style(for clock: ClockStyle, locale: Locale, seconds: Bool = false, timeZone: TimeZone? = nil) -> Date.FormatStyle {
        var style = Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened)
            .locale(clockLocale(for: clock, base: locale))
        if let timeZone { style.timeZone = timeZone }
        return style
    }

    nonisolated static func clockLocale(for clock: ClockStyle, base: Locale) -> Locale {
        guard clock != .system else { return base }
        var components = Locale.Components(locale: base)
        components.hourCycle = clock == .twentyFourHour ? .zeroToTwentyThree : .oneToTwelve
        return Locale(components: components)
    }
}
