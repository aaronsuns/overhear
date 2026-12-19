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

    /// Whether any of the given apps (helpers included) is recording or playing audio right now.
    /// Read-only property reads; cheap enough to call once a second.
    public static func activity(bundleIDs: [String]) -> MeetingActivity {
        var result = MeetingActivity.none
        var outputApp: String?
        for p in all() {
            guard let app = bundleIDs.first(where: { p.bundleID == $0 || p.bundleID.hasPrefix($0 + ".") }) else { continue }
            let input: UInt32 = CA.value(p.objectID, kAudioProcessPropertyIsRunningInput, default: 0)
            let output: UInt32 = CA.value(p.objectID, kAudioProcessPropertyIsRunningOutput, default: 0)
            if input != 0 { result.input = true; result.app = result.app ?? app }
            if output != 0 { result.output = true; outputApp = outputApp ?? app }
        }
        result.app = result.app ?? outputApp
        return result
    }

    /// Bundle ID of the first configured meeting app that has an audio process right now.
    public static func runningMeetingApp(bundleIDs: [String]) -> String? {
        let present = Set(all().map(\.bundleID))
        return bundleIDs.first { id in present.contains { $0 == id || $0.hasPrefix(id + ".") } }
    }

    /// "pid bundle-id" for each audio process of the given apps, for diagnostics.
    public static func describe(bundleIDs: [String]) -> [String] {
        all().filter { p in bundleIDs.contains { p.bundleID == $0 || p.bundleID.hasPrefix($0 + ".") } }
            .map { "\($0.pid) \($0.bundleID)" }
    }

    /// UID of the output device the first of these processes that is playing audio plays to.
    static func outputDeviceUID(of objects: [AudioObjectID]) -> String? {
        deviceUID(of: objects, scope: kAudioObjectPropertyScopeOutput)
    }

    /// UID of the input device the first of these processes that is recording records from.
    static func inputDeviceUID(of objects: [AudioObjectID]) -> String? {
        deviceUID(of: objects, scope: kAudioObjectPropertyScopeInput)
    }

    private static func deviceUID(of objects: [AudioObjectID], scope: AudioObjectPropertyScope) -> String? {
        for obj in objects {
            var addr = CA.address(kAudioProcessPropertyDevices, scope: scope)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr, size > 0 else { continue }
            var devs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
            guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &devs) == noErr else { continue }
            if let uid = devs.lazy.compactMap({ CA.string($0, kAudioDevicePropertyDeviceUID) }).first { return uid }
        }
        return nil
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

    static func defaultInputDeviceUID() -> String? {
        let dev: AudioObjectID = value(AudioObjectID(kAudioObjectSystemObject),
                                       kAudioHardwarePropertyDefaultInputDevice,
                                       default: AudioObjectID(kAudioObjectUnknown))
        return dev == kAudioObjectUnknown ? nil : string(dev, kAudioDevicePropertyDeviceUID)
    }

    static func defaultOutputDeviceUID() -> String? {
        let dev: AudioObjectID = value(AudioObjectID(kAudioObjectSystemObject),
                                       kAudioHardwarePropertyDefaultSystemOutputDevice,
                                       default: AudioObjectID(kAudioObjectUnknown))
        return dev == kAudioObjectUnknown ? nil : string(dev, kAudioDevicePropertyDeviceUID)
    }
}
