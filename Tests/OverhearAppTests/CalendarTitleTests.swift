import Foundation
import Testing
@testable import OverhearApp

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func ev(_ title: String, _ startMin: Double, _ endMin: Double, allDay: Bool = false,
                 busy: Bool = true) -> CalendarTitle.Event {
    CalendarTitle.Event(title: title, start: now + startMin * 60, end: now + endMin * 60, allDay: allDay, busy: busy)
}

@Test func picksEventInProgress() {
    #expect(CalendarTitle.pick([ev("Lunch", -120, -60), ev("Weekly sync", -5, 25), ev("1:1", 30, 60)], now: now)
            == "Weekly sync")
}

@Test func prefersMostRecentlyStarted() {
    // A long block and a meeting that started inside it: the meeting is the one being joined.
    #expect(CalendarTitle.pick([ev("Focus time", -60, 120), ev("Design review", -2, 28)], now: now)
            == "Design review")
}

@Test func joiningEarlyCounts() {
    // Joined two minutes before the start time.
    #expect(CalendarTitle.pick([ev("Standup", 2, 17)], now: now) == "Standup")
}

@Test func skipsAllDay() {
    #expect(CalendarTitle.pick([ev("Holiday", -600, 600, allDay: true)], now: now) == nil)
}

@Test func noneGivesNil() {
    #expect(CalendarTitle.pick([], now: now) == nil)
    #expect(CalendarTitle.pick([ev("  ", -5, 25)], now: now) == nil)
}

@Test func skipsFreeOrDeclinedEvents() {
    // A "free" focus block, or an invitation turned down, is not the meeting being joined.
    #expect(CalendarTitle.pick([ev("Focus time", -1, 60, busy: false), ev("Sync", -30, 30)], now: now) == "Sync")
}

@Test func attendeesComeFromTheEventInProgress() {
    var sync = ev("Weekly sync", -5, 25)
    sync.attendees = ["Anna Berg", "Bo Ek"]
    let e = CalendarTitle.pickEvent([ev("Lunch", -120, -60), sync], now: now)
    #expect(e?.attendees == ["Anna Berg", "Bo Ek"])
}

@Test func attendeeNamesKeepPeopleOfUnknownTypeAndDropRooms() {
    typealias P = CalendarTitle.Person
    let names = CalendarTitle.attendeeNames([
        P(name: "Anna Berg", isMe: false, kind: .person),
        P(name: "Bo Ek", isMe: false, kind: .unknown),          // Exchange often says unknown
        P(name: "Room 4", isMe: false, kind: .room),
        P(name: "Projector", isMe: false, kind: .resource),
        P(name: "Team list", isMe: false, kind: .group),
        P(name: "Me Myself", isMe: true, kind: .person),
        P(name: nil, isMe: false, kind: .person),
    ], organizer: nil)
    #expect(names == ["Anna Berg", "Bo Ek"])
}

@Test func attendeeAddressesBecomeNamesOrAreDropped() {
    typealias P = CalendarTitle.Person
    let names = CalendarTitle.attendeeNames([
        P(name: "cid.dahl@example.com", isMe: false, kind: .person),
        P(name: "xy1234@example.com", isMe: false, kind: .person),
    ], organizer: nil)
    #expect(names == ["Cid Dahl"])
}

@Test func theOrganizerIsAddedOnce() {
    typealias P = CalendarTitle.Person
    let anna = P(name: "Anna Berg", isMe: false, kind: .person)
    #expect(CalendarTitle.attendeeNames([anna], organizer: P(name: "Dan Ro", isMe: false, kind: .person))
            == ["Dan Ro", "Anna Berg"])
    #expect(CalendarTitle.attendeeNames([anna], organizer: anna) == ["Anna Berg"])
    #expect(CalendarTitle.attendeeNames([anna], organizer: P(name: "Me Myself", isMe: true, kind: .person))
            == ["Anna Berg"])
}
