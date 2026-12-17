import Foundation
import Security

enum CalendarConnection {
    private static let host = "ohmkun1.tail30f179.ts.net"
    static let site = URL(string: "https://\(host)/static/lifecore-main30.html?ui=20261030-shell96#calendar")!

    enum Failure: LocalizedError {
        case googleReconnect, unauthorized, forbidden, response(Int), invalidData, keychain(OSStatus)

        var errorDescription: String? {
            switch self {
            case .googleReconnect: return "PCのLIFECOREカレンダーでGoogleアカウントを再接続してから、もう一度お試しください。"
            case .unauthorized: return "LIFECOREが認証を拒否しました。既存のAPIトークンを確認してください。"
            case .forbidden: return "この接続には予定を読み取る権限がありません。"
            case .response(let code): return "LIFECOREから予定を取得できませんでした（HTTP \(code)）。"
            case .invalidData: return "予定データの形式を確認できませんでした。"
            case .keychain(let status): return "接続設定を端末に保存できませんでした（\(status)）。"
            }
        }
    }

    static func makeRequest(token: String?, now: Date) throws -> URLRequest {
        guard let day = JapanTime.calendar.dateInterval(of: .day, for: now) else { throw Failure.invalidData }
        return try makeRequest(token: token, interval: DateInterval(start: day.start,
                                                                    end: day.end.addingTimeInterval(86400)))
    }

