import CoreAudio
import Foundation

/// The output volume at one moment.
nonisolated struct VolumeReading: Equatable, Sendable {
    /// From 0 to 1.
    var level: Double
    var isMuted: Bool

    /// The SF Symbol for this level.
    var symbol: String {
        if isMuted || level == 0 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    /// The level that shows in the pop: 0 while muted.
    var shownLevel: Double { isMuted ? 0 : level }
}

/// Pops a level bar when the output volume changes or is muted. It listens to Core Audio
/// on the default output device, and follows that device when it changes.
@Observable
final class VolumeMonitor {
    private(set) var isRunning = false

    private let island: Island
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var last: VolumeReading?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?

    static let popKey = "volume"

    private static var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyVolumeScalar,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    init(island: Island) {
        self.island = island
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.followDefaultDevice() }
        }
        deviceListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, listener)
        followDefaultDevice()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let deviceListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, deviceListener)
        }
        deviceListener = nil
        unwatchDevice()
    }

    /// Moves the volume listeners to the current default output. A new device doesn't pop.
    private func followDefaultDevice() {
        unwatchDevice()
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return }
        device = id
        last = Self.read(id)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.volumeChanged() }
        }
        volumeListener = listener
        AudioObjectAddPropertyListenerBlock(id, &Self.volumeAddress, .main, listener)
        AudioObjectAddPropertyListenerBlock(id, &Self.muteAddress, .main, listener)
    }

    private func unwatchDevice() {
        if let volumeListener, device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &Self.volumeAddress, .main, volumeListener)
            AudioObjectRemovePropertyListenerBlock(device, &Self.muteAddress, .main, volumeListener)
        }
        volumeListener = nil
        device = AudioObjectID(kAudioObjectUnknown)
    }

    private func volumeChanged() {
        guard let reading = Self.read(device), reading != last else { return }
        last = reading
        island.pop(Self.pop(for: reading))
    }

    static func pop(for reading: VolumeReading) -> Pop {
        Pop(
            source: "battery",
            symbol: reading.symbol,
            title: reading.isMuted ? "Muted" : "Volume",
            detail: reading.isMuted ? nil : "\(Int((reading.level * 100).rounded()))%",
            duration: .milliseconds(1500),
            level: reading.shownLevel,
            key: popKey
        )
    }

    /// The default output device's volume now, or nil when it has no volume control.
    static func current() -> VolumeReading? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return read(id)
    }

    /// The device's volume and mute, or nil for a device without a volume control.
    private static func read(_ device: AudioObjectID) -> VolumeReading? {
        var level = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &level) == noErr else { return nil }
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &muted) != noErr { muted = 0 }
        return VolumeReading(level: Double(level), isMuted: muted != 0)
    }
}
