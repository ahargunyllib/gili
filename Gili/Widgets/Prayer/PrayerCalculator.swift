import Foundation

/// The five prayers, plus sunrise, in the order they happen.
enum Prayer: String, CaseIterable, Codable, Sendable {
    case fajr, sunrise, dhuhr, asr, maghrib, isha

    var title: String {
        switch self {
        case .fajr: "Fajr"
        case .sunrise: "Sunrise"
        case .dhuhr: "Dhuhr"
        case .asr: "Asr"
        case .maghrib: "Maghrib"
        case .isha: "Isha"
        }
    }

    /// Sunrise is shown on the page, but it is not a prayer: no countdown, no pop.
    var isPrayer: Bool { self != .sunrise }
}

/// A kab/kota with the coordinates and time zone that its times are computed for.
struct PrayerPlace: Codable, Hashable, Sendable, Identifiable {
    /// Kemenag's id for the kab/kota.
    var id: String
    /// As Kemenag writes it, for example "KOTA MALANG".
    var name: String
    var province: String
    var latitude: Double
    var longitude: Double
    /// An IANA time zone: Asia/Jakarta (WIB), Asia/Makassar (WITA) or Asia/Jayapura (WIT).
    var timeZoneID: String
    /// The sun's depression at sunrise and sunset here, when it differs from the method's.
    /// Kemenag lowers the horizon for highland places (for example Bukittinggi or Karo).
    var horizon: Double?

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }
}

/// Computes prayer times on the device from the sun's position. No network.
///
/// The method follows Kemenag RI: Fajr at 20° below the horizon, Isha at 18°, Asr when
/// a shadow is its object's length plus its noon shadow (Shafi'i), and sunrise and sunset
/// at 1° below the horizon. Kemenag then adds a few minutes of ihtiyat (a precautionary
/// margin) and rounds up to the next minute. The offsets were tuned against Kemenag's
/// published schedule (see `PrayerCalculatorTests`).
enum PrayerCalculator {
    struct Method: Sendable {
        var fajrAngle: Double
        var ishaAngle: Double
        /// The sun's depression at sunrise and sunset, refraction and semi-diameter included.
        var horizonAngle: Double
        /// 1 for Shafi'i, 2 for Hanafi.
        var asrShadowFactor: Double
        /// Ihtiyat minutes, added before rounding up.
        var offsets: [Prayer: Double]
    }

    static let kemenag = Method(
        fajrAngle: 20,
        ishaAngle: 18,
        horizonAngle: 1.0,
        asrShadowFactor: 1,
        offsets: [.fajr: 2, .sunrise: -3, .dhuhr: 3, .asr: 2, .maghrib: 2, .isha: 2]
    )

    /// Today's times for `place`. `day` is read in the place's own time zone.
    static func times(on day: Date, at place: PrayerPlace, method: Method = kemenag) -> [Prayer: Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day,
              let midnight = calendar.date(from: parts) else { return [:] }

        var method = method
        if let horizon = place.horizon {
            method.horizonAngle = horizon
        }
        let minutes = minutesAfterMidnight(
            year: year, month: month, day: dayOfMonth,
            latitude: place.latitude, longitude: place.longitude,
            utcOffsetHours: Double(place.timeZone.secondsFromGMT(for: midnight)) / 3600,
            method: method
        )
        return minutes.mapValues { midnight.addingTimeInterval(TimeInterval($0 * 60)) }
    }

    /// Each time as whole minutes after local midnight, rounded the way Kemenag rounds.
    static func minutesAfterMidnight(
        year: Int, month: Int, day: Int,
        latitude: Double, longitude: Double, utcOffsetHours: Double,
        method: Method = kemenag
    ) -> [Prayer: Int] {
        let hours = solarHours(year: year, month: month, day: day, latitude: latitude, longitude: longitude, method: method)
        let shift = utcOffsetHours - longitude / 15
        var result: [Prayer: Int] = [:]
        for (prayer, hour) in hours where hour.isFinite {
            let exact = (hour + shift) * 60 + (method.offsets[prayer] ?? 0)
            result[prayer] = Int(exact.rounded(.up))
        }
        return result
    }

