import SwiftUI

struct ServerTaskFocusSection: View {
    let task: ServerTask
    let didStart: () async -> Void
    @AppStorage("serverFocusTaskID") private var focusID = 0
    @AppStorage("serverFocusEnd") private var focusEnd = 0.0
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let end = Date(timeIntervalSince1970: focusEnd)
                if focusID == task.id, end > context.date {
                    LabeledContent("作業タイマー") {
                        Text(timerInterval: context.date...end, countsDown: true).monospacedDigit()
                    }
                } else {
                    Button("着手する（25分）", systemImage: "play.fill") {
                        busy = true
                        Task { await start() }
                    }
                    .disabled(busy)
                }
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.secondary) }
        }
        .id(task.id)
    }

    private func start() async {
        defer { busy = false }
        error = nil
        do {
            let current: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(task.id)")
            guard current.id == task.id, !current.completed, let revision = current.workRevision else {
                throw TaskPlanning.PlanningFailure.taskUpdated
            }
            if current.workState != .inProgress {
                try await TaskPlanning.changeState(task.id, update: .init(
                    expectedRevision: revision, state: ServerWorkState.inProgress.rawValue,
                    waitingReason: nil, waitingFor: nil, followUpDate: nil, holdReason: nil, reviewDate: nil
                ))
            }
            focusID = task.id
            focusEnd = Date.now.addingTimeInterval(25 * 60).timeIntervalSince1970
            await didStart()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
