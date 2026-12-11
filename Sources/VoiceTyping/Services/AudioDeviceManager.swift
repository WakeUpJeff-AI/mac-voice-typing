import Foundation
import CoreAudio
import AudioToolbox

struct AudioInputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

/// Enumerates CoreAudio input devices and resolves the user's preferred one.
enum AudioDeviceManager {

    static func inputDevices() -> [AudioInputDevice] {
        return allDeviceIDs().compactMap { id in
            guard inputChannelCount(of: id) > 0 else { return nil }
            guard let name = stringProperty(id, kAudioObjectPropertyName),
                  let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return AudioInputDevice(id: id, uid: uid, name: name)
        }
    }

    static func defaultInputDevice() -> AudioInputDevice? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        guard let name = stringProperty(id, kAudioObjectPropertyName),
              let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else { return nil }
        return AudioInputDevice(id: id, uid: uid, name: name)
    }

    // MARK: Start/end cue output

    /// Where a start/end cue may be played.
    struct CueOutput: Equatable {
        let uid: String
        let isBuiltIn: Bool
        /// Has a microphone too, i.e. a headset rather than loudspeakers.
        let isHeadset: Bool
        let isMuted: Bool
    }

    /// Picks the device for the start/end cues, or nil to stay silent.
    ///
    /// External loudspeakers are never used: opening a stream for a short cue
    /// wakes their amplifier, which makes a loud pop even while muted. The
    /// alerts device can't simply be trusted, because macOS moves it to the
    /// main speakers by itself (e.g. when the audio service restarts).
    static func chooseCueOutput(alerts: CueOutput?, builtIn: CueOutput?) -> String? {
        let candidate: CueOutput?
        if let alerts, alerts.isBuiltIn || alerts.isHeadset {
            candidate = alerts
        } else {
            candidate = builtIn
        }
        guard let candidate, !candidate.isMuted else { return nil }
        return candidate.uid
    }

    /// UID of the device to play the start/end cues on right now, or nil for none.
    static func cueOutputDeviceUID() -> String? {
        let alertsID: AudioDeviceID? = systemObjectProperty(kAudioHardwarePropertyDefaultSystemOutputDevice)
        let builtInID = allDeviceIDs().first { isBuiltIn($0) && hasOutput($0) }
        return chooseCueOutput(alerts: alertsID.flatMap(cueOutput), builtIn: builtInID.flatMap(cueOutput))
    }

    private static func cueOutput(_ id: AudioDeviceID) -> CueOutput? {
        guard id != 0, let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else { return nil }
        return CueOutput(uid: uid,
                         isBuiltIn: isBuiltIn(id),
                         isHeadset: inputChannelCount(of: id) > 0,
                         isMuted: uint32Property(id, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) == 1)
    }

    private static func isBuiltIn(_ id: AudioDeviceID) -> Bool {
        uint32Property(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) == kAudioDeviceTransportTypeBuiltIn
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Returns the device matching `uid`, or nil (→ use system default).
    static func device(withUID uid: String) -> AudioInputDevice? {
        guard !uid.isEmpty else { return nil }
        return inputDevices().first { $0.uid == uid }
    }

    // MARK: Helpers

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func systemObjectProperty(_ selector: AudioObjectPropertySelector) -> UInt32? {
        uint32Property(AudioObjectID(kAudioObjectSystemObject), selector, kAudioObjectPropertyScopeGlobal)
    }

    private static func uint32Property(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                       _ scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func inputChannelCount(of id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let bufferListPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { bufferListPtr.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, bufferListPtr) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(bufferListPtr.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) { ptr -> OSStatus in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, ptr)
        }
        guard status == noErr, let cf = value?.takeRetainedValue() else { return nil }
        return cf as String
    }
}
