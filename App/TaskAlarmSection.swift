import AlarmKit
import AppIntents
import SwiftUI

@available(iOS 26.0, *)
struct TaskAlarmSection: View {
    let title: String
    let start: Date?
    let completed: Bool
    let taskKey: String
    let startKnown: Bool
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage private var followsStart: Bool
    @AppStorage private var alarmID: String
    @State private var date = Date.now.addingTimeInterval(300)
    @State private var scheduledDate: Date?
    @State private var busy = false
    @State private var error: String?

    init(taskKey: String, title: String, start: Date? = nil, completed: Bool = false, startKnown: Bool = true) {
        self.title = title
        self.taskKey = taskKey
        self.start = start
        self.completed = completed
        self.startKnown = startKnown
        _followsStart = AppStorage(wrappedValue: false, "taskAlarmFollowsStart.\(taskKey)")
        _alarmID = AppStorage(wrappedValue: "", "taskAlarm.\(taskKey)")
    }

    var body: some View {
        Section {
            if let start, start > .now, !completed {
                Toggle("開始時刻にアラームを鳴らす", isOn: $followsStart)
                    .disabled(busy)
            }
            if let scheduledDate {
                LabeledContent("設定済み", value: JapanTime.date(scheduledDate) + " " + JapanTime.clock(scheduledDate))
                Button("アラームを解除", role: .destructive) {
                    cancel()
                    if alarmID.isEmpty { followsStart = false }
                }
                    .disabled(busy)
            } else if !completed {
                DatePicker("鳴らす日時", selection: $date, in: Date.now...)
                Button("アラームを設定", systemImage: "alarm") {
                    busy = true
                    Task { await schedule() }
                }
                .disabled(busy)
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.secondary) }
        } header: {
            Text("アラーム")
        } footer: {
            Text("この端末で鳴ります。タスクの期限とは別に設定します。")
        }
        .environment(\.timeZone, JapanTime.zone)
        .task(id: StartState(date: start, known: startKnown)) { await syncStart() }
        .task {
            for await _ in AlarmManager.shared.alarmUpdates {
                if !busy { refresh() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await syncStart() } }
        }
        .onChange(of: completed) { _, _ in Task { await syncStart() } }
        .onChange(of: followsStart) { _, enabled in
            if enabled { Task { await syncStart() } }
            else if scheduledDate == start { cancel() }
        }
    }

    private struct StartState: Equatable {
        let date: Date?
        let known: Bool
    }

    private func syncStart() async {
        guard !busy else { return }
        refresh()
        if completed || (startKnown && followsStart && start == nil) {
            cancel()
            if alarmID.isEmpty { followsStart = false }
            return
        }
        guard followsStart, let start, start > .now, start != scheduledDate else { return }
        cancel()
        guard alarmID.isEmpty else { return }
        date = start
        busy = true
        await schedule()
        if alarmID.isEmpty { followsStart = false }
    }

    private func refresh() {
        guard let id = UUID(uuidString: alarmID) else { return }
        do {
            let alarms = try AlarmManager.shared.alarms
            if let alarm = alarms.first(where: { $0.id == id }), case .fixed(let time)? = alarm.schedule {
                scheduledDate = time
            } else {
                scheduledDate = nil
                alarmID = ""
            }
        } catch {
            self.error = "アラームの状態を確認できませんでした。"
        }
    }

    private func schedule() async {
        defer { busy = false }
        error = nil
        do {
            guard try await AlarmManager.shared.requestAuthorization() == .authorized else {
                error = "端末の設定でLIFECOREのアラームを許可してください。"
                return
            }
            guard date > .now else {
                error = "現在より後の日時を選んでください。"
                return
            }
            refresh()
            guard alarmID.isEmpty else { return }
            let alert = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: title),
                stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.circle"),
                secondaryButton: AlarmButton(text: "タスクを開く", textColor: .white, systemImageName: "arrow.up.right"),
                secondaryButtonBehavior: .custom
            )
            let attributes = AlarmAttributes<TaskAlarmMetadata>(
                presentation: AlarmPresentation(alert: alert), tintColor: .blue
            )
            let id = UUID()
            let alarm = try await AlarmManager.shared.schedule(
                id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes,
                                              secondaryIntent: OpenAlarmTask(taskKey: taskKey))
            )
            alarmID = alarm.id.uuidString
            scheduledDate = date
        } catch {
            self.error = "アラームを設定できませんでした。"
        }
    }

    private func cancel() {
        guard let id = UUID(uuidString: alarmID) else { return }
        error = nil
        do {
            try AlarmManager.shared.cancel(id: id)
            alarmID = ""
            scheduledDate = nil
        } catch {
            self.error = "アラームを解除できませんでした。"
            refresh()
        }
    }

    @MainActor
    static func cancelAfterCompletion(taskKey: String) {
        let defaults = UserDefaults.standard
        let alarmKey = "taskAlarm.\(taskKey)"
        if let id = defaults.string(forKey: alarmKey).flatMap(UUID.init(uuidString:)) {
            do {
                if try AlarmManager.shared.alarms.contains(where: { $0.id == id }) {
                    try AlarmManager.shared.cancel(id: id)
                }
            } catch {
                return
            }
        }
        defaults.removeObject(forKey: alarmKey)
        defaults.removeObject(forKey: "taskAlarmFollowsStart.\(taskKey)")
    }
}

@available(iOS 26.0, *)
private struct TaskAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
struct OpenAlarmTask: LiveActivityIntent {
    static let title: LocalizedStringResource = "LIFECOREのタスクを開く"
    static let openAppWhenRun = true

    @Parameter(title: "タスク") var taskKey: String

    init() {}
    init(taskKey: String) { self.taskKey = taskKey }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationRouter.sharedRoute.alarmTaskKey = taskKey
        }
        return .result()
    }
}
