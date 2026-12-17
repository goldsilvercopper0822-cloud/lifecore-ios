import Foundation
import JavaScriptCore
import SwiftUI

/// Only the calendar reads this device-private file. Tasks, widgets and Google
/// never receive the projected journeys, home or local venue overrides.
@MainActor
final class CalendarJourneyStore: ObservableObject {
    static let shared = CalendarJourneyStore()
    struct Leg: Decodable {
        let key, id, title, signature: String
        let before, eligible, auto, failed: Bool
        let start, end: Double
        let request: Query?
        struct Query: Decodable {
            let start, goal: String
            let at: Double
            let before: Bool
        }
        var block: ScheduleItem {
            ScheduleItem(id: "journey:" + key, title: title, start: Date(timeIntervalSince1970: start / 1000),
                         end: Date(timeIntervalSince1970: end / 1000), allDay: false)
        }
    }
    struct Record: Codable {
        let signature: String
        var minutes: Int?
        var failed: Bool
    }
    struct State: Codable {
        var origin = ""
        var enabled = false
        var venues: [String:String] = [:]
        var legs: [String:Record] = [:]
    }
    @Published private(set) var state = State()
    @Published private(set) var legs: [Leg] = []
    @Published private(set) var message: String?
    @Published private(set) var busy = Set<String>()
    private var events: [ScheduleItem] = []
    private var pausedUntil = Date.distantPast
    private var running = false
    private var settingsRevision = 0
    private var manual: [String] = []
    private let js = JSContext()
    private var file: URL?
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.urlCredentialStorage = nil
        cfg.timeoutIntervalForResource = 32
        return URLSession(configuration: cfg, delegate: CalendarConnection.NoRedirect(), delegateQueue: nil)
    }()

    private init() {
        do {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
            let url = root.appendingPathComponent("calendar-visits-v1.json")
            if FileManager.default.fileExists(atPath: url.path) {
                state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            }
            guard let source = Bundle.main.url(forResource: "CalendarRouteEngine", withExtension: "js"),
                  let js else { throw Failure.unavailable }
            js.evaluateScript(try String(contentsOf: source, encoding: .utf8))
            js.evaluateScript("function visitJSON(rows,state){return JSON.stringify(RouteKit.project(rows,JSON.parse(state)))}")
            guard js.exception == nil, js.objectForKeyedSubscript("RouteKit")?.isObject == true
                else { throw Failure.unavailable }
            file = url
        } catch {
            message = "移動時間の保存先か経路計算を確認できません。自動検索は停止しています。"
        }
    }

    enum Failure: Error { case unavailable }
    @discardableResult private func persist(_ next: State) -> Bool {
        guard let file else { return false }
        do {
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
            state = next
            return true
        } catch {
            message = "移動時間をこの端末に保存できません。"
            return false
        }
    }

    func configure(origin: String, enabled: Bool) -> Bool {
        let value = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        if enabled && js?.objectForKeyedSubscript("RouteKit")?.invokeMethod("valid", withArguments: [value])?.toBool() != true {
            message = "駅名、番地までの住所、または緯度,経度を入力してください。"
            return false
        }
        var next = state
        next.origin = value
        next.enabled = enabled
        guard persist(next) else { return false }
        settingsRevision += 1
        manual.removeAll()
        message = nil
        update(events)
        return true
    }

    func remember(id: String, venue: String) {
        let value = venue.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = state
        next.venues[id] = value.isEmpty ? nil : value
        guard persist(next) else { return }
        message = state.enabled || value.isEmpty ? nil : "移動時間の設定で出発地を指定すると初回だけ検索します。"
        update(events)
    }

    func update(_ items: [ScheduleItem]) {
        events = items
        project()
        drain()
    }
    private func project() {
        guard file != nil else { return }
        let rows: [[String:Any]] = events.compactMap { item in
            guard !item.allDay, item.isDeadline != true, item.end.timeIntervalSince(item.start) > 1 else { return nil }
            return ["id":item.journeyKey, "summary":item.title, "location":item.travelLocation ?? "",
                    "from":(item.start.timeIntervalSince1970 * 1000).rounded(),
                    "to":(item.end.timeIntervalSince1970 * 1000).rounded()]
        }
        guard let data = try? JSONEncoder().encode(state), let text = String(data: data, encoding: .utf8),
              let result = js?.objectForKeyedSubscript("visitJSON")?.call(withArguments: [rows, text])?.toString(),
              let next = try? JSONDecoder().decode([Leg].self, from: Data(result.utf8)) else {
            legs = []
            message = "移動時間を読み込めません。"
            return
        }
        legs = next
    }

    func refresh(_ leg: Leg) {
        guard leg.eligible, !busy.contains(leg.key), !manual.contains(leg.key) else { return }
        manual.append(leg.key)
        drain()
    }
    private func drain() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" { return }
        #endif
        guard !running, state.enabled else { return }
        running = true
        Task { @MainActor in
            defer { running = false }
            while state.enabled {
                let leg: Leg
                if !manual.isEmpty {
                    let key = manual.removeFirst()
                    guard let candidate = legs.first(where: { $0.key == key && $0.eligible }) else { continue }
                    leg = candidate
                } else if let first = legs.first(where: { $0.auto && state.legs[$0.key] == nil }) {
                    leg = first
                } else { break }
                let previous = state.legs[leg.key]
                let marker = Record(signature: leg.signature, minutes: nil, failed: true)
                if previous == nil {
                    var next = state
                    next.legs[leg.key] = marker
                    guard persist(next) else { break }
                }
                let revision = settingsRevision
                busy.insert(leg.key)
                var record = previous ?? marker
                do {
                    let result = try await compute(leg, revision: revision)
                    record = Record(signature: leg.signature, minutes: result, failed: false)
                } catch { record.failed = true }
                busy.remove(leg.key)
                guard revision == settingsRevision else { continue }
                var next = state
                next.legs[leg.key] = record
                guard persist(next) else { break }
                project()
            }
        }
    }

    private func compute(_ leg: Leg, revision: Int) async throws -> Int {
        guard let q = leg.request, q.at >= Date.now.timeIntervalSince1970 * 1000,
              let step = js?.objectForKeyedSubscript("RouteKit")?.invokeMethod("create", withArguments: [
                ["start":q.start, "goal":q.goal, "at":q.at, "before":q.before] as [String:Any]
              ]) else { throw Failure.unavailable }
        var args: [Any] = []
        for _ in 0...10 {
            guard revision == settingsRevision, state.enabled, pausedUntil <= .now,
                  let req = step.call(withArguments: args)?.toDictionary() else { throw Failure.unavailable }
            if let value = req["minutes"] as? Int, (0...720).contains(value) { return value }
            guard let raw = req["url"] as? String,
                  raw.hasPrefix("https://api.transit.ls8h.com/api/v1/") ||
                  raw.hasPrefix("https://japanese-addresses-v2.geoloniamaps.com/api/ja"),
                  let url = URL(string: raw) else { throw Failure.unavailable }
            var request = URLRequest(url: url)
            let range = req["range"] as? [String:Int]
            if let first = range?["start"], let length = range?["length"] {
                request.setValue("bytes=\(first)-\(first + length - 1)", forHTTPHeaderField: "Range")
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            }
            let (data,response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
            if http.statusCode == 429 { pausedUntil = Date.now.addingTimeInterval(900) }
            guard http.statusCode == (range == nil ? 200 : 206), data.count <= 4_000_000,
                  range == nil || data.count == range?["length"],
                  let text = String(data: data, encoding: .utf8) else { throw Failure.unavailable }
            args = [text]
        }
        throw Failure.unavailable
    }
}

