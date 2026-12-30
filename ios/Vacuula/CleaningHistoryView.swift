import SwiftUI
import VacuulaCore

struct CleaningHistoryView: View {
    @EnvironmentObject private var store: AppStore
    var scheduledOnly = false
    private var records: [CleaningRecord] { scheduledOnly ? store.cleaningHistory.filter(\.isScheduled) : store.cleaningHistory }
    var body: some View {
        List {
            if store.robot?.type != "neato.gen4" && store.robot?.type != "neato.gen3" {
                ContentUnavailableView("History unavailable", systemImage: "clock", description: Text("Cleaning history isn’t available for this robot."))
            } else {
                if store.historyLoading { ProgressView("Loading cleaning history…") }
                if let error = store.historyError {
                    Section {
                        Label("History unavailable", systemImage: "wifi.exclamationmark")
                        Text(error).foregroundStyle(.secondary)
                        Button("Try again") { Task { await store.refreshHistory() } }
                    }
                } else if !store.historyLoaded && !store.historyLoading {
                    Text("Previous cleans will appear when the server answers.").foregroundStyle(.secondary)
                }
                if store.historyLoaded {
                    if records.isEmpty {
                        ContentUnavailableView("No previous cleans", systemImage: "clock", description: Text("Run statistics appear after the robot uploads them to the server."))
                    } else {
                        ForEach(HistoryDayGroup.grouping(records)) { group in
                            Section {
                                ForEach(group.records) { record in
                                    NavigationLink {
                                        CleaningRecordView(record: record)
                                    } label: {
                                        CleaningRecordRow(record: record, room: store.cleanedRoomTitle(record))
                                    }.accessibilityIdentifier("cleaning-record-" + record.id)
                                }
                            } header: {
                                Text(group.title(relativeTo: Date()))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .textCase(nil)
                            }
                        }
                    }
                }

            }
        }
        .navigationTitle(scheduledOnly ? "Scheduled cleans" : "Cleaning history")
        .onAppear { Task { await store.refreshHistory() } }
        .onChange(of: store.isActive) { _, active in if active { Task { await store.refreshHistory() } } }
        .refreshable { await store.refreshHistory() }
        .toolbar {
            Button("Refresh history", systemImage: "arrow.clockwise") { Task { await store.refreshHistory() } }
                .disabled(store.historyLoading)
        }
    }
}

