import SwiftUI

/// How the island looks and behaves. Saved in UserDefaults under `app.<name>`.
/// Every option applies at once, with no restart.
@Observable
final class AppSettings {
    // MARK: Options

    enum TabStyle: String, CaseIterable, Identifiable {
        /// Icons, and the title of the selected tab only.
        case selectedTitle
        case iconsOnly
        /// Every title. The tab bar scrolls when they don't fit.
        case allTitles
        var id: Self { self }
        var label: String {
            switch self {
            case .selectedTitle: "Icons, title on the selected tab"
            case .iconsOnly: "Icons only"
            case .allTitles: "Icons and titles"
            }
        }
    }

    enum PanelSize: String, CaseIterable, Identifiable {
        case compact, regular, large
        var id: Self { self }
        var label: String { rawValue.capitalized }
        var size: CGSize {
            switch self {
            case .compact: CGSize(width: 560, height: 260)
            case .regular: CGSize(width: 640, height: 300)
            case .large: CGSize(width: 760, height: 360)
            }
        }
    }

    enum WingWidth: String, CaseIterable, Identifiable {
        case narrow, regular, wide
        var id: Self { self }
        var label: String { rawValue.capitalized }
        var width: CGFloat {
            switch self {
            case .narrow: 40
            case .regular: 52
            case .wide: 72
            }
        }
    }

    enum Accent: String, CaseIterable, Identifiable {
        case white, blue, purple, pink, orange, yellow, green
        var id: Self { self }
        var label: String { rawValue.capitalized }
        var color: Color {
            switch self {
            case .white: .white
            case .blue: .blue
            case .purple: .purple
            case .pink: .pink
            case .orange: .orange
            case .yellow: .yellow
            case .green: .green
            }
        }
    }

    enum Surface: String, CaseIterable, Identifiable {
        /// Pure black, like the hardware notch.
        case black
        /// Black with a thin light edge.
        case outlined
        /// A very dark grey.
        case graphite
        var id: Self { self }
        var label: String {
            switch self {
            case .black: "Black"
            case .outlined: "Black with an edge"
            case .graphite: "Graphite"
            }
        }
        var fill: Color {
            switch self {
            case .black, .outlined: .black
            case .graphite: Color(white: 0.11)
            }
        }
    }

    enum Motion: String, CaseIterable, Identifiable {
        case snappy, regular, gentle, off
        var id: Self { self }
        var label: String { rawValue.capitalized }
        /// The spring, or nil for no animation.
        var animation: Animation? {
            switch self {
            case .snappy: .spring(duration: 0.25, bounce: 0.12)
            case .regular: .spring(duration: 0.35, bounce: 0.18)
            case .gentle: .spring(duration: 0.5, bounce: 0.25)
            case .off: nil
            }
        }
        /// The spring for shrinking: no bounce, so the island settles into the notch
        /// without a wobble. It ends inside `duration`, before the window shrinks.
        var shrinkAnimation: Animation? {
            switch self {
            case .snappy: .spring(duration: 0.22, bounce: 0)
            case .regular: .spring(duration: 0.3, bounce: 0)
            case .gentle: .spring(duration: 0.42, bounce: 0)
            case .off: nil
            }
        }
        /// How long the animation runs, so the window can shrink after it.
        var duration: Duration {
            switch self {
            case .snappy: .milliseconds(300)
            case .regular: .milliseconds(450)
            case .gentle: .milliseconds(600)
            case .off: .milliseconds(30)
            }
        }
    }

    enum OpenTrigger: String, CaseIterable, Identifiable {
        case hover, click
        var id: Self { self }
        var label: String {
            switch self {
            case .hover: "Hover"
            case .click: "Click"
            }
        }
    }

    enum FirstTab: String, CaseIterable, Identifiable {
        /// The tab that was open last time.
        case last
        /// The first tab in the tab bar.
        case first
        /// The tab of the widget whose peek is showing, or the last tab when none is.
        case live
        var id: Self { self }
        var label: String {
            switch self {
            case .last: "The last tab I used"
            case .first: "The first tab"
            case .live: "The tab of what's in peek"
            }
        }
    }

    enum PopLength: String, CaseIterable, Identifiable {
        case short, regular, long
        var id: Self { self }
        var label: String { rawValue.capitalized }
        var scale: Double {
            switch self {
            case .short: 0.6
            case .regular: 1
            case .long: 1.75
            }
        }
    }

    // MARK: Appearance

    var tabStyle: TabStyle { didSet { save(tabStyle.rawValue, "tabStyle") } }
    var panelSize: PanelSize { didSet { save(panelSize.rawValue, "panelSize") } }
    var wingWidth: WingWidth { didSet { save(wingWidth.rawValue, "wingWidth") } }
    var accent: Accent { didSet { save(accent.rawValue, "accent") } }
    var surface: Surface { didSet { save(surface.rawValue, "surface") } }
    var motion: Motion { didSet { save(motion.rawValue, "motion") } }
    /// What the closed island shows when nothing is live.
    var idleLook: IdleLook { didSet { save(idleLook.rawValue, "idleLook") } }

