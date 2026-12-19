import Foundation

/// User settings. Every key falls back to its default when missing from the file,
/// so older or hand-edited settings files keep working.
public struct Settings: Codable, Equatable, Sendable {
    public var outputFolder: URL
    public var myName: String
    /// Core Audio UID of the microphone; nil means the system default input.
    public var micDeviceUID: String?
    public var meetingAppBundleIDs: [String]
    /// Days to keep each meeting's compressed audio, so it can be transcribed again; 0 = don't keep.
    public var keepAudioDays: Int
    /// Where the audio goes: outside the transcripts folder, which may be a git repo.
    public var audioFolder: URL
    public var asrModel: String
    /// Stop when neither side has said anything for this many minutes; 0 = never.
    public var stopAfterQuietMinutes: Int
    /// Stop when a recording reaches this length; 0 = no limit.
    public var maxRecordingMinutes: Int
    /// Start and stop recording with meetings in the meeting apps.
    public var autoRecord: Bool
    /// Name meetings after the calendar event in progress (asks for calendar access).
    public var useCalendarTitles: Bool
    /// After each meeting, transcribe it again and tell the other voices apart (Speaker 1, 2…).
    public var speakersAfterMeeting: Bool
    /// Tell the others' voices apart while recording (Speaker 1, Speaker 2… or a known name).
    public var speakersLive: Bool

    public init(
        outputFolder: URL,
        myName: String,
        micDeviceUID: String?,
        meetingAppBundleIDs: [String],
        asrModel: String,
        keepAudioDays: Int = 30,
        audioFolder: URL = Settings.defaultAudioFolder,
        stopAfterQuietMinutes: Int = 15,
        maxRecordingMinutes: Int = 240,
        autoRecord: Bool = true,
        useCalendarTitles: Bool = false,
        speakersAfterMeeting: Bool = true,
        speakersLive: Bool = true
    ) {
        self.outputFolder = outputFolder
        self.myName = myName
        self.micDeviceUID = micDeviceUID
        self.meetingAppBundleIDs = meetingAppBundleIDs
        self.keepAudioDays = keepAudioDays
        self.audioFolder = audioFolder
        self.asrModel = asrModel
        self.stopAfterQuietMinutes = stopAfterQuietMinutes
        self.maxRecordingMinutes = maxRecordingMinutes
        self.autoRecord = autoRecord
        self.useCalendarTitles = useCalendarTitles
        self.speakersAfterMeeting = speakersAfterMeeting
        self.speakersLive = speakersLive
    }

    public static let defaultAudioFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/overhear/recordings", isDirectory: true)

    public static let `default` = Settings(
        outputFolder: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/overhear", isDirectory: true),
        myName: "Me",
        micDeviceUID: nil,
        meetingAppBundleIDs: ["com.microsoft.teams2", "com.microsoft.teams"],
        asrModel: "nemotron-unified-0.6b"
    )

    private enum CodingKeys: String, CodingKey {
        case outputFolder, myName, micDeviceUID, meetingAppBundleIDs, keepAudio, asrModel, keepAudioDays, audioFolder
        case stopAfterQuietMinutes, maxRecordingMinutes, autoRecord, useCalendarTitles, speakersAfterMeeting, speakersLive
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings.default
        if let path = try c.decodeIfPresent(String.self, forKey: .outputFolder) {
            outputFolder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            outputFolder = d.outputFolder
        }
        myName = try c.decodeIfPresent(String.self, forKey: .myName) ?? d.myName
        micDeviceUID = try c.decodeIfPresent(String.self, forKey: .micDeviceUID)
        meetingAppBundleIDs = try c.decodeIfPresent([String].self, forKey: .meetingAppBundleIDs) ?? d.meetingAppBundleIDs
        if let days = try c.decodeIfPresent(Int.self, forKey: .keepAudioDays) {
            keepAudioDays = days
        } else {
            // Files from before keepAudioDays: an explicit "don't keep" stays that way.
            keepAudioDays = try c.decodeIfPresent(Bool.self, forKey: .keepAudio) == false ? 0 : d.keepAudioDays
        }
        if let path = try c.decodeIfPresent(String.self, forKey: .audioFolder) {
            audioFolder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            audioFolder = d.audioFolder
        }
        asrModel = try c.decodeIfPresent(String.self, forKey: .asrModel) ?? d.asrModel
        stopAfterQuietMinutes = try c.decodeIfPresent(Int.self, forKey: .stopAfterQuietMinutes)
            ?? d.stopAfterQuietMinutes
        maxRecordingMinutes = try c.decodeIfPresent(Int.self, forKey: .maxRecordingMinutes) ?? d.maxRecordingMinutes
        autoRecord = try c.decodeIfPresent(Bool.self, forKey: .autoRecord) ?? d.autoRecord
        useCalendarTitles = try c.decodeIfPresent(Bool.self, forKey: .useCalendarTitles) ?? d.useCalendarTitles
        speakersAfterMeeting = try c.decodeIfPresent(Bool.self, forKey: .speakersAfterMeeting) ?? d.speakersAfterMeeting
        speakersLive = try c.decodeIfPresent(Bool.self, forKey: .speakersLive) ?? d.speakersLive
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(outputFolder.path, forKey: .outputFolder)
        try c.encode(myName, forKey: .myName)
        try c.encodeIfPresent(micDeviceUID, forKey: .micDeviceUID)
        try c.encode(meetingAppBundleIDs, forKey: .meetingAppBundleIDs)
        try c.encode(keepAudioDays, forKey: .keepAudioDays)
        try c.encode(audioFolder.path, forKey: .audioFolder)
        try c.encode(asrModel, forKey: .asrModel)
        try c.encode(stopAfterQuietMinutes, forKey: .stopAfterQuietMinutes)
        try c.encode(maxRecordingMinutes, forKey: .maxRecordingMinutes)
        try c.encode(autoRecord, forKey: .autoRecord)
        try c.encode(useCalendarTitles, forKey: .useCalendarTitles)
        try c.encode(speakersAfterMeeting, forKey: .speakersAfterMeeting)
        try c.encode(speakersLive, forKey: .speakersLive)
    }
}

public enum SettingsStore {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/overhear/settings.json")
    }

    /// Loads settings; a missing or unreadable file gives the defaults.
    public static func load(from url: URL = defaultURL) -> Settings {
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(Settings.self, from: data)
        else { return .default }
        return s
    }

    public static func save(_ settings: Settings, to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(settings).write(to: url, options: .atomic)
    }
}
