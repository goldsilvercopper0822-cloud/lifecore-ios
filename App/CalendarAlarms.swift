import SwiftUI
import AlarmKit
import UserNotifications
import CryptoKit

struct EventAlarmRule: Codable, Equatable {
    var before: Bool?
    var at: Bool?
    var prepare: Bool?
    var onsite = false
    var travel: Int?

    static func defaults(_ title: String, _ location: String) -> EventAlarmRule {
        let t = title.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "ja_JP")).lowercased()
        let p = location.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        let meeting = has(t, "会議|打[ち合]*合[わ]?せ|打合|ミーティング|ミートアップ|面談|商談|定例|mtg|meeting|zoom|google\\s*meet|1on1")
        let online = has(t+" "+p, "オンライン|リモート|在宅|zoom|google\\s*meet|teams|web会議|webex|電話|ビデオ通話|https?://|online|自宅|meet\\.google\\.com")
        let onsite = !p.isEmpty && !online && !has(p, "^(家|未定|未設定|なし|home|tbd)$")
        let visit = !online && (onsite || has(t, "外出|訪問|現地|対面|来店|通院|歯医者|美容院|サロン|出張|集合|会食|出社|登校|駅で|学校"))
            && !has(t, "予約を?(取る|する)|予約確認|キャンセル|中止")
        return .init(before: meeting, at: meeting, prepare: visit, onsite: onsite)
    }

    func alerts(key: String, title: String, start: Date, location: String, now: Date) -> [CalendarSignal] {
        let d = Self.defaults(title, onsite && location.isEmpty ? "対面" : location)
        let options: [(String, Bool, Int, String)] = [
            ("before", before ?? d.before ?? false, 5, "5分前"),
            ("at", at ?? d.at ?? false, 0, "開始"),
            ("prepare", prepare ?? d.prepare ?? false, 60 + (travel ?? 0), "外出準備")
        ]
        return options.compactMap { kind, enabled, minutes, label in
            let date = start.addingTimeInterval(-Double(minutes) * 60)
            guard enabled, date > now else { return nil }
            return CalendarSignal(key: key+"|"+kind, date: date, title: title+" ｜ "+label)
        }
    }
}

struct CalendarSignal {
    let key: String
    let date: Date
    let title: String
    var signature: String { SHA256.hash(data: Data(title.utf8)).map { String(format: "%02x", $0) }.joined() }
}

struct AlarmPicker: View {
    let title: String
    let place: String
    @Binding var values: EventAlarmRule
    var minutes: Int? = nil
    private func flag(_ path: WritableKeyPath<EventAlarmRule, Bool?>) -> Binding<Bool> {
        Binding(get: {
            let d = EventAlarmRule.defaults(title, values.onsite && place.isEmpty ? "対面" : place)
            return values[keyPath: path] ?? d[keyPath: path] ?? false
        }, set: { values[keyPath: path] = $0 })
    }
    var body: some View {
        Section("LIFECOREアラーム") {
            Toggle("会議の5分前", isOn: flag(\.before))
            Toggle("会議の開始時刻", isOn: flag(\.at))
            Toggle("外出準備（予定の1時間前）", isOn: flag(\.prepare))
            if flag(\.prepare).wrappedValue, let m = minutes ?? values.travel, m > 0 {
                Toggle("移動時間も引く（さらに\(m)分前）", isOn: Binding(
                    get: { values.travel != nil }, set: { values.travel = $0 ? m : nil }))
            }
            Text("予定名と場所で自動選択。過ぎた時刻は鳴りません。").font(.caption)
            if #unavailable(iOS 26.0) { Text("この端末では通知音でお知らせします。").font(.caption) }
        }
    }
}

@available(iOS 26.0, *)
private struct CalendarAlarmMetadata: AlarmMetadata {}

