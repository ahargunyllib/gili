import Foundation

/// Glasses per day, as one small JSON file per day: `<directory>/2026-12-11.json`.
struct WaterLog {
    struct Day: Codable, Equatable {
        var date: String
        var glasses: Int
    }

    let directory: URL
    var calendar: Calendar = .current

    func glasses(on date: Date) -> Int {
        let url = fileURL(for: date)
        guard let data = try? Data(contentsOf: url),
              let day = try? JSONDecoder().decode(Day.self, from: data) else { return 0 }
        return day.glasses
    }

    func setGlasses(_ glasses: Int, on date: Date) {
        let day = Day(date: key(for: date), glasses: max(0, glasses))
        guard let data = try? JSONEncoder().encode(day) else { return }
        try? data.write(to: fileURL(for: date), options: .atomic)
    }

    /// The last `count` days, oldest first, ending with `date`.
    func lastDays(_ count: Int, endingOn date: Date) -> [(date: Date, glasses: Int)] {
        (0..<count).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: date) else { return nil }
            return (day, glasses(on: day))
        }
    }

    func key(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func fileURL(for date: Date) -> URL {
        directory.appending(path: "\(key(for: date)).json")
    }
}
