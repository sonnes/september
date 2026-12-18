import AVFoundation
import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// A sound output on this Mac, as Settings lists it.
public struct AudioOutputDevice: Equatable, Sendable, Identifiable {
    /// Persistent Core Audio identifier (`kAudioDevicePropertyDeviceUID`).
    public let uid: String
    /// Human-readable name (`kAudioObjectPropertyName`), such as `Mac mini Speakers`.
    public let name: String

    public var id: String { uid }

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }

    /// `saved` when it is among `devices`, or `nil` for the system default output.
    public static func resolvedUID(saved: String?, in devices: [AudioOutputDevice]) -> String? {
        guard let saved, devices.contains(where: { $0.uid == saved }) else { return nil }
        return saved
    }
}

/// Reads the sound outputs and the default sound output of a Mac.
public protocol AudioOutputListing: Sendable {
    func devices() -> [AudioOutputDevice]
    func defaultDeviceUID() -> String?
}

/// Reads sound outputs from Core Audio and routes an `AVAudioEngine` to one
/// without changing the default output of macOS.
public struct CoreAudioOutputs: AudioOutputListing {
    public init() {}

    public func devices() -> [AudioOutputDevice] {
        Self.allDeviceIDs().compactMap { device in
            guard Self.hasOutputStreams(device),
                let uid = Self.string(device, selector: kAudioDevicePropertyDeviceUID),
                let name = Self.string(device, selector: kAudioObjectPropertyName),
                !uid.isEmpty, !name.isEmpty
            else { return nil }
            return AudioOutputDevice(uid: uid, name: name)
        }
    }

    public func defaultDeviceUID() -> String? {
        var address = Self.globalAddress(kAudioHardwarePropertyDefaultOutputDevice)
        var device: AudioObjectID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return Self.string(device, selector: kAudioDevicePropertyDeviceUID)
    }

    /// The Core Audio object ID of a current sound output with `uid`.
    public static func deviceID(forUID uid: String) -> AudioObjectID? {
        allDeviceIDs().first { device in
            hasOutputStreams(device) && string(device, selector: kAudioDevicePropertyDeviceUID) == uid
        }
    }

    /// Points `engine` at the sound output `uid`, for output only.
    @discardableResult
    public static func route(_ engine: AVAudioEngine, toUID uid: String) -> Bool {
        guard let device = deviceID(forUID: uid) else { return false }
        return route(engine, to: device)
    }

    /// Points `engine` at `device`, turning off input on its I/O unit so a
    /// broken default input never blocks output playback.
    public static func route(_ engine: AVAudioEngine, to device: AudioObjectID) -> Bool {
        guard let unit = engine.outputNode.audioUnit else { return false }
        var off: UInt32 = 0
        var on: UInt32 = 1
        var target = device
        let disableInput = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1,
            &off, UInt32(MemoryLayout<UInt32>.size))
        guard disableInput == noErr else { return false }
        let enableOutput = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0,
            &on, UInt32(MemoryLayout<UInt32>.size))
        guard enableOutput == noErr else { return false }
        let setDevice = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &target, UInt32(MemoryLayout<AudioObjectID>.size))
        return setDevice == noErr
    }

    static func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    private static func allDeviceIDs() -> [AudioObjectID] {
        var address = globalAddress(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func hasOutputStreams(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ object: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = globalAddress(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
            let cfString = value?.takeRetainedValue()
        else { return nil }
        return cfString as String
    }
}

/// The sound outputs on this Mac, kept current as devices connect or leave.
@MainActor
public final class AudioOutputCatalog: ObservableObject {
    @Published public private(set) var devices: [AudioOutputDevice] = []
    @Published public private(set) var defaultDeviceUID: String?

    private let source: any AudioOutputListing
    private var listener: SystemOutputListener?

    public init(source: any AudioOutputListing = CoreAudioOutputs()) {
        self.source = source
    }

    /// The name of the Mac's current default sound output, when listed.
    public var defaultDeviceName: String? {
        guard let uid = defaultDeviceUID else { return nil }
        return devices.first { $0.uid == uid }?.name
    }

    /// The label of the option that follows the default sound output of macOS.
    public var systemDefaultTitle: String {
        if let name = defaultDeviceName {
            return "System Default (\(name))"
        }
        return "System Default"
    }

    /// `saved` when that sound output is connected, or `nil` for the system default.
    public func resolvedUID(for saved: String?) -> String? {
        AudioOutputDevice.resolvedUID(saved: saved, in: devices)
    }

    public func refresh() {
        devices = source.devices()
        defaultDeviceUID = source.defaultDeviceUID()
    }

    /// Watches Core Audio for added, removed, or changed default sound outputs.
    public func startMonitoring() {
        guard listener == nil else { return }
        listener = SystemOutputListener { [weak self] in
            self?.refresh()
        }
    }
}

/// Holds the Core Audio property listener block and removes it on deallocation.
private final class SystemOutputListener {
    private let block: AudioObjectPropertyListenerBlock

    init(onChange: @escaping @MainActor () -> Void) {
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { onChange() }
        }
        self.block = block
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = CoreAudioOutputs.globalAddress(selector)
            AudioObjectAddPropertyListenerBlock(system, &address, DispatchQueue.main, block)
        }
    }

    deinit {
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = CoreAudioOutputs.globalAddress(selector)
            AudioObjectRemovePropertyListenerBlock(system, &address, DispatchQueue.main, block)
        }
    }
}
