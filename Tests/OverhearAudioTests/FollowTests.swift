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
