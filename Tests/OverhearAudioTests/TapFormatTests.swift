import CoreAudio
import Testing
@testable import OverhearAudio

private func asbd(rate: Double) -> AudioStreamBasicDescription {
    AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                                mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
}

@Test func deviceRateWinsOverTapLabel() {
    // AirPods in a call: the tap says 48 kHz but the device delivers 24 kHz.
    #expect(CaptureFormat.effective(tap: asbd(rate: 48_000), deviceRate: 24_000).mSampleRate == 24_000)
}

@Test func unknownDeviceRateKeepsTapRate() {
    #expect(CaptureFormat.effective(tap: asbd(rate: 48_000), deviceRate: 0).mSampleRate == 48_000)
}

@Test func otherFieldsUnchanged() {
    let e = CaptureFormat.effective(tap: asbd(rate: 48_000), deviceRate: 24_000)
    #expect(e.mChannelsPerFrame == 2)
    #expect(e.mBytesPerFrame == 8)
}
