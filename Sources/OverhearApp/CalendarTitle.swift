import EventKit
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

    private static func event(at now: Date) -> Event? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: now - 12 * 3600, end: now + earlyJoin, calendars: nil)
        let events = store.events(matching: predicate).map {
            Event(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                  busy: $0.availability != .free
                      && $0.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined,
                  attendees: ($0.attendees ?? [])
                      .filter { !$0.isCurrentUser && $0.participantType == .person }
                      .compactMap(\.name))
        }
        return pickEvent(events, now: now)
    }
}
