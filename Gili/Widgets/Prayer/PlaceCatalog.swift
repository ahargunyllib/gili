import CoreLocation
import Foundation

/// Every kab/kota in Kemenag's schedule, bundled with the app as `prayer-places.json`.
struct PlaceCatalog {
    static let defaultPlaceID = "1634"  // KOTA MALANG

    let places: [PrayerPlace]

    static func bundled() -> PlaceCatalog {
        guard let url = Bundle.main.url(forResource: "prayer-places", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let places = try? JSONDecoder().decode([PrayerPlace].self, from: data) else {
            return PlaceCatalog(places: [])
        }
        return PlaceCatalog(places: places)
    }

    func place(id: String) -> PrayerPlace? {
        places.first { $0.id == id }
    }

    /// Places whose name contains every word of `query`, ignoring case and "kab."/"kota".
    func search(_ query: String, limit: Int = 8) -> [PrayerPlace] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return places
            .filter { place in
                let name = place.name.lowercased()
                return words.allSatisfy { name.contains($0) }
            }
            .sorted { $0.name.count < $1.name.count }
            .prefix(limit)
            .map { $0 }
    }

    /// The kab/kota closest to `location`.
    func nearest(to location: CLLocation) -> PrayerPlace? {
        places.min { a, b in
            location.distance(from: CLLocation(latitude: a.latitude, longitude: a.longitude))
                < location.distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
        }
    }
}