    static func makeRequest(token: String?, interval: DateInterval) throws -> URLRequest {
        guard interval.duration > 0 else { throw Failure.invalidData }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = JapanTime.zone
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = "/api/calendar/events"
        url.percentEncodedQuery = [("start", interval.start), ("end", interval.end)].map { name, date in
            let value = formatter.string(from: date)
            return "\(name)=\(value.replacingOccurrences(of: "+", with: "%2B"))"
        }.joined(separator: "&")
        guard let address = url.url else { throw Failure.invalidData }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func fetch(token: String?, now: Date = .now) async throws -> [ScheduleItem] {
        try await fetch(makeRequest(token: token, now: now))
    }

    static func fetch(token: String?, interval: DateInterval) async throws -> [ScheduleItem] {
        try await fetch(makeRequest(token: token, interval: interval))
    }

    private struct Calendars: Decodable {
        struct Calendar: Decodable {
            let id: String
            let role: String
            let primary: Bool?
        }
        let connected: Bool
        let writeEnabled: Bool
        let selected: String?
        let items: [Calendar]
    }

    static func fetchAll(in interval: DateInterval, includeLocations: Bool = false, forAlarms: Bool = false) async throws -> [ScheduleItem] {
        let calendars: Calendars = try await ServerTasks.send(path: "/api/calendar-app/calendars")
        guard calendars.connected else { throw Failure.googleReconnect }
        let formatter = ISO8601DateFormatter()
        let range = [
            URLQueryItem(name: "start", value: formatter.string(from: interval.start)),
            URLQueryItem(name: "end", value: formatter.string(from: interval.end))
        ]
        return try await withThrowingTaskGroup(of: [ScheduleItem].self) { group in
            for calendar in calendars.items where ["owner", "writer", "reader"].contains(calendar.role) {
                group.addTask {
                    let response: EventFeed = try await ServerTasks.send(
                        path: "/api/calendar-app/events",
                        query: range + [.init(name: "calendar", value: calendar.id)]
                    )
                    let selected = calendar.id == calendars.selected
                        || (calendars.selected == "primary" && calendar.primary == true)
                    return try schedules(response, calendar: calendar.id, rawIdentifiers: selected,
                                         canMove: calendars.writeEnabled && calendar.role == "owner",
                                         includeLocations: includeLocations, forAlarms: forAlarms)
                }
            }
            var items: [ScheduleItem] = []
            for try await events in group { items.append(contentsOf: events) }
            return items
        }
    }

    @discardableResult
    static func create(title: String, start: Date, end: Date, id: String, location: String? = nil) async throws -> String {
        struct Payload: Encodable {
            struct Moment: Encodable { let dateTime: String }
            let summary: String
            let start: Moment
            let end: Moment
            let create_id: String
            let location: String?
        }
        struct Receipt: Decodable { let id: String }

        let calendars: Calendars = try await ServerTasks.send(path: "/api/calendar-app/calendars")
        guard calendars.connected else { throw Failure.googleReconnect }
        let owned = calendars.items.filter { $0.role == "owner" }
        guard calendars.writeEnabled,
              let target = owned.first(where: { $0.id == calendars.selected })
                ?? owned.first(where: { $0.primary == true }) else { throw Failure.forbidden }
        let formatter = ISO8601DateFormatter()
        let payload = Payload(summary: title.trimmingCharacters(in: .whitespacesAndNewlines),
                              start: .init(dateTime: formatter.string(from: start)),
                              end: .init(dateTime: formatter.string(from: end)), create_id: id, location: location)
        let receipt: Receipt = try await ServerTasks.send(path: "/api/calendar-app/events", method: "POST",
            query: [.init(name: "calendar", value: target.id)], body: JSONEncoder().encode(payload))
        guard receipt.id == "lc" + id else { throw Failure.invalidData }
        return "google:" + target.id + ":" + receipt.id
    }

    private static func fetch(_ request: URLRequest) async throws -> [ScheduleItem] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidData }
        return try decodeResponse(data, status: http.statusCode)
    }

    static func decodeResponse(_ data: Data, status: Int) throws -> [ScheduleItem] {
        switch status {
        case 200: return try decode(data)
        case 401, 403:
            struct ErrorBody: Decodable { let detail: String }
            if let detail = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.detail,
               detail.contains("Google"), detail.contains("再接続") {
                throw Failure.googleReconnect
            }
            throw status == 401 ? Failure.unauthorized : Failure.forbidden
        default: throw Failure.response(status)
        }
    }

    struct Boundary: Decodable {
        let date: String?
        let dateTime: String?

        func parsed() -> Date? {
            if let date { return JapanTime.day(date) }
            guard let dateTime else { return nil }
            let formatter = ISO8601DateFormatter()
            if let value = formatter.date(from: dateTime) { return value }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: dateTime)
        }
    }

    private struct EventFeed: Decodable {
        struct Event: Decodable {
            struct Attendee: Decodable {
                let isSelf: Bool?
                let responseStatus: String?
                enum CodingKeys: String, CodingKey { case isSelf = "self", responseStatus }
            }
            let status: String?
            let attendees: [Attendee]?
            let id: String
            let summary: String?
            let etag: String?
            let recurringEventId: String?
            let eventType: String?
            let location: String?
            let start: Boundary
            let end: Boundary
        }

        let items: [Event]
        let calendarId: String?
    }

    static func decode(_ data: Data) throws -> [ScheduleItem] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let feed = try? decoder.decode(EventFeed.self, from: data) else { throw Failure.invalidData }
        return try schedules(feed, calendar: feed.calendarId, rawIdentifiers: true)
    }

    private static func schedules(_ feed: EventFeed, calendar: String?, rawIdentifiers: Bool,
                                  canMove: Bool = true, includeLocations: Bool = false, forAlarms: Bool = false) throws -> [ScheduleItem] {
        var seen: Set<String> = []
        return try feed.items.compactMap { event in
            if forAlarms && (event.status == "cancelled" || event.attendees?.contains(where: { $0.isSelf == true && $0.responseStatus == "declined" }) == true) { return nil }
            guard let start = event.start.parsed(), let end = event.end.parsed(), end >= start else {
                throw Failure.invalidData
            }
            guard seen.insert(event.id).inserted else { return nil }
            let id = rawIdentifiers ? event.id : "google:\(calendar ?? ""):\(event.id)"
            let movable = canMove && event.recurringEventId == nil
                && (event.eventType == nil || event.eventType == "default")
            return ScheduleItem(id: id, title: event.summary ?? "無題の予定", start: start,
                                end: max(end, start.addingTimeInterval(1)), allDay: event.start.date != nil,
                                googleCalendar: movable ? calendar : nil,
                                googleETag: event.etag, googleEventId: rawIdentifiers ? nil : event.id,
                                googleColorCalendar: calendar, travelLocation: includeLocations ? event.location : nil,
                                alarmSeries: event.recurringEventId.map { "google:" + (calendar ?? "") + ":" + $0 })
        }
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

enum CalendarToken {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.yutakaueno.lifecore.calendar",
        kSecAttrAccount as String: "owner"
    ]

    static func read() -> String? {
        var readQuery = query
        readQuery[kSecReturnData as String] = true
        readQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(readQuery as CFDictionary, &value) == errSecSuccess,
              let bytes = value as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw CalendarConnection.Failure.keychain(status) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let created = SecItemAdd(item as CFDictionary, nil)
        guard created == errSecSuccess else { throw CalendarConnection.Failure.keychain(created) }
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CalendarConnection.Failure.keychain(status)
        }
    }
}

