import Foundation

/// One widget's own settings and files.
/// Settings go in UserDefaults under `<widget-id>.<key>`.
/// Files go in `~/Library/Application Support/Gili/<widget-id>/`. Render mode swaps both
/// for empty scratch places, see `RuntimeEnvironment`.
struct WidgetStorage {
    let widgetID: String
    var defaults: UserDefaults

    init(widgetID: String, defaults: UserDefaults = RuntimeEnvironment.defaults) {
        self.widgetID = widgetID
        self.defaults = defaults
    }

    func key(_ name: String) -> String { "\(widgetID).\(name)" }

    func bool(_ name: String, default fallback: Bool) -> Bool {
        defaults.object(forKey: key(name)) as? Bool ?? fallback
    }

    func int(_ name: String, default fallback: Int) -> Int {
        defaults.object(forKey: key(name)) as? Int ?? fallback
    }

    func string(_ name: String) -> String? {
        defaults.string(forKey: key(name))
    }

    func set(_ value: Any?, for name: String) {
        defaults.set(value, forKey: key(name))
    }

    /// A Codable value stored as JSON.
    func decoded<Value: Decodable>(_ type: Value.Type, for name: String) -> Value? {
        guard let data = defaults.data(forKey: key(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func encode(_ value: some Encodable, for name: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key(name))
    }

    /// The widget's folder in Application Support, created on first use.
    var directory: URL {
        let url = RuntimeEnvironment.filesRoot
            .appending(path: widgetID, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
