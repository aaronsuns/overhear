import EventKit
import OverhearCore
import Foundation

/// Names a meeting after the calendar event in progress, when the user allows calendar access.
public enum CalendarTitle {
    public struct Event: Sendable {
        public var title: String
        public var start: Date
        public var end: Date
        public var allDay: Bool
        /// False for "free" blocks and invitations the user declined.
        public var busy: Bool = true
        /// The people invited, without the user and without rooms.
        public var attendees: [String] = []
    }

    /// Someone on an invitation, as EventKit describes them.
    public struct Person: Sendable, Equatable {
        public enum Kind: Sendable { case person, unknown, room, resource, group }
        public var name: String?
        public var isMe: Bool
        public var kind: Kind
    }

    /// The names to offer for an event's voices: the organizer, then the attendees, without me,
    /// rooms, resources and groups. People of unknown kind are kept (Exchange reports most people
    /// that way). An address as a name becomes "Anna Berg" when it reads "anna.berg@…", else it
    /// is dropped.
    public static func attendeeNames(_ attendees: [Person], organizer: Person?) -> [String] {
        var seen = Set<String>()
        return ([organizer].compactMap { $0 } + attendees)
            .filter { !$0.isMe && ($0.kind == .person || $0.kind == .unknown) }
            .compactMap { p in p.name.flatMap(readable) }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    private static func readable(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard let at = n.firstIndex(of: "@") else { return n.isEmpty ? nil : n }
        let parts = n[..<at].split(whereSeparator: { $0 == "." || $0 == "_" })
        guard parts.count >= 2, parts.allSatisfy({ $0.allSatisfy(\.isLetter) }) else { return nil }
        return parts.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
    }

    /// People often join a few minutes before the start time.
    static let earlyJoin: TimeInterval = 5 * 60

    /// The title of the timed event happening at `now` (or about to start), preferring the one
    /// that started most recently; nil if there is none.
    public static func pick(_ events: [Event], now: Date) -> String? {
        pickEvent(events, now: now)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The timed event happening at `now` (or about to start) with a title, preferring the one
    /// that started most recently.
    public static func pickEvent(_ events: [Event], now: Date) -> Event? {
        events
            .filter { !$0.allDay && $0.busy && $0.start - earlyJoin <= now && now < $0.end }
            .filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .max { $0.start < $1.start }
    }

    /// macOS hasn't asked the user about calendar access yet.
    public static var accessUndecided: Bool { EKEventStore.authorizationStatus(for: .event) == .notDetermined }

    /// Asks for calendar access (shows the system prompt the first time). True when granted.
    public static func requestAccess() async -> Bool {
        (try? await EKEventStore().requestFullAccessToEvents()) ?? false
    }

    /// The current event's title from the user's calendars; nil without access or without an event.
    public static func current(now: Date = Date()) -> String? {
        event(at: now).flatMap { pick([$0], now: now) }
    }

    /// Who was invited to the event at `date` (a meeting's start), for naming its voices; empty
    /// without access or without an event.
    public static func attendees(at date: Date) -> [String] {
        event(at: date)?.attendees ?? []
    }

    /// The event at a meeting's start: its title and who was invited; nil without access or event.
    public static func meetingEvent(at date: Date) -> MeetingEvent? {
        event(at: date).map { MeetingEvent(title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines), attendees: $0.attendees.map(SpeakerNaming.displayName)) }
    }

    private static func event(at now: Date) -> Event? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: now - 12 * 3600, end: now + earlyJoin, calendars: nil)
        let events = store.events(matching: predicate).map {
            Event(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                  busy: $0.availability != .free
                      && $0.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined,
                  attendees: attendeeNames(($0.attendees ?? []).map(person), organizer: $0.organizer.map(person)))
        }
        return pickEvent(events, now: now)
    }

    private static func person(_ p: EKParticipant) -> Person {
        let kind: Person.Kind = switch p.participantType {
        case .person: .person
        case .room: .room
        case .resource: .resource
        case .group: .group
        default: .unknown
        }
        return Person(name: p.name, isMe: p.isCurrentUser, kind: kind)
    }
}
