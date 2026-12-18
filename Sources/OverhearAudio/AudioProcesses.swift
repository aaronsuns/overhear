import CoreAudio
import Foundation

/// Core Audio's view of processes that use audio.
public enum AudioProcesses {
    struct Process {
        let objectID: AudioObjectID
        let bundleID: String
        let pid: pid_t
    }

    static func all() -> [Process] {
        let ids: [AudioObjectID] = CA.array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return ids.map { id in
            Process(
                objectID: id,
                bundleID: CA.string(id, kAudioProcessPropertyBundleID) ?? "",
                pid: CA.value(id, kAudioProcessPropertyPID, default: pid_t(-1)))
        }
    }

    /// Audio process objects belonging to any of the given apps. A helper process counts too:
    /// its bundle ID starts with the app's (e.g. "com.example.app.helper").
    static func objects(for bundleIDs: [String]) -> [AudioObjectID] {
        all().filter { p in bundleIDs.contains { p.bundleID == $0 || p.bundleID.hasPrefix($0 + ".") } }
            .map(\.objectID)
    }

    /// Bundle ID of the first configured meeting app that has an audio process right now.
    public static func runningMeetingApp(bundleIDs: [String]) -> String? {
        let present = Set(all().map(\.bundleID))
        return bundleIDs.first { id in present.contains { $0 == id || $0.hasPrefix(id + ".") } }
    }

    /// Our own audio process object, if Core Audio knows it.
    static func ownObject() -> AudioObjectID? {
        var pid = getpid()
        var out = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = CA.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let st = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &out)
        return st == noErr && out != kAudioObjectUnknown ? out : nil
    }
}

/// Small helpers for reading Core Audio properties.
enum CA {
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func array<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [T] {
        var addr = address(sel)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        let out = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { out.deallocate() }
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, out) == noErr else { return [] }
        return Array(UnsafeBufferPointer(start: out, count: count))
    }

    static func value<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, default d: T) -> T {
        var addr = address(sel)
        var v = d
        var size = UInt32(MemoryLayout<T>.size)
        let st = withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) }
        return st == noErr ? v : d
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = address(sel)
        var v: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v) == noErr, let s = v else { return nil }
        return s.takeRetainedValue() as String
    }

    static func check(_ st: OSStatus, _ what: String) throws {
        if st != noErr { throw CaptureError.coreAudio(what, st) }
    }

    static func defaultOutputDeviceUID() -> String? {
        let dev: AudioObjectID = value(AudioObjectID(kAudioObjectSystemObject),
                                       kAudioHardwarePropertyDefaultSystemOutputDevice,
                                       default: AudioObjectID(kAudioObjectUnknown))
        return dev == kAudioObjectUnknown ? nil : string(dev, kAudioDevicePropertyDeviceUID)
    }
}
