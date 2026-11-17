import Foundation

struct ServerTask: Decodable, Identifiable, Hashable {
    let id: Int
    let title: String
    let priority: String?
    let owner: String?
    let effectiveWorkState: String?
    let dueDay: String?
    let deadlineLabel: String?
    let isOverdue: Bool?
    let description: String?

    var important: Bool { priority == "高" }
    var completed: Bool { effectiveWorkState == "completed" }

    var stateLabel: String {
        switch effectiveWorkState {
        case "completed": return "完了"
        case "in_progress": return "作業中"
        case "waiting": return "返答待ち"
        case "on_hold": return "保留"
        default: return "未着手"
        }
    }
}

enum TaskListScope: String, CaseIterable, Hashable {
    case open = "not_completed"
    case completed

    var title: String { self == .open ? "未完了" : "完了" }
    var emptyMessage: String { self == .open ? "未完了のタスクはありません" : "完了済みのタスクはありません" }

    func includes(completed: Bool) -> Bool {
        completed == (self == .completed)
    }
}

enum ServerTasks {
    struct Page: Decodable {
        let tasks: [ServerTask]
        let nextOffset: Int?
    }

    struct Draft: Codable, Equatable {
        let requestID: UUID
        let title: String
        let description: String
        let priority: String
        let dueDay: String?
        let dueClock: String?

        enum CodingKeys: String, CodingKey {
            case requestID = "request_id", title, description, priority
            case dueDay = "due_day", dueClock = "due_clock"
        }

        init(_ task: TaskItem) {
            requestID = task.id
            title = task.title
            var notes = [String]()
            if !task.criteria.isEmpty { notes.append("完了条件\n" + task.criteria) }
            if let start = task.scheduled {
                notes.append("作業開始 " + JapanTime.date(start) + " " + JapanTime.clock(start))
            }
            if task.phase != .open { notes.append("端末での状態 " + task.phase.label) }
            description = notes.joined(separator: "\n\n")
            priority = task.important ? "高" : "未設定"
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = JapanTime.calendar
            formatter.timeZone = JapanTime.zone
            formatter.dateFormat = "yyyy-MM-dd"
            dueDay = task.due.map { formatter.string(from: $0) }
            formatter.dateFormat = "HH:mm"
            dueClock = task.due.map { formatter.string(from: $0) }
        }
    }

    enum Failure: LocalizedError {
        case duplicate, invalidResponse, http(Int)

        var errorDescription: String? {
            switch self {
            case .duplicate: return "同じ名前のタスクがLIFECOREにあります。一覧で内容を確認してください。"
            case .invalidResponse: return "LIFECOREの応答を読み取れませんでした。"
            case .http(401): return "LIFECOREへの接続設定で既存のAPIトークンを確認してください。"
            case .http(403): return "接続権限を確認できません。TailscaleとLIFECOREの接続を確認してください。"
            case .http(let status): return "LIFECOREへの保存または読み込みに失敗しました（HTTP \(status)）。"
            }
        }
    }

    static func page(offset: Int = 0, search: String = "", details: Bool = false,
                     state: TaskListScope? = nil) async throws -> Page {
        try await send(path: "/api/task-views", query: pageQuery(offset: offset, search: search,
                                                                        details: details, state: state))
    }

    static func pageQuery(offset: Int, search: String, details: Bool, state: TaskListScope?) throws -> [URLQueryItem] {
        struct Window: Encodable {
            let view = "list"
            let action = "page"
            let sort = "deadline"
            let limit = 50
            let scope = "all"
            let offset: Int
            let search: String
            let descriptions: Bool
            let state: String
        }
        let filter = Window(offset: offset, search: search, descriptions: details, state: state?.rawValue ?? "")
        return [
            URLQueryItem(name: "screen", value: "true"),
            URLQueryItem(name: "pending", value: "false"),
            URLQueryItem(name: "window", value: String(decoding: try JSONEncoder().encode(filter), as: UTF8.self))
        ]
    }

    static func checkDuplicate(_ title: String) async throws {
        let key = title.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        var offset = 0
        repeat {
            let result = try await page(offset: offset, search: title)
            if result.tasks.contains(where: {
                $0.title.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines) == key
            }) { throw Failure.duplicate }
            guard let next = result.nextOffset else { return }
            guard next > offset else { throw Failure.invalidResponse }
            offset = next
        } while true
    }

    static func create(_ draft: Draft) async throws -> Int {
        struct Receipt: Decodable { let id: Int }
        let receipt: Receipt = try await send(path: "/api/tasks/manual", method: "POST", body: JSONEncoder().encode(draft))
        guard receipt.id > 0 else { throw Failure.invalidResponse }
        return receipt.id
    }

    private static func send<Result: Decodable>(path: String, method: String = "GET",
                                                query: [URLQueryItem]? = nil, body: Data? = nil) async throws -> Result {
        var address = URLComponents(url: LIFECOREWebAddress.home, resolvingAgainstBaseURL: false)!
        address.path = path
        address.queryItems = query
        guard let url = address.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token = CalendarToken.read(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard 200..<300 ~= http.statusCode else { throw Failure.http(http.statusCode) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Result.self, from: data)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
