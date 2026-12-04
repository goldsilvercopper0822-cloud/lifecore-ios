
import SwiftUI

struct CalendarEventNameEditor: View {
    let item: ScheduleItem
    let didSave: () async -> Void

    @State private var draft = ""
    @State private var editing = false
    @State private var saving = false
    @State private var error: String?

    private var title: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func canRename(_ item: ScheduleItem) -> Bool {
        guard item.linkedTaskID == nil, item.isDeadline != true else { return false }
        if item.fixedPlannerTitleEdit != nil { return item.plannerEventId != nil }
        return item.googleCalendar?.isEmpty == false && item.googleETag?.isEmpty == false
    }

    var body: some View {
        Button {
            draft = item.title
            error = nil
            editing = true
        } label: {
            HStack {
                Text(item.title).font(.headline).foregroundStyle(.primary)
                Spacer()
                if saving { ProgressView() }
                else { Image(systemName: "pencil").foregroundStyle(.secondary) }
            }
        }
        .disabled(saving)
        .accessibilityHint("予定名を変更")
        .accessibilityIdentifier("calendar-event-name-edit")
        .alert("予定名を変更", isPresented: $editing) {
            TextField("予定名", text: $draft)
            Button("保存") { Task { await save() } }
                .disabled(title.isEmpty || title.count > 200 || title == item.title)
            Button("キャンセル", role: .cancel) {}
        }
        if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
    }

    private func save() async {
        let name = title
        guard !saving, !name.isEmpty, name.count <= 200, name != item.title else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            try await Self.rename(item, to: name)
            await didSave()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func rename(_ item: ScheduleItem, to name: String) async throws {
        if let edit = item.fixedPlannerTitleEdit, let id = item.plannerEventId {
            struct Input: Encodable {
                let request_id = UUID()
                let expected_revision: Int
                let source_hash: String
                let block_id: String
                let title: String
                let acknowledged = true
            }
            struct Receipt: Decodable { let blockId: String; let title: String }
            let body = Input(expected_revision: edit.revision, source_hash: edit.sourceHash, block_id: id, title: name)
            let result: Receipt = try await ServerTasks.send(path: "/api/day-planner/fixed/title", method: "PATCH",
                                                             body: JSONEncoder().encode(body))
            guard result.blockId == id, result.title == name else { throw ServerTasks.Failure.invalidResponse }
        } else if let calendar = item.googleCalendar, let etag = item.googleETag {
            struct Input: Encodable { let etag: String; let summary: String }
            struct Receipt: Decodable { let id: String; let summary: String }
            let id = item.googleEventId ?? item.id
            let result: Receipt = try await ServerTasks.send(path: "/api/calendar-app/event-title", method: "PATCH",
                query: [.init(name: "calendar", value: calendar), .init(name: "identifier", value: id)],
                body: JSONEncoder().encode(Input(etag: etag, summary: name)))
            guard result.id == id, result.summary == name else { throw ServerTasks.Failure.invalidResponse }
        } else {
            throw ServerTasks.Failure.invalidResponse
        }
    }
}
