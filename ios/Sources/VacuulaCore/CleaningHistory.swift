import Foundation

public struct CleaningRecord: Decodable, Identifiable, Sendable {
    public struct Timing: Decodable, Sendable {
        public let start: String?
        public let end: String?
        public let charging: Double?
        public let error: Double?
        public let pause: Double?
        public var startDate: Date? { CleaningRecord.date(start) }
        public var endDate: Date? { CleaningRecord.date(end) }
        public var duration: TimeInterval? {
            guard let startDate, let endDate, endDate >= startDate else { return nil }
            return endDate.timeIntervalSince(startDate)
        }
    }
    public struct Pass: Decodable, Sendable {
        public struct Stats: Decodable, Sendable { public let area: Double?; public let pickup_count: Int? }
        public struct Settings: Decodable, Sendable { public let mode: String?; public let navigation_mode: String? }
        public let timing: Timing?
        public let track_uuid: String?
        public let state: String?
        public let stats: Stats?
        public let settings: Settings?
        public let autonomous_dock: Bool?
        public let roomName: String?
    }
    public let id: String
    public let robot: String
    public let floorplan: String?
    public let persistent_rank_uuid: String?
    public let started_by: String?
    public let battery_consumed: Double?
    public let cleaning_complete: Bool?
    public let timing: Timing?
    public let runs: [Pass]?
    public var startDate: Date? { timing?.startDate }
    public var squareMetres: Double? {
        guard let runs, !runs.isEmpty else { return nil }
        let areas = runs.compactMap { $0.stats?.area }
        guard areas.count == runs.count, areas.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let sum = areas.reduce(0, +)
        return sum.isFinite ? sum : nil
    }
    public var squareFeet: Double? { squareMetres.map { $0 * 10.7639104167 } }
    public var batteryUsed: Double? { battery_consumed.flatMap { $0.isFinite && (0...100).contains($0) ? $0 : nil } }
    public var isWholeFloor: Bool { !(runs ?? []).isEmpty && (runs ?? []).allSatisfy { $0.track_uuid?.isEmpty == true } }
    public var outcome: String {
        let states = (runs ?? []).compactMap(\.state)
        if states.contains("error") || states.contains("not_reachable") { return "Needs attention" }
        if states.contains("canceled") || states.contains("cancelled") { return "Cancelled" }
        if cleaning_complete == true && !states.isEmpty && states.allSatisfy({ $0 == "done" }) { return "Completed" }
        if cleaning_complete == true { return "Ended" }
        if states.contains("paused") { return "Paused snapshot" }
        if states.contains("in_progress") { return "In-progress snapshot" }
        return "Incomplete"
    }
    /// The cleaned room when the run names it or its zone id matches a saved room. Whole-home cleans return nil.
    public func roomTitle(in rooms: [Boundary]) -> String? {
        var titles: [String] = []
        var seen = Set<String>()
        for pass in runs ?? [] {
            if let name = pass.roomName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, seen.insert("name:" + name).inserted {
                titles.append(name)
                continue
            }
            let id = pass.track_uuid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !id.isEmpty, seen.insert("id:" + id).inserted else { continue }
            guard let match = rooms.first(where: { $0.id == id }) else { continue }
            let name = match.name.trimmingCharacters(in: .whitespacesAndNewlines)
            titles.append(name.isEmpty ? "Unnamed room" : name)
        }
        return titles.isEmpty ? nil : titles.joined(separator: ", ")
    }
    /// A scheduled D7 run often omits the room. Use the one saved time that day within 20 minutes.
    public func scheduledRoomTitle(events: [Gen3ScheduleEvent], rooms: [Boundary], calendar: Calendar) -> String? {
        guard isScheduled, let start = startDate else { return nil }
        let day = calendar.component(.weekday, from: start) - 1
        let startMinutes = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
        let close = events.filter { event in
            guard event.day == day, let clock = Self.clockMinutes(event.startTime) else { return false }
            return abs(clock - startMinutes) <= 20
        }
        guard close.count == 1, let event = close.first else { return nil }
        if let name = event.boundaryName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        guard let id = event.boundaryId, !id.isEmpty, let match = rooms.first(where: { $0.id == id }) else { return nil }
        let name = match.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
    public func cleanedRoomTitle(events: [Gen3ScheduleEvent] = [], rooms: [Boundary] = [], calendar: Calendar = .current) -> String? {
        roomTitle(in: rooms) ?? scheduledRoomTitle(events: events, rooms: rooms, calendar: calendar)
    }
    private static func clockMinutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }
    public var isScheduled: Bool { started_by == "schedule" }
    public var sourceSymbol: String {
        switch started_by {
        case "app": return "iphone"
        case "button": return "hand.tap"
        case "schedule": return "calendar"
        case "internal": return "robotic.vacuum"
        default: return "questionmark.circle"
        }
    }
    public var source: String {
        switch started_by {
        case "app": return "App"; case "button": return "Robot button"; case "schedule": return "Schedule"
        case "internal": return "Robot"; default: return "Unknown"
        }
    }
    public static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
    /// Firmware uploads intermediate and final records with different IDs for one start time.
    public static func sessions(_ records: [CleaningRecord], robot: String) -> [CleaningRecord] {
        var grouped = [String: CleaningRecord]()
        for record in records where record.robot == robot {
            let key = record.startDate.map { String($0.timeIntervalSince1970) } ?? "id:" + record.id
            if let previous = grouped[key] {
                let oldEnd = previous.timing?.endDate ?? .distantPast
                let newEnd = record.timing?.endDate ?? .distantPast
                if newEnd < oldEnd { continue }
                if newEnd == oldEnd {
                    if previous.cleaning_complete == true && record.cleaning_complete != true { continue }
                    if previous.cleaning_complete == record.cleaning_complete && previous.id > record.id { continue }
                }
            }
            grouped[key] = record
        }
        return grouped.values.sorted {
            if $0.startDate == $1.startDate { return $0.id > $1.id }
            return ($0.startDate ?? .distantPast) > ($1.startDate ?? .distantPast)
        }
    }
}