    // MARK: Sun position

    /// Times in hours of local mean solar time (before the time zone shift).
    private static func solarHours(
        year: Int, month: Int, day: Int,
        latitude: Double, longitude: Double, method: Method
    ) -> [Prayer: Double] {
        let julianDay = julianDate(year: year, month: month, day: day) - longitude / 360
        let sun = { (hour: Double) in SunPosition(julianDay: julianDay + hour / 24) }

        func noon(_ hour: Double) -> Double { 12 - sun(hour).equationOfTime }

        /// When the sun is `angle` degrees below the horizon, before or after noon.
        func time(belowHorizon angle: Double, near hour: Double, afterNoon: Bool) -> Double {
            let position = sun(hour)
            let cosine = (-sin(radians(angle)) - sin(radians(position.declination)) * sin(radians(latitude)))
                / (cos(radians(position.declination)) * cos(radians(latitude)))
            let hourAngle = degrees(acos(min(1, max(-1, cosine)))) / 15
            return noon(hour) + (afterNoon ? hourAngle : -hourAngle)
        }

        func asr(near hour: Double) -> Double {
            let declination = sun(hour).declination
            let altitude = degrees(atan(1 / (method.asrShadowFactor + tan(radians(abs(latitude - declination))))))
            return time(belowHorizon: -altitude, near: hour, afterNoon: true)
        }

        // Start from rough guesses, then refine twice with the sun's position at each time.
        var hours: [Prayer: Double] = [.fajr: 5, .sunrise: 6, .dhuhr: 12, .asr: 13, .maghrib: 18, .isha: 18]
        for _ in 0..<2 {
            hours = [
                .fajr: time(belowHorizon: method.fajrAngle, near: hours[.fajr]!, afterNoon: false),
                .sunrise: time(belowHorizon: method.horizonAngle, near: hours[.sunrise]!, afterNoon: false),
                .dhuhr: noon(hours[.dhuhr]!),
                .asr: asr(near: hours[.asr]!),
                .maghrib: time(belowHorizon: method.horizonAngle, near: hours[.maghrib]!, afterNoon: true),
                .isha: time(belowHorizon: method.ishaAngle, near: hours[.isha]!, afterNoon: true),
            ]
        }
        return hours
    }

    /// The Julian date at 0h UT on a Gregorian calendar date.
    static func julianDate(year: Int, month: Int, day: Int) -> Double {
        var y = year
        var m = month
        if m <= 2 {
            y -= 1
            m += 12
        }
        let a = y / 100
        let b = 2 - a + a / 4
        return (365.25 * Double(y + 4716)).rounded(.down) + (30.6001 * Double(m + 1)).rounded(.down)
            + Double(day + b) - 1524.5
    }
}

/// The sun's declination and the equation of time, from the low-precision formulas
/// in the US Naval Observatory's Astronomical Almanac (good to about a minute of arc).
private struct SunPosition {
    /// Degrees.
    let declination: Double
    /// Hours.
    let equationOfTime: Double

    init(julianDay: Double) {
        let d = julianDay - 2451545.0
        let meanAnomaly = normalized(357.529 + 0.98560028 * d, 360)
        let meanLongitude = normalized(280.459 + 0.98564736 * d, 360)
        let longitude = normalized(
            meanLongitude + 1.915 * sin(radians(meanAnomaly)) + 0.020 * sin(radians(2 * meanAnomaly)),
            360
        )
        let obliquity = 23.439 - 0.00000036 * d
        let rightAscension = normalized(
            degrees(atan2(cos(radians(obliquity)) * sin(radians(longitude)), cos(radians(longitude)))) / 15,
            24
        )
        declination = degrees(asin(sin(radians(obliquity)) * sin(radians(longitude))))
        equationOfTime = normalized(meanLongitude / 15 - rightAscension + 12, 24) - 12
    }
}

private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
private func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
private func normalized(_ value: Double, _ range: Double) -> Double {
    let remainder = value.truncatingRemainder(dividingBy: range)
    return remainder < 0 ? remainder + range : remainder
}
