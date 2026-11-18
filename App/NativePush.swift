import SwiftUI
import UserNotifications
import Security

@MainActor
final class NativePush: ObservableObject {
    static let shared = NativePush()
    @Published private(set) var serverStatus = "サーバーの通知設定を確認中です。"
    @Published var status = "通知の登録状態を確認してください。"
    @Published private(set) var registered = false
    @Published private(set) var busy = false
    private var token: String?
    private let credential: PushCredentialStore
    private var receipt: Registration?
    private var lastRenewal: Date?

    struct Registration: Codable {
        let deviceId: String
        let registrationToken: String
        var expiresAt: Int
        enum CodingKeys: String, CodingKey {
            case deviceId = "device_id", registrationToken = "registration_token", expiresAt = "expires_at"
        }
    }

    private init() {
        credential = PushCredentialStore()
        receipt = credential.read()
        registered = receipt != nil
    }

    func refreshRegistration() async {
        struct ServerStatus: Decodable { let ready: Bool }
        do {
            let result: ServerStatus = try await request("/status", method: "GET")
            serverStatus = result.ready ? "サーバーの通知配信設定は準備できています。" : "サーバーのApple通知設定は準備中です。"
        } catch {
            serverStatus = error.localizedDescription
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            status = "端末の設定でLIFECOREの通知を許可してください。"
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
        if let token, receipt != nil { await receivedToken(token) }
    }

    func authorize() async {
        do {
            guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            else {
                status = "端末の設定でLIFECOREの通知を許可してください。"
                return
            }
            status = "Appleに端末を登録中です。"
            UIApplication.shared.registerForRemoteNotifications()
        } catch {
            status = "通知の許可を確認できませんでした。"
        }
    }

    func receivedToken(_ value: String) async {
        let changed = token != value
        token = value
        guard let receipt else {
            status = "通知は許可されています。サーバーへの通知登録を完了してください。"
            return
        }
        let renewalDue = lastRenewal.map { Date().timeIntervalSince($0) > 3600 } ?? true
        guard !busy, changed || renewalDue else { return }
        busy = true
        defer { busy = false }
        do {
            struct Renewal: Decodable { let deviceId: String; let expiresAt: Int }
            let update: Renewal = try await request("/device", method: "PUT",
                body: ["apns_token": value], bearer: receipt.registrationToken)
            guard update.deviceId == receipt.deviceId else { throw ServerTasks.Failure.invalidResponse }
            var saved = receipt
            saved.expiresAt = update.expiresAt
            try credential.save(saved)
            self.receipt = saved
            registered = true
            lastRenewal = .now
            status = "端末の通知登録を更新しました。"
        } catch {
            status = error.localizedDescription
        }
    }

    func pair(code: String) async {
        guard !busy else { return }
        guard let token else {
            status = "先に「通知を許可・再確認」を押し、Appleへの端末登録を完了してください。"
            return
        }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count == 43, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { status = "LIFECOREで発行した通知登録コードを入力してください。"; return }
        busy = true
        defer { busy = false }
        do {
            let result: Registration = try await request("/register", method: "POST",
                body: ["pairing_code": code, "apns_token": token])
            try credential.save(result)
            receipt = result
            registered = true
            lastRenewal = .now
            status = "この端末を通知先に登録しました。"
        } catch {
            status = error.localizedDescription
        }
    }

    func revoke() async {
        guard !busy, let receipt else { return }
        busy = true
        defer { busy = false }
        do {
            struct Result: Decodable { let revoked: Bool }
            let result: Result = try await request("/device", method: "DELETE", bearer: receipt.registrationToken)
            guard result.revoked else { throw ServerTasks.Failure.invalidResponse }
            try credential.remove()
            self.receipt = nil
            registered = false
            status = "この端末への通知配信を解除しました。"
        } catch { status = error.localizedDescription }
    }

    func testLocal() async {
        do {
            let center = UNUserNotificationCenter.current()
            guard try await center.requestAuthorization(options: [.alert, .sound, .badge]) else {
                status = "端末の設定でLIFECOREの通知を許可してください。"
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "LIFECORE 通知テスト"
            content.body = "この端末の通知表示テストです。"
            content.sound = .default
            content.userInfo = ["notification_id": "local-test"]
            try await center.add(UNNotificationRequest(identifier: "lifecore.native.test", content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false)))
            status = "10秒後に端末テスト通知を出します。アプリを閉じて確認してください。"
        } catch { status = "端末テスト通知を登録できませんでした。" }
    }

    private func request<T: Decodable>(_ path: String, method: String,
                                       body: [String: String]? = nil, bearer: String? = nil) async throws -> T {
        var address = URLComponents(url: LIFECOREWebAddress.home, resolvingAgainstBaseURL: false)!
        address.path = "/api/ios-notifications" + path
        address.query = nil
        address.fragment = nil
        var request = URLRequest(url: address.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServerTasks.Failure.invalidResponse }
        switch http.statusCode {
        case 200..<300: break
        case 404, 503: throw Failure.unavailable
        case 401, 403: throw Failure.pairAgain
        default: throw ServerTasks.Failure.http(http.statusCode)
        }
        let decoder = JSONDecoder()
        // Registration has explicit wire keys. Renewal uses the regular API naming convention.
        if T.self != Registration.self { decoder.keyDecodingStrategy = .convertFromSnakeCase }
        return try decoder.decode(T.self, from: data)
    }

    private enum Failure: LocalizedError {
        case unavailable, pairAgain
        var errorDescription: String? {
            switch self {
            case .unavailable: return "LIFECOREサーバーのiPhone通知設定がまだ完了していません。"
            case .pairAgain: return "通知の登録コードまたは端末認証を確認してください。"
            }
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

private struct PushCredentialStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.yutakaueno.lifecore.push", kSecAttrAccount as String: "device"]
    }

    func read() -> NativePush.Registration? {
        var read = query
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(NativePush.Registration.self, from: data)
    }

    func save(_ registration: NativePush.Registration) throws {
        let bytes = try JSONEncoder().encode(registration)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw CalendarConnection.Failure.keychain(status) }
        var item = query
        item[kSecValueData as String] = bytes
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let created = SecItemAdd(item as CFDictionary, nil)
        guard created == errSecSuccess else { throw CalendarConnection.Failure.keychain(created) }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CalendarConnection.Failure.keychain(status)
        }
    }
}