@MainActor
final class CalendarAlarmSync: ObservableObject {
    static let shared = CalendarAlarmSync()
    static let path = "/api/day-planner/event-alarms"
    struct Feed: Decodable {
        struct Fixed: Decodable { let id, title, start: String }
        let revision: Int
        let rules: [String:EventAlarmRule]
        let events: [Fixed]
    }
    @Published var warning: String?
    private var running = false
    private var again = false
    private var googleFetched: Date?
    private var googleItems: [ScheduleItem]?
    private struct Entry: Codable { let id: UUID; let date: Date; let signature: String; let native: Bool }
    private let storage = "calendar.alarm.ids.v1"
    private var saved: [String:Entry] = [:]
    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: storage) }
    }
    static func read() async throws -> Feed { try await ServerTasks.send(path: path) }
    static func write(key: String, rule: EventAlarmRule, revision: Int) async throws {
        struct Edit: Encodable {
            let request_id = UUID()
            let expected_revision: Int
            let event_key: String
            let alarms: EventAlarmRule
        }
        struct Receipt: Decodable { let saved: Bool }
        let edit = Edit(expected_revision: revision, event_key: key, alarms: rule)
        let result: Receipt = try await ServerTasks.send(path: path, method: "POST", body: JSONEncoder().encode(edit))
        guard result.saved else { throw ServerTasks.Failure.invalidResponse }
        await shared.refresh(force: true)
    }
    func refresh(force: Bool = false) async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" { return }
        #endif
        if force { googleFetched = nil }
        if running { again = true; return }
        running = true
        defer { running = false }
        repeat {
            again = false
            do {
                let feed = try await Self.read()
                let now = Date()
                var signals = try feed.events.flatMap { e -> [CalendarSignal] in
                    guard let date = CalendarConnection.Boundary(date: nil, dateTime: e.start).parsed()
                    else { throw ServerTasks.Failure.invalidResponse }
                    let key = "planner-" + e.id
                    return (feed.rules[key] ?? .init()).alerts(key: key, title: e.title, start: date, location: "", now: now)
                }
                // Reconcile fixed appointments even if Google is unavailable.
                var failures = await reconcile(signals, google: false)
                if googleFetched == nil || now.timeIntervalSince(googleFetched ?? .distantPast) >= 300 {
                    do {
                        let items = try await CalendarConnection.fetchAll(in: DateInterval(start: now, duration: 14*86400), includeLocations: true, forAlarms: true)
                        googleItems = items
                        if !again { googleFetched = now }
                    } catch CalendarConnection.Failure.googleReconnect {
                        googleItems = nil
                        googleFetched = now
                        if saved.keys.contains(where: { $0.hasPrefix("google:") }) { failures += 1 }
                    } catch { googleItems = nil; failures += 1 }
                }
                if let items = googleItems {
                    signals = items.filter { !$0.allDay }.flatMap { e -> [CalendarSignal] in
                        let rule = feed.rules[e.journeyKey] ?? e.alarmSeries.flatMap { feed.rules[$0] } ?? .init()
                        return rule.alerts(key: e.journeyKey, title: e.title, start: e.start, location: e.travelLocation ?? "", now: now)
                    }
                    failures += await reconcile(signals, google: true)
                }
                warning = failures > 0 ? "アラーム未設定または変更未確認。端末の許可とカレンダー接続を確認してください。" : nil
            } catch { warning = "アラームの同期ができません。前回の設定が残る場合があります。" }
        } while again && !Task.isCancelled
    }

    private func reconcile(_ signals: [CalendarSignal], google: Bool) async -> Int {
        let center = UNUserNotificationCenter.current()
        if let data = UserDefaults.standard.data(forKey: storage) {
            guard let map = try? JSONDecoder().decode([String:Entry].self, from: data) else { return 1 }
            saved = map
        }
        let desired = Dictionary(signals.map { ($0.key,$0) }, uniquingKeysWith: { a,_ in a })
        var failures = 0
        let native: Bool
        var active = Set<UUID>()
        if #available(iOS 26.0, *) {
            native = true
            do {
                if !desired.isEmpty, try await AlarmManager.shared.requestAuthorization() != .authorized { return 1 }
                if desired.isEmpty && !saved.values.contains(where: { $0.native }) { return 0 }
                active = Set(try AlarmManager.shared.alarms.map(\.id))
            } catch { return 1 }
        } else {
            native = false
            if !desired.isEmpty {
                do { guard try await center.requestAuthorization(options: [.alert,.sound]) else { return 1 } }
                catch { return 1 }
            }
            let pending = await center.pendingNotificationRequests()
            active = Set(pending.compactMap { UUID(uuidString: $0.identifier) })
        }
        for (key,old) in saved where key.hasPrefix("google:") == google {
            if old.date <= Date() { saved[key] = nil; continue }
            if let signal = desired[key], old.date == signal.date, old.signature == signal.signature,
               native == old.native && active.contains(old.id) { continue }
            if old.native {
                if #available(iOS 26.0, *), active.contains(old.id) {
                    do { try AlarmManager.shared.cancel(id: old.id) }
                    catch { failures += 1; continue }
                }
            } else { center.removePendingNotificationRequests(withIdentifiers: [old.id.uuidString]) }
            saved[key] = nil
        }
        persist()
        for signal in desired.values.sorted(by: { $0.date < $1.date }) where saved[signal.key] == nil && signal.date > Date() {
            let id = UUID()
            saved[signal.key] = Entry(id: id, date: signal.date, signature: signal.signature, native: native)
            persist()
            do {
                if #available(iOS 26.0, *) {
                    let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: signal.title),
                        stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.circle"))
                    let attributes = AlarmAttributes<CalendarAlarmMetadata>(presentation: AlarmPresentation(alert: alert), tintColor: .blue)
                    _ = try await AlarmManager.shared.schedule(id: id, configuration: .alarm(schedule: .fixed(signal.date), attributes: attributes))
                } else {
                    let content = UNMutableNotificationContent()
                    content.title = signal.title
                    content.sound = .default
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1,signal.date.timeIntervalSinceNow), repeats: false)
                    try await center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: trigger))
                }
            } catch { failures += 1 }
        }
        return failures
    }
}

struct SavedCalendarAlarms: View {
    let event: ScheduleItem
    @State private var rule = EventAlarmRule()
    @State private var revision: Int?
    @State private var busy = false
    @State private var message = ""
    @ObservedObject private var routes = CalendarJourneyStore.shared
    var body: some View {
        Group {
            if let revision {
                AlarmPicker(title: event.title, place: event.travelLocation ?? "", values: $rule,
                    minutes: routes.state.legs["[\"" + event.journeyKey + "\",true]"]?.minutes)
                    .disabled(busy)
                Button("アラームを保存") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await CalendarAlarmSync.write(key: event.journeyKey, rule: rule, revision: revision)
                            self.revision = nil
                            await load()
                            message = CalendarAlarmSync.shared.warning ?? "アラーム設定を保存しました。"
                        } catch { message = "保存を確認できません。予定を開き直してください。" }
                    }
                }.disabled(busy)
            }
            if !message.isEmpty { Text(message).font(.caption) }
        }.task(id: event.journeyKey) { await load() }
    }
    private func load() async {
        do {
            let response = try await CalendarAlarmSync.read()
            rule = response.rules[event.journeyKey] ?? event.alarmSeries.flatMap { response.rules[$0] } ?? .init()
            revision = response.revision
        } catch { message = "アラームを取得できません。" }
    }
}
