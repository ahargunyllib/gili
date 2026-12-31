import AppKit
import SwiftUI

/// What the closed island shows when nothing is live. Settings › Appearance picks one.
enum IdleLook: String, CaseIterable, Identifiable {
    /// Nothing: the island is the plain notch. The default.
    case plain
    /// The time, with a battery ring.
    case clock
    /// A pair of eyes beside the camera that follows the pointer.
    case eyes
    /// The date and time on the left, the volume and battery on the right.
    case status
    /// Up to two AI limits I pinned on the AI page, one on each side of the notch.
    case aiLimits

    var id: Self { self }

    var label: String {
        switch self {
        case .plain: "Plain notch"
        case .clock: "Clock"
        case .eyes: "Eyes"
        case .status: "Status"
        case .aiLimits: "AI limits"
        }
    }

    /// The look as a peek at the lowest priority, so anything live wins. Nil for the plain notch.
    /// `aiLimits` gives the pinned AI limits; with none pinned the island stays the plain notch.
    func candidate(
        geometry: @escaping () -> NotchGeometry?,
        aiLimits: () -> PeekContent? = { nil }
    ) -> PeekCandidate? {
        let content: PeekContent
        switch self {
        case .plain:
            return nil
        case .aiLimits:
            guard let pinned = aiLimits() else { return nil }
            content = pinned
        case .clock:
            content = PeekContent { IdleTime() } trailing: { IdleBatteryRing() }
        case .eyes:
            content = PeekContent {
                IdleEyes(side: .left, geometry: geometry)
            } trailing: {
                IdleEyes(side: .right, geometry: geometry)
            }
        case .status:
            content = PeekContent { IdleDateTime() } trailing: { IdleVolumeBattery() }
        }
        return PeekCandidate(priority: PeekPriority.idle, content: content)
    }

    /// Where an eye's pupil sits: toward `target`, at most 2.5 points from the middle, less
    /// when the pointer is close. Screen y grows upward and view y grows downward.
    nonisolated static func pupilOffset(from center: CGPoint, to target: CGPoint) -> CGSize {
        let dx = target.x - center.x
        let dy = target.y - center.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > 0.5 else { return .zero }
        let reach = min(distance / 40, 1) * 2.5
        return CGSize(width: dx / distance * reach, height: -dy / distance * reach)
    }
}

// MARK: Clock and Status

/// The time, updated each minute.
private struct IdleTime: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(TimeFormat.shared.string(context.date))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
    }
}

/// "Sat 19" over the time.
private struct IdleDateTime: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                Text(context.date.formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(TimeFormat.shared.string(context.date))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            .minimumScaleFactor(0.7)
            .lineLimit(1)
        }
    }
}

/// How often the battery and volume are read again for the idle looks.
private let idleReadEvery: TimeInterval = 5

/// The battery level as a ring, green while charging. Empty on a Mac without a battery.
private struct IdleBatteryRing: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: idleReadEvery)) { _ in
            if let battery = BatteryReading.current() {
                ZStack {
                    Circle().stroke(.white.opacity(0.2), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: Double(battery.percent) / 100)
                        .stroke(battery.isCharging ? Color.green : battery.percent <= 20 ? Color.red : Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if battery.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 7, weight: .bold))
                    }
                }
                .frame(width: 16, height: 16)
            }
        }
    }
}

/// The volume and battery symbols.
private struct IdleVolumeBattery: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: idleReadEvery)) { _ in
            HStack(spacing: 5) {
                if let volume = VolumeMonitor.current() {
                    Image(systemName: volume.symbol)
                }
                if let battery = BatteryReading.current() {
                    Image(systemName: Self.symbol(for: battery))
                        .foregroundStyle(battery.isCharging ? .green : battery.percent <= 20 ? .red : .white)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .minimumScaleFactor(0.7)
        }
    }

    static func symbol(for battery: BatteryReading) -> String {
        if battery.isCharging { return "battery.100percent.bolt" }
        return switch battery.percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

// MARK: Eyes

/// One wing of the eyes look. The eyes show on the pointer's side of the notch and follow
/// it. When the pointer crosses over, they slide behind the notch and come out on the other
/// side.
private struct IdleEyes: View {
    enum Side { case left, right }

    let side: Side
    let geometry: () -> NotchGeometry?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: Presence.shared.isAway)) { _ in
            let mouse = NSEvent.mouseLocation
            let notch = geometry()?.notchFrame ?? .zero
            let pointerSide: Side = mouse.x < notch.midX ? .left : .right
            ZStack {
                if pointerSide == side {
                    HStack(spacing: 3) {
                        Eye(look: IdleLook.pupilOffset(from: eyeCenter(in: notch), to: mouse))
                        Eye(look: IdleLook.pupilOffset(from: eyeCenter(in: notch), to: mouse))
                    }
                    .transition(.move(edge: side == .left ? .trailing : .leading))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(.spring(duration: 0.35), value: pointerSide)
        }
    }

    /// Roughly where this wing's eyes sit on screen.
    private func eyeCenter(in notch: CGRect) -> CGPoint {
        CGPoint(x: side == .left ? notch.minX - 20 : notch.maxX + 20, y: notch.midY)
    }

}

private struct Eye: View {
    let look: CGSize

    var body: some View {
        Ellipse()
            .fill(.white)
            .frame(width: 10, height: 13)
            .overlay {
                Circle()
                    .fill(.black)
                    .frame(width: 5, height: 5)
                    .offset(look)
            }
    }
}
