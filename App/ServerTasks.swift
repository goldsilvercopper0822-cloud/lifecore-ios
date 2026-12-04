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
    let workRevision: Int?
    let category: String?
    var scheduleDay: String? = nil
    var scheduleEndDay: String? = nil
    var scheduleEndAt: String? = nil

    var important: Bool { priority == "高" }
    var completed: Bool { effectiveWorkState == "completed" }

    var workState: ServerWorkState { effectiveWorkState.flatMap(ServerWorkState.init(rawValue:)) ?? .notStarted }
    var stateLabel: String { workState.title }
}

enum ServerWorkState: String, CaseIterable, Identifiable {
    case notStarted = "not_started"
    case inProgress = "in_progress"
    case waiting
    case onHold = "on_hold"
    case completed

    var id: String { rawValue }
    var title: String {
        switch self {
        case .notStarted: return "未着手"
        case .inProgress: return "作業中"
        case .waiting: return "返答待ち"
        case .onHold: return "作業保留"
        case .completed: return "完了"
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
    struct Taxonomy: Decodable {
        struct Project: Decodable, Identifiable {
            let id: String
            let title: String
            let businessName: String
            let clientName: String
        }

        let categories: [String]
        let projects: [Project]
        let legacyProjects: [String]
    }

    struct Filter: Hashable {
        var search = ""
        var category = ""
        var project = ""
    }

    static func taxonomy() async throws -> Taxonomy {
        try await send(path: "/api/task-taxonomy")
    }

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
        let category: String?
        let project: String?
        let projectID: String?
        let todayDay: String?

        enum CodingKeys: String, CodingKey {
            case requestID = "request_id", title, description, priority
            case dueDay = "due_day", dueClock = "due_clock"
            case category, project, projectID = "project_id", todayDay = "today_day"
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
            category = task.category
            project = task.project
            projectID = task.projectID
            todayDay = task.todayDay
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
        case duplicate, invalidResponse, http(Int), conflict(String)

        var errorDescription: String? {
            switch self {
            case .duplicate: return "同じ名前のタスクがLIFECOREにあります。一覧で内容を確認してください。"
            case .conflict(let detail): return detail
            case .invalidResponse: return "LIFECOREの応答を読み取れませんでした。"
            case .http(401): return "LIFECOREへの接続設定で既存のAPIトークンを確認してください。"
            case .http(403): return "接続権限を確認できません。TailscaleとLIFECOREの接続を確認してください。"
            case .http(let status): return "LIFECOREへの保存または読み込みに失敗しました（HTTP \(status)）。"
            }
        }
    }

    static func page(offset: Int = 0, search: String = "", details: Bool = false,
                     state: TaskListScope? = nil, category: String = "", project: String = "") async throws -> Page {
        try await send(path: "/api/task-views", query: pageQuery(offset: offset, search: search,
                                                  details: details, state: state, category: category, project: project))
    }

    static func pageQuery(offset: Int, search: String, details: Bool, state: TaskListScope?,
                          category: String = "", project: String = "") throws -> [URLQueryItem] {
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
            let category: String
            let project: String
        }
        let filter = Window(offset: offset, search: search, descriptions: details, state: state?.rawValue ?? "",
                            category: category, project: project)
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

    static func send<Result: Decodable>(path: String, method: String = "GET",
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
        if http.statusCode == 409, let response = try? JSONDecoder().decode(Conflict.self, from: data) {
            throw Failure.conflict(response.detail)
        }
        guard 200..<300 ~= http.statusCode else { throw Failure.http(http.statusCode) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Result.self, from: data)
    }

    private struct Conflict: Decodable { let detail: String }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