struct NativePushSettings: View {
    @ObservedObject private var push = NativePush.shared
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var confirmRevoke = false

    var body: some View {
        NavigationStack {
            Form {
                Section("iPhone・iPadの通知") {
                    Text(push.status)
                    Text(push.serverStatus).font(.footnote).foregroundStyle(.secondary)
                    Button("通知を許可・再確認") { Task { await push.authorize() } }
                    Link("端末の通知設定を開く", destination: URL(string: UIApplication.openSettingsURLString)!)
                }
                Section {
                    Button("端末テスト通知を出す") { Task { await push.testLocal() } }
                } footer: {
                    Text("10秒後にこの端末からテスト通知を出します。")
                }
                if !push.registered {
                    Section {
                        SecureField("通知登録コード", text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("この端末を通知先に登録") {
                            let value = code
                            code = ""
                            Task { await push.pair(code: value) }
                        }
                        .disabled(push.busy || code.isEmpty)
                    } header: {
                        Text("LIFECOREからの通知")
                    } footer: {
                        Text("PCのLIFECOREで発行した通知登録コードを入力します。")
                    }
                } else {
                    Section {
                        Button("この端末への配信を解除", role: .destructive) { confirmRevoke = true }
                            .disabled(push.busy)
                    }
                }
                if push.busy { ProgressView() }
            }
            .navigationTitle("iPhoneの通知設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
            .task { await push.refreshRegistration() }
            .confirmationDialog("この端末への通知配信を解除しますか？", isPresented: $confirmRevoke) {
                Button("配信を解除", role: .destructive) { Task { await push.revoke() } }
            }
        }
    }
}
