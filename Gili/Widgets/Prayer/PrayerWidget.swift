import SwiftUI

/// Today's prayer times, a countdown in peek before each prayer, and a pop at the time.
@Observable
final class PrayerWidget: GiliWidget {
    nonisolated let id = "prayer"
    let title = "Prayer"
    let symbol = "moon.stars"

    let service: PrayerService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = PrayerService(storage: storage, island: context.island)
    }

    func start() async { service.start() }
    func stop() { service.stop() }

    var peekPriority: Int { PeekPriority.prayerCountdown }

    var peek: PeekContent? {
        guard let countdown = service.countdown else { return nil }
        return PeekContent {
            Text(countdown.prayer.title)
                .font(.system(size: 12, weight: .semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        } trailing: {
            Text("\(countdown.minutes)m")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.orange)
        }
    }

    func page() -> some View { PrayerPage(service: service) }
    func settings() -> some View { PrayerSettings(service: service) }
}

private struct PrayerPage: View {
    let service: PrayerService

    var body: some View {
        if let place = service.place {
            let next = service.next
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(place.displayName, systemImage: "location")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let next {
                        Text("\(next.prayer.title) in \(Self.remaining(until: next.time, from: service.now))")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(service.today, id: \.prayer) { entry in
                        let isNext = entry.prayer == next?.prayer && Calendar.current.isDate(entry.time, inSameDayAs: next?.time ?? .distantPast)
                        VStack(spacing: 6) {
                            Text(entry.prayer.title)
                                .font(.callout)
                                .foregroundStyle(isNext ? .primary : .secondary)
                            Text(entry.time, format: Self.timeFormat(for: place))
                                .font(.title2.weight(.semibold).monospacedDigit())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(isNext ? Color.orange.opacity(0.25) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        .opacity(entry.prayer.isPrayer ? 1 : 0.7)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            WidgetUnavailableView(message: "Pick a place in Settings.", symbol: "moon.stars")
        }
    }

    static func timeFormat(for place: PrayerPlace) -> Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        style.timeZone = place.timeZone
        return style
    }

    static func remaining(until date: Date, from now: Date) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

private struct PrayerSettings: View {
    @Bindable var service: PrayerService
    @State private var query = ""

    var body: some View {
        LabeledContent("Place", value: service.place?.displayName ?? "None")
        TextField("Search kab/kota", text: $query, prompt: Text("Type a city, like Malang"))
        ForEach(service.catalog.search(query)) { place in
            Button {
                service.choose(place)
                query = ""
            } label: {
                HStack {
                    Text(place.displayName)
                    Spacer()
                    Text(place.province.capitalized)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        HStack {
            Button("Use my location") { service.useMyLocation() }
                .disabled(service.isLocating)
            if service.isLocating {
                ProgressView().controlSize(.small)
            }
        }
        if let note = service.locationNote {
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Toggle("Play a sound at prayer time", isOn: $service.playsSound)
    }
}
