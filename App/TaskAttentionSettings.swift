import SwiftUI

struct TaskAttentionSettings: View {
    let taskID: Int

    private enum Mode: String, CaseIterable, Decodable {
        case off, normal, enhanced

        var label: String {
            switch self {
            case .off: "オフ"
            case .normal: "通常"
            case .enhanced: "強化"
            }
        }
    }

    private struct Configuration: Decodable {
        let revision: Int
        let mode: Mode
        let todayDay: String?
        let deliveryEnabled: Bool?
    }

    @State private var configuration: Configuration?
    @State private var mode: Mode = .off
    @State private var today = false
    @State private var busy = false
    @State private var error: String?

    private var day: String { TaskPlanning.dayString(.now) }

    var body: some View {
        Section {
            if let configuration {
                Picker("通知の種類", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("今日やる", isOn: $today)
                Button("設定を保存") { Task { await save(configuration) } }
                    .disabled(busy || (mode == configuration.mode && today == (configuration.todayDay == day)))
                if configuration.deliveryEnabled != true {
                    Text("通知は配信準備中です。アラーム未設定。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if busy { ProgressView() }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("設定を再確認") { Task { await load() } }.disabled(busy)
            }
        } header: {
            Text("タスクの通知")
        }
        .task { await load() }
    }

    private var path: String { "/api/tasks/\(taskID)/attention" }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let current: Configuration = try await ServerTasks.send(path: path)
            configuration = current
            mode = current.mode
            today = current.todayDay == day
            error = nil
        } catch {
            self.error = "タスクの通知設定を確認できませんでした。"
        }
    }

    private func save(_ original: Configuration) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let selectedDay = today ? day : original.todayDay == day ? nil : original.todayDay
        let body: [String: Any] = ["request_id": UUID().uuidString,
                                    "expected_revision": original.revision, "mode": mode.rawValue,
                                    "today_day": selectedDay.map { $0 as Any } ?? NSNull()]
        do {
            let current: Configuration = try await ServerTasks.send(path: path, method: "PATCH",
                body: JSONSerialization.data(withJSONObject: body))
            configuration = current
            mode = current.mode
            today = current.todayDay == day
            error = nil
        } catch {
            configuration = nil
            self.error = "保存結果を確認できませんでした。設定を再確認してください。"
        }
    }
}
