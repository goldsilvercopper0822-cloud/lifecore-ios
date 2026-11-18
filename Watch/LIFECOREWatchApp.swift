import SwiftUI
import WatchConnectivity
import WidgetKit

@main
@MainActor
struct LIFECOREWatchApp: App {
    @StateObject private var connection = WatchConnection()
    @State private var confirming: WatchTask?
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        let connection = connection
        WindowGroup {
            NavigationStack {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    scheduleView(on: context.date)
                }
                .navigationTitle("LIFECORE")
                .task(id: scenePhase) {
                    if scenePhase == .active { connection.requestSync(silent: true) }
                }
                .confirmationDialog("完了条件を満たしましたか？", isPresented: Binding(
                    get: { confirming != nil }, set: { if !$0 { confirming = nil } }
                ), titleVisibility: .visible, presenting: confirming) { task in
                    Button("確認して完了") { connection.perform(.complete, task: task) }
                    Button("キャンセル", role: .cancel) {}
                } message: { task in
                    Text(task.criteria ?? "")
                }
            }
        }
        .backgroundTask(.watchConnectivity) { _ in
            await connection.applyBackgroundContext()
        }
    }

    private func scheduleView(on date: Date) -> some View {
        List {
            Section {
                Button("iPhoneと同期", systemImage: "arrow.triangle.2.circlepath") {
                    connection.requestSync()
                }
                .disabled(connection.sending)
                if connection.sending { ProgressView() }
                if let status = connection.status { Text(status).font(.caption2) }
            }
            if let snapshot = connection.snapshot {
                if let focus = snapshot.focus {
                    Section("ポモドーロ") {
                        VStack(alignment: .leading, spacing: 4) {
                            if let elapsed = focus.elapsed {
                                if let start = focus.runningSince {
                                    Text(start.addingTimeInterval(-Double(elapsed)), style: .timer)
                                } else {
                                    Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                                }
                            } else if let start = focus.runningSince, focus.remaining > 0 {
                                Text(timerInterval: start...start.addingTimeInterval(Double(focus.remaining)), countsDown: true)
                            } else {
                                Text(String(format: "%02d:%02d", focus.remaining / 60, focus.remaining % 60))
                            }
                            Text(focus.title).font(.caption).lineLimit(2).privacySensitive()
                        }
                        .font(.title2.monospacedDigit())
                    }
                }
                Section("今日の予定") {
                    let events = snapshot.today(on: date)
                    if !snapshot.hasCalendar(on: date) {
                        Text("iPhoneで予定を更新してください。")
                            .foregroundStyle(.secondary)
                    } else if events.isEmpty {
                        Text("今日の予定はありません。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(events) { event in
                            VStack(alignment: .leading) {
                                Text(event.timeLabel).font(.caption.monospacedDigit())
                                Text(event.title).privacySensitive()
                            }
                        }
                    }
                }
                Section("重要な端末タスク") {
                    if snapshot.tasks.isEmpty {
                        Text("未完了の重要タスクはありません。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.tasks) { task in
                            VStack(alignment: .leading) {
                                Text(task.title)
                                if let date = task.nextDate {
                                    let isDue = task.started || task.scheduled == nil
                                    Text("\(isDue ? "期限" : "開始") \(JapanTime.date(date)) \(JapanTime.clock(date))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if !task.started {
                                    Button("着手", systemImage: "play.fill") { connection.perform(.start, task: task) }
                                        .buttonStyle(.borderless)
                                        .disabled(connection.sending)
                                }
                                Button("完了", systemImage: "checkmark") {
                                    if task.criteria != nil { confirming = task }
                                    else { connection.perform(.complete, task: task) }
                                }
                                .buttonStyle(.borderless)
                                .disabled(connection.sending)
                            }
                            .privacySensitive()
                        }
                    }
                }
                Text("同期 \(JapanTime.date(snapshot.syncedAt)) \(JapanTime.clock(snapshot.syncedAt))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Label("iPhoneでLIFECOREを開いて同期してください。", systemImage: "iphone")
            }
        }
    }
}

@MainActor
private final class WatchConnection: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var snapshot = WatchSnapshot.read()
    @Published private(set) var sending = false
    @Published private(set) var status: String?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func perform(_ command: TaskCommand, task: WatchTask) {
        guard !sending else { return }
        guard WCSession.isSupported(), WCSession.default.isReachable,
              let data = try? JSONEncoder().encode(WatchTaskCommand(id: task.id, command: command, confirmedCriteria: task.criteria)) else {
            status = "iPhoneと接続してからやり直してください。"
            return
        }
        sending = true
        status = nil
        WCSession.default.sendMessageData(data, replyHandler: { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                self.sending = false
                if data.isEmpty {
                    self.status = "タスクを更新できませんでした。"
                } else {
                    self.receive(data)
                }
            }
        }, errorHandler: { [weak self] _ in
            Task { @MainActor in
                self?.sending = false
                self?.status = "iPhoneとの接続を確認してください。"
            }
        })
    }

    func requestSync(silent: Bool = false) {
        guard !sending else { return }
        guard WCSession.isSupported(), WCSession.default.isReachable else {
            if !silent { status = "iPhoneに接続してから、もう一度お試しください。" }
            return
        }
        sending = true
        status = nil
        WCSession.default.sendMessage([WatchSnapshot.requestKey: true], replyHandler: { [weak self] reply in
            let data = reply[WatchSnapshot.contextKey] as? Data
            Task { @MainActor in
                guard let self else { return }
                self.sending = false
                if let data, (try? JSONDecoder().decode(WatchSnapshot.self, from: data)) != nil {
                    self.receive(data)
                    if !silent { self.status = "iPhoneのデータを受信しました。" }
                } else if !silent {
                    self.status = "iPhoneからデータを受信できませんでした。"
                }
            }
        }, errorHandler: { [weak self] _ in
            Task { @MainActor in
                self?.sending = false
                if !silent { self?.status = "iPhoneとの接続を確認してください。" }
            }
        })
    }

    func applyBackgroundContext() async {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        for _ in 0..<20 {
            if session.activationState == .activated,
               let data = session.receivedApplicationContext[WatchSnapshot.contextKey] as? Data {
                receive(data)
            }
            if session.activationState == .activated && !session.hasContentPending { return }
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
        }
    }

    private func receive(_ data: Data) {
        guard let next = try? JSONDecoder().decode(WatchSnapshot.self, from: data),
              next.syncedAt > (snapshot?.syncedAt ?? .distantPast) else { return }
        let scheduleChanged = next.schedule != snapshot?.schedule ||
            next.calendarFetchedAt != snapshot?.calendarFetchedAt
        snapshot = next
        if WatchSnapshot.save(data), scheduleChanged {
            WidgetCenter.shared.reloadTimelines(ofKind: WatchSnapshot.widgetKind)
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        self.session(session, didReceiveApplicationContext: session.receivedApplicationContext)
        Task { @MainActor in self.requestSync(silent: true) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchSnapshot.contextKey] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}
