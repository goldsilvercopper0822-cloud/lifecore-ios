import SwiftUI

struct GoogleCalendarMove: View {
    let item: ScheduleItem
    let didSave: (Date) -> Void

    @State private var start: Date
    @State private var end: Date
    @State private var saving = false
    @State private var error: String?

    init(item: ScheduleItem, start: Date, didSave: @escaping (Date) -> Void) {
        self.item = item
        self.didSave = didSave
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(item.end.timeIntervalSince(item.start)))
    }

    static func canOffer(_ item: ScheduleItem, now: Date = .now) -> Bool {
        guard !item.allDay, item.end > item.start else { return false }
        if let edit = item.fixedPlannerEdit {
            guard item.plannerEventId?.isEmpty == false else { return false }
            if edit.pastTimeCorrection == true { return item.end <= now }
            return item.start > now
        }
        return item.googleCalendar?.isEmpty == false && item.googleETag?.isEmpty == false
    }

    static func validFixedRange(start: Date, end: Date, allowsPast: Bool, now: Date = .now) -> Bool {
        (allowsPast || start > now) && end > start && end.timeIntervalSince(start) <= 14 * 86_400
    }

    var body: some View {
        Form {
            Text(item.title).font(.headline)
            Section {
                DatePicker("開始", selection: Binding(get: { start }, set: { value in
                    end = value.addingTimeInterval(end.timeIntervalSince(start))
                    start = value
                }))
                DatePicker("終了", selection: $end)
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            Button(saving ? "保存中" : "変更を保存") { Task { await save() } }
                .disabled(saving || !validRange || (start == item.start && end == item.end))
        }
        .navigationTitle("予定を移動")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving)
    }

    private var validRange: Bool {
        guard let edit = item.fixedPlannerEdit else { return end > start }
        return Self.validFixedRange(start: start, end: end, allowsPast: edit.pastTimeCorrection == true)
    }

    private struct Payload: Encodable {
        struct Moment: Encodable { let dateTime: String }
        let etag: String
        let start: Moment
        let end: Moment
    }

    private struct Receipt: Decodable { let id: String }

    private struct FixedMove: Encodable {
        let request_id = UUID()
        let expected_revision: Int
        let source_hash: String
        let block_id: String
        let start: String
        let end: String
        let locked = true
        let acknowledged = true
    }

    private struct FixedReceipt: Decodable {
        let saved: Bool
        let blockId: String
    }

    private static func moveFixed(id: String,
                                  edit: ScheduleItem.FixedPlannerEdit, to start: Date, end: Date) async throws {
        let past = edit.pastTimeCorrection == true
        guard validFixedRange(start: start, end: end, allowsPast: past) else {
            throw TaskPlanning.PlanningFailure.invalidTimes
        }
        let formatter = ISO8601DateFormatter()
        let payload = FixedMove(expected_revision: edit.revision, source_hash: edit.sourceHash,
                                block_id: id, start: formatter.string(from: start),
                                end: formatter.string(from: end))
        let receipt: FixedReceipt = try await ServerTasks.send(
            path: past ? "/api/day-planner/fixed/time" : "/api/day-planner/block",
            method: "PATCH", body: JSONEncoder().encode(payload)
        )
        guard receipt.saved, receipt.blockId == id else { throw ServerTasks.Failure.invalidResponse }
    }

    private func save() async {
        guard !saving, validRange else { return }
        saving = true
        error = nil
        let target = start
        defer { saving = false }
        do {
            try await Self.move(item, to: target, ending: end)
            didSave(target)
        } catch let failure as ServerTasks.Failure {
            if case .http(403) = failure {
                error = "このGoogleカレンダーの予定を変更する権限がありません。"
            } else {
                error = failure.localizedDescription
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    static func move(_ item: ScheduleItem, to start: Date, ending: Date? = nil) async throws {
        let end = ending ?? start.addingTimeInterval(item.end.timeIntervalSince(item.start))
        if let edit = item.fixedPlannerEdit, let id = item.plannerEventId, canOffer(item) {
            try await moveFixed(id: id, edit: edit, to: start, end: end)
            return
        }
        guard canOffer(item), let calendar = item.googleCalendar, let etag = item.googleETag else {
            throw ServerTasks.Failure.invalidResponse
        }
        let eventId = item.googleEventId ?? item.id
        let formatter = ISO8601DateFormatter()
        let payload = Payload(etag: etag, start: .init(dateTime: formatter.string(from: start)),
                              end: .init(dateTime: formatter.string(from: end)))
        let receipt: Receipt = try await ServerTasks.send(
            path: "/api/calendar-app/events", method: "PATCH",
            query: [.init(name: "calendar", value: calendar), .init(name: "identifier", value: eventId)],
            body: JSONEncoder().encode(payload)
        )
        guard receipt.id == eventId else { throw ServerTasks.Failure.invalidResponse }
    }
}