extension ScheduleItem {
    var journeyKey: String {
        if let calendar = googleColorCalendar { return "google:" + calendar + ":" + (googleEventId ?? id) }
        return id
    }
}

struct CalendarJourneySettings: View {
    @ObservedObject var store: CalendarJourneyStore
    @Environment(\.dismiss) private var dismiss
    @State private var origin = ""
    @State private var enabled = false
    var body: some View {
        Form {
            Section("対面の予定") {
                TextField("普段の出発地・帰着地（駅名や住所）", text: $origin)
                Toggle("初回だけ経路を検索", isOn: $enabled)
                Text("駅名・座標・日時を無料のTransit APIに送ります。住所はGeoloniaの住所データで照合します。予定名やメモは送りません。")
                Text("この端末に保存します。未取得は前後30分の仮表示です。日時や場所を変えた後は予定詳細から更新してください。")
                Text("出典　Transit（非公式）／Geolonia 住所データ（CC BY 4.0）").font(.footnote)
            }
            if let message = store.message { Text(message).foregroundStyle(.secondary) }
        }
        .onAppear { origin = store.state.origin; enabled = store.state.enabled }
        .navigationTitle("移動時間")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { if store.configure(origin: origin, enabled: enabled) { dismiss() } }
            }
            ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
        }
    }
}

struct CalendarJourneyDetail: View {
    @ObservedObject var store: CalendarJourneyStore
    let item: ScheduleItem
    @State private var place = ""
    var body: some View {
        let routes = store.legs.filter { $0.id == item.journeyKey }
        Section("移動時間") {
            if let fixed = item.plannerEventId, item.plannerKind == "fixed" {
                TextField("対面の場所（この端末のみ）", text: $place)
                    .onAppear { place = store.state.venues[item.journeyKey] ?? item.travelLocation ?? "" }
                if place != (store.state.venues[item.journeyKey] ?? item.travelLocation ?? "") {
                    Button("場所を保存") { store.remember(id: "planner-" + fixed, venue: place) }
                }
            } else if let place = item.travelLocation { Text(place) }
            ForEach(routes, id: \.key) { leg in
                Text(leg.title).font(.subheadline)
                if store.busy.contains(leg.key) { ProgressView("経路を確認中") }
                else {
                    if leg.failed { Text("取得できませんでした。前回値または仮の時間を表示しています。").font(.caption) }
                    if leg.eligible {
                        Button(leg.before ? "行きを更新" : "帰りを更新") { store.refresh(leg) }
                    }
                }
            }
            NavigationLink("出発地と自動検索の設定") { CalendarJourneySettings(store: store) }
        }
    }
}