    // MARK: General

    /// The clock every time in Gili follows.
    var clock: ClockStyle {
        didSet {
            save(clock.rawValue, "clock")
            TimeFormat.shared.clock = clock
        }
    }

    /// A short sound when a pop shows.
    var popSounds: Bool { didSet { save(popSounds, "popSounds") } }

    /// True when `pop` should play the pop sound.
    func playsSound(for pop: Pop) -> Bool {
        popSounds && !pop.hasOwnSound
    }

    // MARK: Behavior

    var openTrigger: OpenTrigger { didSet { save(openTrigger.rawValue, "openTrigger") } }
    /// Milliseconds the mouse rests on the island before it opens.
    var openDelay: Double { didSet { save(openDelay, "openDelay") } }
    /// Milliseconds outside the island before it closes.
    var closeDelay: Double { didSet { save(closeDelay, "closeDelay") } }
    /// When off, only a click outside closes the island.
    var closesOnLeave: Bool { didSet { save(closesOnLeave, "closesOnLeave") } }
    var firstTab: FirstTab { didSet { save(firstTab.rawValue, "firstTab") } }
    var popLength: PopLength { didSet { save(popLength.rawValue, "popLength") } }
    /// A tap on a Force Touch trackpad when the island opens.
    var haptics: Bool { didSet { save(haptics, "haptics") } }
    /// When off, the closed island shows no peeks at all. Pops and running tasks still show.
    var showsPeeks: Bool { didSet { save(showsPeeks, "showsPeeks") } }
    /// Widgets whose peeks are turned off.
    private(set) var peeksOff: Set<String> { didSet { save(peeksOff.sorted(), "peeksOff") } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = RuntimeEnvironment.defaults) {
        self.defaults = defaults
        func read<T: RawRepresentable<String>>(_ name: String, _ fallback: T) -> T {
            defaults.string(forKey: "app.\(name)").flatMap(T.init(rawValue:)) ?? fallback
        }
        tabStyle = read("tabStyle", .iconsOnly)
        panelSize = read("panelSize", .regular)
        wingWidth = read("wingWidth", .regular)
        accent = read("accent", .white)
        surface = read("surface", .black)
        motion = read("motion", .regular)
        idleLook = read("idleLook", .plain)
        openTrigger = read("openTrigger", .hover)
        firstTab = read("firstTab", .last)
        popLength = read("popLength", .regular)
        clock = read("clock", .system)
        popSounds = defaults.object(forKey: "app.popSounds") as? Bool ?? false
        openDelay = defaults.object(forKey: "app.openDelay") as? Double ?? 250
        closeDelay = defaults.object(forKey: "app.closeDelay") as? Double ?? 400
        closesOnLeave = defaults.object(forKey: "app.closesOnLeave") as? Bool ?? true
        haptics = defaults.object(forKey: "app.haptics") as? Bool ?? false
        showsPeeks = defaults.object(forKey: "app.showsPeeks") as? Bool ?? true
        peeksOff = Set(defaults.stringArray(forKey: "app.peeksOff") ?? [])
    }

    func showsPeek(for widgetID: String?) -> Bool {
        guard showsPeeks else { return false }
        guard let widgetID else { return true }
        return !peeksOff.contains(widgetID)
    }

    func setShowsPeek(_ shows: Bool, for widgetID: String) {
        if shows { peeksOff.remove(widgetID) } else { peeksOff.insert(widgetID) }
    }

    /// The island's sizes for the chosen options.
    var layout: IslandLayout {
        IslandLayout(wing: wingWidth.width, openSize: panelSize.size)
    }

    /// Every option back to its default.
    func reset() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("app.") && key != WidgetHost.orderKey && key != WidgetHost.hiddenKey {
            defaults.removeObject(forKey: key)
        }
        let fresh = AppSettings(defaults: defaults)
        tabStyle = fresh.tabStyle
        panelSize = fresh.panelSize
        wingWidth = fresh.wingWidth
        accent = fresh.accent
        surface = fresh.surface
        motion = fresh.motion
        idleLook = fresh.idleLook
        openTrigger = fresh.openTrigger
        openDelay = fresh.openDelay
        closeDelay = fresh.closeDelay
        closesOnLeave = fresh.closesOnLeave
        firstTab = fresh.firstTab
        popLength = fresh.popLength
        clock = fresh.clock
        popSounds = fresh.popSounds
        haptics = fresh.haptics
        showsPeeks = fresh.showsPeeks
        peeksOff = fresh.peeksOff
    }

    private func save(_ value: Any, _ name: String) {
        defaults.set(value, forKey: "app.\(name)")
    }
}

/// The island's sizes that the owner can change.
struct IslandLayout: Equatable {
    /// The extra width on each side of the notch in peek.
    var wing: CGFloat = 52
    /// The open panel, below the notch.
    var openSize = CGSize(width: 640, height: 300)
}