struct CleaningRecordRow: View {
    let record: CleaningRecord
    var showsDay = false
    var room: String? = nil
    private var notableOutcome: String? {
        switch record.outcome {
        case "Completed", "Ended": return nil
        default: return record.outcome
        }
    }
    private var when: String {
        guard let date = record.startDate else { return showsDay ? "Date unavailable" : "Time unavailable" }
        return showsDay ? date.formatted(date: .abbreviated, time: .shortened) : date.formatted(date: .omitted, time: .shortened)
    }
    private var accessibilityText: String {
        [when, room, notableOutcome, record.source].compactMap { value in
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }.joined(separator: ", ")
    }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(when).font(.body)
                if let room, !room.isEmpty { Text(room).font(.subheadline).foregroundStyle(.secondary) }
                if let notableOutcome { Text(notableOutcome).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Image(systemName: record.sourceSymbol)
                .font(.body)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

struct RecentRunsSection: View {
    @EnvironmentObject private var store: AppStore
    var scheduledOnly = false
    private var records: [CleaningRecord] { scheduledOnly ? store.cleaningHistory.filter(\.isScheduled) : store.cleaningHistory }
    var body: some View {
        if store.robot?.type == "neato.gen4" || store.robot?.type == "neato.gen3" {
            Section {
                if !store.historyLoaded && store.historyError == nil { ProgressView("Loading previous cleans…") }
                else if let error = store.historyError {
                    Text(error).font(.subheadline).foregroundStyle(.secondary)
                    Button("Try again") { Task { await store.refreshHistory() } }
                } else if !store.historyLoaded { Text("Previous cleans haven’t loaded yet.").foregroundStyle(.secondary) }
                else if records.isEmpty { Text("No previous cleans recorded yet.").foregroundStyle(.secondary) }
                else if let record = records.first {
                    NavigationLink { CleaningRecordView(record: record) } label: {
                        CleaningRecordRow(record: record, showsDay: true, room: store.cleanedRoomTitle(record))
                    }.accessibilityIdentifier("home-recent-" + record.id)
                }
            } header: { Text("Last clean") }
        }
    }
}

struct CleaningRecordView: View {
    @EnvironmentObject private var store: AppStore
    let record: CleaningRecord
    var body: some View {
        List {
            Section("Summary") {
                LabeledContent("Outcome", value: record.outcome)
                if let date = record.startDate { LabeledContent("Started", value: date.formatted(date: .abbreviated, time: .shortened)) }
                if let date = record.timing?.endDate { LabeledContent("Last recorded", value: date.formatted(date: .abbreviated, time: .shortened)) }
                LabeledContent("Started by", value: record.source)
                if let room = store.cleanedRoomTitle(record) { LabeledContent("Room", value: room) }
                LabeledContent("Elapsed time", value: durationText(record.timing?.duration))
                LabeledContent("Cleaned area", value: areaText(record.squareFeet))
                    .accessibilityIdentifier("run-cleaned-area")
                LabeledContent("Battery used", value: record.batteryUsed.map { percentText($0) } ?? "Unavailable")
            }
            if store.robot?.type != "neato.gen3" {
            Section {
                if let estimate = store.requestedAreas[record.id] {
                    if let percent = estimate.percentage(cleanedSquareMetres: record.squareMetres) {
                        LabeledContent("Estimated coverage", value: percentText(percent)).accessibilityIdentifier("run-area-comparison")
                    }
                    LabeledContent("Requested area (estimated)", value: areaText(estimate.squareFeet))
                    LabeledContent("Scope", value: estimate.scope)
                    LabeledContent("Current saved map", value: estimate.mapName)
                } else {
                    Text(store.areaUnavailableReason(record))
                        .foregroundStyle(.secondary)
                }
            } header: { Text("Requested area") } footer: {
                Text("Estimated from the current saved map’s free space, excluding no-go areas and limited to requested rooms when known. Historical requests may have used different maps or room boundaries. Reported passes can overlap, so estimates may exceed 100%. A cancelled clean remains cancelled.")
            }
            }
            Section("Cleaning segments") {
                ForEach(Array((record.runs ?? []).enumerated()), id: \.offset) { index, pass in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Segment \(index + 1)").font(.headline)
                        Text((pass.state ?? "Unknown").replacingOccurrences(of: "_", with: " ").capitalized)
                        LabeledContent("Area", value: areaText(pass.stats?.area.map { $0 * 10.7639104167 }))
                        LabeledContent("Elapsed time", value: durationText(pass.timing?.duration))
                        if let mode = pass.settings?.mode { LabeledContent("Power", value: mode.capitalized) }
                        if let mode = pass.settings?.navigation_mode { LabeledContent("Navigation", value: mode.capitalized) }
                        if let docked = pass.autonomous_dock { LabeledContent("Returned to base", value: docked ? "Yes" : "No") }
                        if let pickups = pass.stats?.pickup_count { LabeledContent("Times picked up", value: pickups.formatted()) }
                    }.padding(.vertical, 4)
                }
            }
        }.navigationTitle("Clean details").navigationBarTitleDisplayMode(.inline)
    }
}

private func areaText(_ value: Double?) -> String {
    guard let value, value.isFinite, value >= 0 else { return "Unavailable" }
    return value.formatted(.number.precision(.fractionLength(0))) + " sq ft"
}
private func percentText(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) + "%" }
private func durationText(_ value: TimeInterval?) -> String {
    guard let value, value.isFinite, value >= 0 else { return "Time unavailable" }
    let seconds = Int(min(value, 315_360_000))
    if seconds >= 3600 { return "\(seconds / 3600) hr \((seconds % 3600) / 60) min" }
    return "\(seconds / 60) min \(seconds % 60) sec"
}
