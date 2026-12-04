import SwiftUI

struct CalendarTaskNameEditor: View {
    let taskID: Int
    let title: String
    let important: Bool
    var completed = false
    let didSave: () -> Void

    @State private var snapshot: SavedTaskEditor.Snapshot?
    @State private var savedTitle: String?
    @State private var draft = ""
    @State private var editing = false
    @State private var busy = false
    @State private var error: String?

    private var path: String { "/api/tasks/\(taskID)/editor" }

    var body: some View {
        Button {
            Task { await begin() }
        } label: {
            HStack {
                ImportantTaskTitle(title: savedTitle ?? title, important: important, completed: completed).font(.headline)
                Spacer()
                if busy { ProgressView() }
                else { Image(systemName: "pencil").foregroundStyle(.secondary) }
            }
        }
        .disabled(busy)
        .accessibilityHint("タスク名を変更")
        .alert("タスク名を変更", isPresented: $editing) {
            TextField("タスク名", text: $draft)
            Button("保存") { Task { await save() } }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          draft.trimmingCharacters(in: .whitespacesAndNewlines).count > 500 ||
                          draft.trimmingCharacters(in: .whitespacesAndNewlines) == snapshot?.task.title)
            Button("キャンセル", role: .cancel) {}
        }
        if let error {
            Text(error).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func begin() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            let current: SavedTaskEditor.Snapshot = try await ServerTasks.send(path: path)
            guard current.task.id == taskID, current.task.approved,
                  current.restoreValidationOnly != true else {
                error = "このタスクは編集できません。"
                return
            }
            snapshot = current
            draft = current.task.title
            editing = true
        } catch {
            self.error = "タスクを取得できませんでした。\(error.localizedDescription)"
        }
    }

    private func save() async {
        guard let snapshot, !busy else { return }
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 500, name != snapshot.task.title else { return }
        busy = true
        defer { busy = false }
        let task = snapshot.task
        var body: [String: Any] = [
            "request_id": UUID().uuidString, "expected_signature": snapshot.signature,
            "title": name, "description": snapshot.description, "state": task.effectiveWorkState,
            "priority": snapshot.plan.priority, "category": snapshot.plan.category,
            "project": snapshot.plan.project, "deadline": ["mode": "keep"]
        ]
        body["owner"] = task.owner
        body["waiting_reason"] = task.waitingReason
        body["waiting_for"] = task.waitingFor
        body["waiting_for_profile_id"] = task.waitingForProfileId
        body["follow_up_date"] = task.followUpDate
        body["hold_reason"] = task.holdReason
        body["review_date"] = task.reviewDate
        body["estimated_minutes"] = snapshot.plan.estimatedMinutes
        do {
            struct Receipt: Decodable { let id: Int }
            let result: Receipt = try await ServerTasks.send(path: path, method: "PATCH",
                body: JSONSerialization.data(withJSONObject: body))
            guard result.id == taskID else { throw ServerTasks.Failure.invalidResponse }
            savedTitle = name
            didSave()
        } catch {
            self.error = "タスク名の保存を確認できませんでした。\(error.localizedDescription)"
        }
    }
}
