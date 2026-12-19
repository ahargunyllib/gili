import AppKit

/// Today's prayer times for the chosen place, the next prayer, and the pop at each prayer.
@Observable
final class PrayerService {
    /// The countdown shows in peek from this long before a prayer.
    static let countdownWindow: TimeInterval = 15 * 60

    private(set) var place: PrayerPlace?
    private(set) var now = Date.now
    var playsSound: Bool { didSet { storage.set(playsSound, for: "playsSound") } }
    /// Shown in Settings after "Use my location".
    private(set) var locationNote: String?
    private(set) var isLocating = false

    let catalog: PlaceCatalog
    private let storage: WidgetStorage
    private let island: Island
    private let locationFinder = LocationFinder()
    private var ticker: Task<Void, Never>?
    /// The last prayer that popped, so a prayer pops once.
    private var announced: Date?

    init(storage: WidgetStorage, island: Island, catalog: PlaceCatalog = .bundled()) {
        self.storage = storage
        self.island = island
        self.catalog = catalog
        playsSound = storage.bool("playsSound", default: false)
        place = catalog.place(id: storage.string("placeID") ?? PlaceCatalog.defaultPlaceID)
    }

    // MARK: Times

    /// Today's six times, in order.
    var today: [(prayer: Prayer, time: Date)] {
        guard let place else { return [] }
        let times = PrayerCalculator.times(on: now, at: place)
        return Prayer.allCases.compactMap { prayer in times[prayer].map { (prayer, $0) } }
    }

    /// The next prayer (not sunrise), today or tomorrow's Fajr.
    var next: (prayer: Prayer, time: Date)? {
        Self.nextPrayer(after: now, at: place)
    }

    static func nextPrayer(after date: Date, at place: PrayerPlace?) -> (prayer: Prayer, time: Date)? {
        guard let place else { return nil }
        for day in [date, date.addingTimeInterval(24 * 3600)] {
            let times = PrayerCalculator.times(on: day, at: place)
            if let hit = Prayer.allCases
                .filter(\.isPrayer)
                .compactMap({ prayer in times[prayer].map { (prayer: prayer, time: $0) } })
                .first(where: { $0.time > date }) {
                return hit
            }
        }
        return nil
    }

    /// "Asr" and the minutes left, when the next prayer is within the countdown window.
    var countdown: (prayer: Prayer, minutes: Int)? {
        Self.countdown(to: next, now: now)
    }

    static func countdown(to next: (prayer: Prayer, time: Date)?, now: Date) -> (prayer: Prayer, minutes: Int)? {
        guard let next else { return nil }
        let left = next.time.timeIntervalSince(now)
        guard left <= countdownWindow else { return nil }
        return (next.prayer, max(1, Int((left / 60).rounded(.up))))
    }

    // MARK: Place

    func choose(_ place: PrayerPlace) {
        Usage.record("prayer", "Choose place")
        self.place = place
        storage.set(place.id, for: "placeID")
        locationNote = nil
        tick()
    }

    func useMyLocation() {
        isLocating = true
        locationNote = nil
        Task {
            defer { isLocating = false }
            do {
                let location = try await locationFinder.locate()
                if let nearest = catalog.nearest(to: location) {
                    choose(nearest)
                    locationNote = "Nearest kab/kota: \(nearest.name)."
                }
            } catch LocationFinder.Failure.denied {
                locationNote = "Location Services is off for Gili. Turn it on in System Settings, or pick a place by hand."
            } catch {
                locationNote = "macOS couldn't tell where this Mac is. Pick a place by hand."
            }
        }
    }

    // MARK: Lifecycle

    func start() {
        guard ticker == nil else { return }
        announced = .now
        tick()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                // Wake at the start of every minute: prayer times are whole minutes.
                let seconds = 60 - Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                try? await Task.sleep(for: .seconds(seconds + 0.05))
                self?.tick()
            }
        }
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
    }

    /// Moves the clock to `date` and pops any prayer that just began. Internal for tests.
    func tick(at date: Date = .now) {
        let previous = now
        now = date
        // Pop for each prayer whose time passed since the last tick, once. A prayer missed
        // while the Mac slept (more than two minutes ago) doesn't pop late.
        guard let place else { return }
        let times = PrayerCalculator.times(on: now, at: place)
        for prayer in Prayer.allCases where prayer.isPrayer {
            guard let time = times[prayer], time > previous, time <= now, now.timeIntervalSince(time) < 120,
                  announced.map({ time > $0 }) ?? true else { continue }
            announced = time
            island.pop(Pop(source: "prayer", symbol: "moon.stars.fill", title: prayer.title, detail: place.displayName, duration: .seconds(10), hasOwnSound: true))
            if playsSound {
                NSSound(named: "Glass")?.play()
            }
        }
    }
}

extension PrayerPlace {
    /// "Kota Malang" rather than "KOTA MALANG".
    var displayName: String {
        name.split(separator: " ").map { word in
            word == "KAB." ? "Kab." : word.prefix(1) + word.dropFirst().lowercased()
        }.joined(separator: " ")
    }
}

extension PrayerService {
    /// Twelve minutes before the next prayer, so the countdown peek shows. For render mode.
    func loadSample() {
        guard let next = Self.nextPrayer(after: .now, at: place) else { return }
        now = next.time.addingTimeInterval(-12 * 60)
    }
}
