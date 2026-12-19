import Foundation
import Testing
@testable import OverhearCore

private func tmpDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

private func fileWith(_ s: String) -> URL {
    let u = tmpDir().appendingPathComponent("settings.json")
    try! s.write(to: u, atomically: true, encoding: .utf8)
    return u
}

@Test func missingFileGivesDefaults() {
    #expect(SettingsStore.load(from: tmpDir().appendingPathComponent("none.json")) == .default)
}

@Test func partialFileKeepsOtherDefaults() {
    let s = SettingsStore.load(from: fileWith(#"{"myName":"Sam"}"#))
    #expect(s.myName == "Sam")
    #expect(s.keepAudioDays == 30)
    #expect(s.outputFolder == Settings.default.outputFolder)
}

@Test func corruptFileGivesDefaults() {
    #expect(SettingsStore.load(from: fileWith("{not json")) == .default)
}

@Test func roundTrip() throws {
    let u = tmpDir().appendingPathComponent("sub/settings.json")
    var s = Settings.default
    s.keepAudioDays = 7
    s.audioFolder = URL(fileURLWithPath: "/tmp/rec", isDirectory: true)
    try SettingsStore.save(s, to: u)
    #expect(SettingsStore.load(from: u) == s)
}

@Test func defaultValues() {
    let d = Settings.default
    #expect(d.outputFolder.path.hasSuffix("/Documents/overhear"))
    #expect(d.myName == "Me")
    #expect(d.micDeviceUID == nil)
    #expect(d.meetingAppBundleIDs == ["com.microsoft.teams2", "com.microsoft.teams"])
    #expect(d.asrModel == "nemotron-unified-0.6b")
}

@Test func audioDefaultsKeepThirtyDaysOutsideTranscripts() {
    let d = Settings.default
    #expect(d.keepAudioDays == 30)
    #expect(d.audioFolder.path.hasSuffix("/Library/Application Support/overhear/recordings"))
}

@Test func oldKeepAudioOffMeansKeepNone() {
    #expect(SettingsStore.load(from: fileWith(#"{"keepAudio":false}"#)).keepAudioDays == 0)
    #expect(SettingsStore.load(from: fileWith(#"{"keepAudio":true}"#)).keepAudioDays == 30)
}

@Test func autoRecordDefaults() {
    #expect(Settings.default.autoRecord == true)
    #expect(Settings.default.useCalendarTitles == false)
    let old = SettingsStore.load(from: fileWith(#"{"myName":"A"}"#))
    #expect(old.autoRecord == true && old.useCalendarTitles == false)
    let off = SettingsStore.load(from: fileWith(#"{"autoRecord":false,"useCalendarTitles":true}"#))
    #expect(off.autoRecord == false && off.useCalendarTitles == true)
}

@Test func speakersLiveDefaultsOnAndRoundTrips() throws {
    #expect(Settings.default.speakersLive)
    var s = Settings.default
    s.speakersLive = false
    let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
    #expect(!back.speakersLive)
    // A settings file from before the setting existed turns it on.
    let old = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
    #expect(old.speakersLive)
}
