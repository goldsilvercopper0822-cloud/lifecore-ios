import SwiftUI

struct GoogleCalendarMove: View {
    let item: ScheduleItem
    let didSave: (Date) -> Void

    @State private var start: Date
    @State private var saving = false
    @State private var error: String?

    init(item: ScheduleItem, start: Date, didSave: @escaping (Date) -> Void) {
        self.item = item
        self.didSave = didSave
        _start = State(initialValue: start)
    }

    static func canOffer(_ item: ScheduleItem) -> Bool {
        !item.allDay && item.end > item.start && item.googleCalendar?.isEmpty == false
            && item.googleETag?.isEmpty == false
    }

    private var end: Date { start.addingTimeInterval(item.end.timeIntervalSince(item.start)) }

    var body: some View {
        Form {
            Text(item.title).font(.headline)
            Section {
                DatePicker("開始", selection: $start)
                DatePicker("終了", selection: Binding(get: { end }, set: {
                    start = $0.addingTimeInterval(-item.end.timeIntervalSince(item.start))
                }))
            } footer: {
                Text("Googleカレンダーの予定を、元の所要時間のまま移動します。")
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            Button(saving ? "保存中" : "変更を保存") { Task { await save() } }
                .disabled(saving || start == item.start)
        }
        .navigationTitle("予定を移動")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving)
    }

    private struct Payload: Encodable {
        struct Moment: Encodable { let dateTime: String }
        let etag: String
        let start: Moment
        let end: Moment
    }

    private struct Receipt: Decodable { let id: String }

    private func save() async {
        guard !saving else { return }
        saving = true
        error = nil
        let target = start
        defer { saving = false }
        do {
            try await Self.move(item, to: target)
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

    static func move(_ item: ScheduleItem, to start: Date) async throws {
        guard canOffer(item), let calendar = item.googleCalendar, let etag = item.googleETag else {
            throw ServerTasks.Failure.invalidResponse
        }
        let eventId = item.googleEventId ?? item.id
        let end = start.addingTimeInterval(item.end.timeIntervalSince(item.start))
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
