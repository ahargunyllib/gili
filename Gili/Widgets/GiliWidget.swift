import SwiftUI

/// One feature of Gili. Each widget lives in its own folder under `Gili/Widgets/`
/// and is listed once in `WidgetRegistry.swift`.
///
/// Rules (see PRODUCT.md):
/// - Data lives in the widget's own `@Observable` service, not in its views.
/// - Pops go through `Island.pop(_:)`, never the window.
/// - Settings and files go through the widget's `WidgetStorage`.
/// - When its source is down, the page shows `WidgetUnavailableView`, never a pop or a crash.
@MainActor
protocol GiliWidget: AnyObject, Identifiable where ID == String {
    associatedtype Page: View
    associatedtype SettingsSection: View

    /// A stable id, like "nowplaying" or "shelf". Used for storage keys and folders.
    /// Declare it as `nonisolated let id = "..."`, to match `Identifiable`.
    nonisolated var id: String { get }
    /// The tab label.
    var title: String { get }
    /// The SF Symbol for the tab.
    var symbol: String { get }
    /// Toggled in Settings. `WidgetHost` starts and stops the widget to match.
    var isEnabled: Bool { get set }

    /// Begin polling or listening.
    func start() async
    func stop()

    /// What to show while the island is closed, or nil for nothing.
    var peek: PeekContent? { get }
    var peekPriority: Int { get }

    /// Keys the page answers while the open island has the keyboard, like Space to play.
    /// They show in the island's list of keys.
    var keyCommands: [KeyCommand] { get }

    /// The open-tab content.
    @ViewBuilder func page() -> Page
    /// The widget's section in Settings.
    @ViewBuilder func settings() -> SettingsSection

    /// Fills the widget with made-up data, for render mode. The widget isn't started then.
    func loadSample()
}

extension GiliWidget {
    var peek: PeekContent? { nil }
    var peekPriority: Int { 0 }
    var keyCommands: [KeyCommand] { [] }

    func settings() -> EmptyView { EmptyView() }
    func loadSample() {}

    /// The page, type-erased, for the tab view.
    var pageView: AnyView { AnyView(page()) }
    /// The settings section, type-erased, for the Settings window.
    var settingsView: AnyView { AnyView(settings()) }
    /// True when the widget can show something in peek.
    var canPeek: Bool { peekPriority > 0 }
    /// True when the widget has its own Settings section.
    var hasSettings: Bool { SettingsSection.self != EmptyView.self }
}

/// What every widget is given when it is made.
struct WidgetContext {
    let island: Island
}
