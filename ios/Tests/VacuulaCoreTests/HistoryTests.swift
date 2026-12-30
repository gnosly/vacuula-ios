import Foundation
import Testing
@testable import VacuulaCore

struct HistoryTests {
    private func record(id: String = "a", start: String = "2026-10-19T08:40:00Z", end: String = "2026-10-19T08:42:00Z", state: String = "done", area: String = "22", track: String = "", complete: Bool = true) throws -> CleaningRecord {
        try JSONDecoder().decode(CleaningRecord.self, from: Data("""
        {"id":"\(id)","robot":"r","started_by":"schedule","cleaning_complete":\(complete),"battery_consumed":12,"timing":{"start":"\(start)","end":"\(end)"},"runs":[{"track_uuid":"\(track)","state":"\(state)","stats":{"area":\(area)}}]}
        """.utf8))
    }
    @Test func exampleSnapshotsBecomeSixDistinctCleans() throws {
        let url = try #require(Bundle.module.url(forResource: "gen4-runs", withExtension: "json", subdirectory: "Fixtures"))
        let raw = try JSONDecoder().decode([CleaningRecord].self, from: Data(contentsOf: url))
        #expect(raw.count == 10)
        let sessions = CleaningRecord.sessions(raw, robot: "EXAMPLE-ROBOT-001")
        #expect(sessions.count == 6)
        #expect(sessions.first?.id == "00000000-0000-4000-8000-000000000010")
        #expect(sessions.first?.outcome == "Cancelled")
        #expect(sessions.first?.source == "Schedule")
        let turbo = try #require(sessions.first { $0.id == "00000000-0000-4000-8000-000000000006" })
        #expect(abs(try #require(turbo.squareFeet) - 236.8753) < 0.01)
        #expect(turbo.timing?.duration == 1722)
        #expect(turbo.batteryUsed == 12)
        #expect(CleaningRecord.sessions(raw, robot: "other").isEmpty)
    }
    @Test func cancelledIsNotCompletedEvenWhenFirmwareClosesTheClean() throws {
        #expect(try record(state: "canceled", complete: true).outcome == "Cancelled")
        #expect(try record(state: "not_reachable", complete: true).outcome == "Needs attention")
        #expect(try record(state: "paused", complete: false).outcome == "Paused snapshot")
        #expect(try record(state: "done").outcome == "Completed")
    }
    @Test func snapshotSelectionIsStableAndDoesNotAddAreasTogether() throws {
        let partial = try record(id: "partial", end: "2026-10-19T08:41:00Z", state: "paused", area: "1", complete: false)
        let final = try record(id: "final", area: "2")
        #expect(CleaningRecord.sessions([partial, final], robot: "r").map(\.id) == ["final"])
        #expect(CleaningRecord.sessions([final, partial], robot: "r").map(\.id) == ["final"])
        #expect(CleaningRecord.sessions([partial, final], robot: "r").first?.squareMetres == 2)
        #expect(try record(start: "bad").timing?.duration == nil)
        #expect(try record(end: "2026-10-19T08:39:00Z").timing?.duration == nil)
    }
    @Test func gen3RunBecomesACleaningRecord() throws {
        let data = Data(#"[{"id":"run-1","robot":"D7-1","persistent_map":"map-1","run":{"status":"complete","launched_from":"schedule","mode":2,"navigation_mode":1,"start_at":"2026-11-20T07:00:00Z","end_at":"2026-11-20T07:40:00Z","run_charge_at_start":90,"run_charge_at_end":70,"cleaned_area":18.5,"is_docked":true,"picked_up_count":1}}]"#.utf8)
        let records = try CleaningRecord.gen3Sessions(data, robot: "D7-1")
        let record = try #require(records.first)
        #expect(record.outcome == "Completed")
        #expect(record.source == "Schedule")
        #expect(record.isScheduled)
        #expect(record.batteryUsed == 20)
        #expect(record.squareMetres == 18.5)
        #expect(record.timing?.duration == 2400)
        #expect(record.floorplan == "map-1")
        #expect(record.cleanedRoomTitle() == nil)
    }
    @Test func gen3RoomCleanKeepsTheBoundaryName() throws {
        let named = Data(#"[{"id":"run-room","robot":"D7-1","persistent_map":"map-1","run":{"status":"done","launched_from":"app","category":4,"mode":1,"navigation_mode":1,"start_at":"2026-11-20T07:00:00Z","end_at":"2026-11-20T07:20:00Z","cleaned_area":8,"boundary_id":"kitchen","boundary_name":"Kitchen"}}]"#.utf8)
        let record = try #require(try CleaningRecord.gen3Sessions(named, robot: "D7-1").first)
        #expect(record.cleanedRoomTitle() == "Kitchen")
        let lookedUp = Data(#"[{"id":"run-id","robot":"D7-1","persistent_map":"map-1","run":{"status":"done","launched_from":"schedule","category":4,"mode":1,"navigation_mode":1,"start_at":"2026-11-20T18:30:00Z","end_at":"2026-11-20T18:50:00Z","cleaned_area":8,"boundaryId":"hall"}}]"#.utf8)
        let byID = try #require(try CleaningRecord.gen3Sessions(lookedUp, robot: "D7-1").first)
        let hall = Boundary(id: "hall", name: "Hall", color: nil, type: "polygon", function: "cleaning", vertices: [], enabled: true)
        #expect(byID.roomTitle(in: [hall]) == "Hall")
        let house = Data(#"[{"id":"run-house","robot":"D7-1","persistent_map":"map-1","run":{"status":"done","launched_from":"schedule","category":2,"mode":1,"navigation_mode":1,"start_at":"2026-11-20T09:00:00Z","end_at":"2026-11-20T09:40:00Z","cleaned_area":20,"boundary_id":"kitchen","boundary_name":"Kitchen"}}]"#.utf8)
        let whole = try #require(try CleaningRecord.gen3Sessions(house, robot: "D7-1").first)
        #expect(whole.cleanedRoomTitle(rooms: [hall]) == nil)
    }
    @Test func scheduledRunUsesTheMatchingSavedRoom() throws {
        let record = try record(start: "2026-11-18T17:30:00Z", end: "2026-11-18T17:50:00Z")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        let kitchen = Boundary(id: "kitchen", name: "Kitchen", color: nil, type: "polygon", function: "cleaning", vertices: [], enabled: true)
        let match = Gen3ScheduleEvent(day: 3, startTime: "18:30", mode: 1, boundaryId: "kitchen")
        let otherDay = Gen3ScheduleEvent(day: 4, startTime: "18:30", mode: 1, boundaryId: "hall")
        #expect(record.cleanedRoomTitle(events: [otherDay, match], rooms: [kitchen], calendar: calendar) == "Kitchen")
        let named = Gen3ScheduleEvent(day: 3, startTime: "18:40", mode: 1, boundaryId: "old", boundaryName: "Cook room")
        #expect(record.scheduledRoomTitle(events: [named], rooms: [], calendar: calendar) == "Cook room")
        let far = Gen3ScheduleEvent(day: 3, startTime: "20:00", mode: 1, boundaryId: "kitchen")
        #expect(record.scheduledRoomTitle(events: [far], rooms: [kitchen], calendar: calendar) == nil)
    }
    @Test func historyGroupsByDayAndDropsTheRepeatedYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(CleaningRecord.date("2026-12-14T12:00:00Z"))
        let today = try record(id: "today", start: "2026-12-14T08:00:00Z", end: "2026-12-14T08:20:00Z")
        let yesterdayLate = try record(id: "y1", start: "2026-12-13T18:00:00Z", end: "2026-12-13T18:20:00Z")
        let yesterdayEarly = try record(id: "y2", start: "2026-12-13T07:00:00Z", end: "2026-12-13T07:20:00Z")
        let october = try record(id: "oct", start: "2026-10-19T08:00:00Z", end: "2026-10-19T08:20:00Z")
        let lastYear = try record(id: "old", start: "2025-10-19T08:00:00Z", end: "2025-10-19T08:20:00Z")
        let groups = HistoryDayGroup.grouping([today, yesterdayLate, yesterdayEarly, october, lastYear], calendar: calendar)
        #expect(groups.map(\.records.count) == [1, 2, 1, 1])
        #expect(groups[0].title(relativeTo: now, calendar: calendar) == "Today")
        #expect(groups[1].title(relativeTo: now, calendar: calendar) == "Yesterday")
        let octoberTitle = groups[2].title(relativeTo: now, calendar: calendar)
        #expect(!octoberTitle.contains("2026"))
        #expect(groups[3].title(relativeTo: now, calendar: calendar).contains("2025"))
        let undated = HistoryDayGroup.grouping([try record(start: "bad")], calendar: calendar)
        #expect(undated.first?.title(relativeTo: now, calendar: calendar) == "Date unavailable")
    }
    @Test func cancelledRequestsAreNotUserFacingErrors() {
        #expect(RequestFailure.isCancellation(CancellationError()))
        #expect(RequestFailure.isCancellation(URLError(.cancelled)))
        #expect(!RequestFailure.isCancellation(URLError(.timedOut)))
    }
}