public struct HistoryDayGroup: Identifiable, Sendable {
    public let id: String
    public let start: Date?
    public let records: [CleaningRecord]
    public init(start: Date?, records: [CleaningRecord]) {
        self.start = start
        self.records = records
        self.id = start.map { String($0.timeIntervalSince1970) } ?? "undated"
    }
    public static func grouping(_ records: [CleaningRecord], calendar: Calendar = .current) -> [HistoryDayGroup] {
        var groups: [(Date?, [CleaningRecord])] = []
        for record in records {
            let day = record.startDate.map { calendar.startOfDay(for: $0) }
            if let index = groups.indices.last, groups[index].0 == day {
                var dayRecords = groups[index].1
                dayRecords.append(record)
                groups[index].1 = dayRecords
            } else {
                groups.append((day, [record]))
            }
        }
        return groups.map { HistoryDayGroup(start: $0.0, records: $0.1) }
    }
    public func title(relativeTo now: Date, calendar: Calendar = .current) -> String {
        guard let start else { return "Date unavailable" }
        if calendar.isDate(start, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(start, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).month(.abbreviated).day()
        if calendar.component(.year, from: start) != calendar.component(.year, from: now) { style = style.year() }
        return start.formatted(style)
    }
}

private struct Gen3RunEnvelope: Decodable {
    struct Run: Decodable {
        let status: String?
        let launched_from: String?
        let mode: Int?
        let navigation_mode: Int?
        let start_at: String?
        let end_at: String?
        let run_charge_at_start: Double?
        let run_charge_at_end: Double?
        let time_in_suspended_cleaning: Double?
        let time_in_error: Double?
        let time_in_pause: Double?
        let cleaned_area: Double?
        let is_docked: Bool?
        let picked_up_count: Int?
        let category: Int?
        let boundaryId: String?
        let boundary_id: String?
        let boundaryName: String?
        let boundary_name: String?
        let boundary: BoundaryRef?
        struct BoundaryRef: Decodable { let id: String?; let name: String? }
    }
    let id: String
    let robot: String
    let persistent_map: String?
    let run: Run
}

extension CleaningRecord {
    fileprivate init(gen3 envelope: Gen3RunEnvelope) {
        let run = envelope.run
        let status = run.status == "complete" ? "done" : (run.status ?? "")
        let used: Double? = {
            guard let start = run.run_charge_at_start, let end = run.run_charge_at_end else { return nil }
            let value = start - end
            return value.isFinite && (0...100).contains(value) ? value : nil
        }()
        let modeName: String? = run.mode == 1 ? "eco" : run.mode == 2 ? "normal" : nil
        let navigationName: String? = run.navigation_mode == 1 ? "normal" : run.navigation_mode == 2 ? "extra care" : run.navigation_mode == 3 ? "deep" : nil
        let timing = Timing(start: run.start_at, end: run.end_at, charging: run.time_in_suspended_cleaning, error: run.time_in_error, pause: run.time_in_pause)
        let boundaryID = [run.boundaryId, run.boundary_id, run.boundary?.id].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let boundaryName = [run.boundaryName, run.boundary_name, run.boundary?.name].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let roomID = run.category == 2 || run.category == 3 ? nil : boundaryID
        self.init(id: envelope.id, robot: envelope.robot, floorplan: envelope.persistent_map, persistent_rank_uuid: nil,
                  started_by: run.launched_from, battery_consumed: used, cleaning_complete: status == "done", timing: timing,
                  runs: [Pass(timing: timing, track_uuid: roomID, state: status.isEmpty ? nil : status,
                              stats: Pass.Stats(area: run.cleaned_area, pickup_count: run.picked_up_count),
                              settings: Pass.Settings(mode: modeName, navigation_mode: navigationName), autonomous_dock: run.is_docked,
                              roomName: roomID == nil ? nil : boundaryName)])
    }
}

extension CleaningRecord {
    public static func gen3Sessions(_ data: Data, robot: String) throws -> [CleaningRecord] {
        let runs = try JSONDecoder().decode([Gen3RunEnvelope].self, from: data)
        return sessions(runs.map { CleaningRecord(gen3: $0) }, robot: robot)
    }
}

extension VacuulaAPI {
    public func cleaningHistory(_ robot: Robot) async throws -> [CleaningRecord] {
        let payload = try await data(["robot", robot.id, "runs"])
        if robot.type == "neato.gen3" { return try CleaningRecord.gen3Sessions(payload, robot: robot.id) }
        guard robot.type == "neato.gen4" else { throw ClientError.message("Cleaning history is currently available for Gen4 robots.") }
        return CleaningRecord.sessions(try JSONDecoder().decode([CleaningRecord].self, from: payload), robot: robot.id)
    }
}

public enum RequestFailure {
    public static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
