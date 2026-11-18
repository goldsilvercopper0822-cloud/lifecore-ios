import AlarmKit
import SwiftUI

@available(iOS 26.0, *)
struct TaskAlarmSection: View {
    let title: String
    @AppStorage private var alarmID: String
    @State private var date = Date.now.addingTimeInterval(300)
    @State private var scheduledDate: Date?
    @State private var busy = false
    @State private var error: String?

    init(taskKey: String, title: String) {
        self.title = title
        _alarmID = AppStorage(wrappedValue: "", "taskAlarm.\(taskKey)")
    }

    var body: some View {
        Section {
            if let scheduledDate {
                LabeledContent("設定済み", value: JapanTime.date(scheduledDate) + " " + JapanTime.clock(scheduledDate))
                Button("アラームを解除", role: .destructive) { cancel() }
                    .disabled(busy)
            } else {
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
        .task { refresh() }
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
                stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.circle")
            )
            let attributes = AlarmAttributes<TaskAlarmMetadata>(
                presentation: AlarmPresentation(alert: alert), tintColor: .blue
            )
            let id = UUID()
            let alarm = try await AlarmManager.shared.schedule(
                id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes)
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
}

@available(iOS 26.0, *)
private struct TaskAlarmMetadata: AlarmMetadata {}
