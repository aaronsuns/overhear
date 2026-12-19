import Testing
@testable import OverhearAudio

@Test func firstKnownDeviceTriggersMove() {
    #expect(DeviceFollower.nextDevice(current: "dock", observed: "airpods", fallback: "dock") == "airpods")
}

@Test func sameDeviceNoMove() {
    #expect(DeviceFollower.nextDevice(current: "airpods", observed: "airpods", fallback: "dock") == nil)
}

@Test func silentAppKeepsCurrentDevice() {
    // The app stopped playing (no device reported): stay where we are, don't bounce to the default.
    #expect(DeviceFollower.nextDevice(current: "airpods", observed: nil, fallback: "dock") == nil)
}

@Test func noCurrentUsesFallback() {
    #expect(DeviceFollower.nextDevice(current: nil, observed: nil, fallback: "dock") == "dock")
}

@Test func switchToSpeakersMidCall() {
    #expect(DeviceFollower.nextDevice(current: "airpods", observed: "speakers", fallback: "dock") == "speakers")
}

@Test func vanishedCurrentDeviceFallsBack() {
    // AirPods went back in the case after the call: the app reports nothing, the device is gone.
    #expect(DeviceFollower.nextDevice(current: "airpods", observed: nil, fallback: "macbook",
                                      isAvailable: { $0 != "airpods" }) == "macbook")
}

@Test func vanishedObservedDeviceIgnored() {
    #expect(DeviceFollower.nextDevice(current: "macbook", observed: "airpods", fallback: "macbook",
                                      isAvailable: { $0 != "airpods" }) == nil)
}

@Test func stalledCaptureIsReopened() {
    var h = CaptureHealth()
    #expect(h.check(callbacks: 0, now: 0) == .ok)
    #expect(h.check(callbacks: 10, now: 2) == .ok)
    #expect(h.check(callbacks: 10, now: 4) == .ok)          // 2 s without a callback: still fine
    #expect(h.check(callbacks: 10, now: 6.1) == .stalled)   // over 4 s: reopen
    #expect(h.check(callbacks: 11, now: 8) == .ok)
}
