import SwiftUI

struct ServerTaskFocusSection: View {
    let task: ServerTask
    let didStart: () async -> Void
    @ObservedObject private var model = AppModel.shared
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let timer = model.sharedTimer, timer.taskId == task.id,
                   ["running", "paused", "break"].contains(timer.status) {
                    let extra = timer.status == "running"
                        ? max(0, Int(context.date.timeIntervalSince(model.sharedTimerObservedAt))) : 0
                    FocusReadout(title: task.title, elapsed: timer.workSeconds + extra)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        FocusReadout(title: task.title, elapsed: 0)
                        Button {
                            busy = true
                            Task { await start() }
                        } label: {
                            HStack(alignment: .center, spacing: 7) {
                                Image(systemName: "play.fill")
                                Text("着手する")
                            }
                            .frame(minHeight: 28)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                    }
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
            let timer = try await HomeData.startExplicit(taskID: task.id, title: task.title)
            AppModel.shared.updateWatchFocus(timer)
            NotificationCenter.default.post(name: .init("LIFECOREFocusTimerChanged"), object: nil)
            await didStart()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
