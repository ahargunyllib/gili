/// Every widget, in tab order.
///
/// To add a widget: create `Gili/Widgets/<Name>/` with a type that conforms to
/// `GiliWidget`, then add one line here.
enum WidgetRegistry {
    static func makeAll(_ context: WidgetContext) -> [any GiliWidget] {
        [
            NowPlayingWidget(context),
            ShelfWidget(context),
            NotesWidget(context),
            TasksWidget(context),
            ClipboardWidget(context),
            AIUsageWidget(context),
            AgentsWidget(context),
            MarketsWidget(context),
            ToolsWidget(context),
            FocusWidget(context),
            CalendarWidget(context),
            PrayerWidget(context),
            WaterWidget(context),
            BatteryWidget(context),
            SystemWidget(context),
            ClockWidget(context),
        ]
    }
}
