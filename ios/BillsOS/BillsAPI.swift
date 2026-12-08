import Foundation
import Security
import Combine

private enum SessionVault {
    static let service = "BillsOS.session"
    // Keychain IPC and authorization can block. Serialize it off the UI thread.
    private static let queue = DispatchQueue(label: "com.billsos.session-vault", qos: .userInitiated)
    static var query: [String: Any] {
        var item: [String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:"railway-owner-session"]
        #if os(macOS)
        item[kSecUseDataProtectionKeychain as String] = false
        #endif
        return item
    }
    static func read() async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: read(from: query)) }
        }
    }
    private static func read(from keyQuery: [String:Any]) -> String? {
        var request = keyQuery
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    static func write(_ token: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                continuation.resume(with: Result { try write(token, to: query) })
            }
        }
    }
    private static func write(_ token: String,to keyQuery: [String:Any]) throws {
        SecItemDelete(keyQuery as CFDictionary)
        var request = keyQuery
        request[kSecValueData as String] = Data(token.utf8)
        #if os(iOS)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let status = SecItemAdd(request as CFDictionary,nil)
        guard status == errSecSuccess else { throw APIError.message("Could not securely save your session (Keychain \(status)).") }
    }
    static func clear() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                SecItemDelete(query as CFDictionary)
                continuation.resume()
            }
        }
    }
    #if os(macOS) && DEBUG
    static func verifyStorage() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                dispatchPrecondition(condition: .notOnQueue(.main))
                continuation.resume(with: Result {
                    var probe = query
                    probe[kSecAttrService as String] = service + ".self-test"
                    probe[kSecAttrAccount as String] = UUID().uuidString
                    defer { SecItemDelete(probe as CFDictionary) }
                    try write("synthetic-session-probe", to: probe)
                    guard read(from: probe) == "synthetic-session-probe" else {
                        throw APIError.message("Mac Keychain session storage could not be verified.")
                    }
                })
            }
        }
    }
    #endif
}
private enum ResponseDecoder {
    private static let queue = DispatchQueue(label: "com.billsos.response-decoder", qos: .userInitiated)

    static func decode<Value: Decodable & Sendable>(_ type: Value.Type, from data: Data) async throws -> Value {
        try Task.checkCancellation()
        let value = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
            queue.async {
                continuation.resume(with: Result { try JSONDecoder().decode(type, from: data) })
            }
        }
        try Task.checkCancellation()
        return value
    }
}

private final class StopRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
enum APIError: LocalizedError {
    case message(String)
    case conflict(String)
    var errorDescription: String? {
        switch self { case .message(let text), .conflict(let text): return text }
    }
}
@MainActor final class BillsStore: ObservableObject {
    #if os(macOS) && DEBUG
    static func verifySessionStorage() async throws { try await SessionVault.verifyStorage() }
    #endif
    static let base = URL(string:"https://billsos-production.up.railway.app")!
    @Published var signedIn = false
    @Published var loading = false
    @Published var saving: String?
    @Published var snapshot: CalendarSnapshot?
    @Published var error: String?
    @Published var demo = false
    @Published var notice: String?
    @Published var workspace: JSONValue = .null
    @Published var planning: JSONValue = .null
    @Published private(set) var spendingSyncInProgress = false
    private var loginSpendingSync: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration:config,delegate:StopRedirects(),delegateQueue:nil)
    }()
    private func request(_ path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json") async throws -> (Data,HTTPURLResponse) {
        var request = URLRequest(url:URL(string:path,relativeTo:Self.base)!.absoluteURL)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(contentType,forHTTPHeaderField:"Content-Type")
        if let token = await SessionVault.read() { request.setValue("billsos_session=\(token)",forHTTPHeaderField:"Cookie") }
        try Task.checkCancellation()
        let (data,response) = try await session.data(for:request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw APIError.message("Could not reach BillsOS.") }
        if http.statusCode == 401 {
            PlanNotifications.clear()
            planning = .null
            workspace = .null
            signedIn = false
            snapshot = nil
            await SessionVault.clear()
            throw APIError.message("Please sign in again.")
        }
        if !(200...399).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(APIMessage.self,from:data).error) ?? "BillsOS could not complete this request."
            throw http.statusCode == 409 ? APIError.conflict(message) : APIError.message(message)
        }
        return (data,http)
    }
    func restore() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard await SessionVault.read() != nil else { return }
        do {
            let (data,_) = try await request("api/session")
            let info = try JSONDecoder().decode(SessionInfo.self,from:data)
            signedIn = info.authenticated
            refreshSpendingAfterSignIn(info)
            await refresh()
        } catch { self.error = error.localizedDescription }
    }
    func login(username: String,password: String) async {
        guard !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters:.alphanumerics) ?? "" }
            let body = Data("username=\(encode(username))&password=\(encode(password))".utf8)
            let (_,response) = try await request("login",method:"POST",body:body,contentType:"application/x-www-form-urlencoded")
            let fields = response.allHeaderFields.reduce(into:[String:String]()) { result,pair in result[String(describing:pair.key)] = String(describing:pair.value) }
            guard let cookie = HTTPCookie.cookies(withResponseHeaderFields:fields,for:Self.base).first(where:{$0.name == "billsos_session"}) else { throw APIError.message("Sign-in failed. Check your username and password.") }
            try await SessionVault.write(cookie.value)
            let (data,_) = try await request("api/session")
            let info = try JSONDecoder().decode(SessionInfo.self,from:data)
            signedIn = info.authenticated
            refreshSpendingAfterSignIn(info)
            await refresh()
        } catch { self.error = error.localizedDescription }
    }
    private func refreshSpendingAfterSignIn(_ info: SessionInfo) {
        guard info.authenticated, info.role == "owner", !demo, !spendingSyncInProgress else { return }
        spendingSyncInProgress = true
        loginSpendingSync = Task {
            defer {
                if !Task.isCancelled { spendingSyncInProgress = false }
            }
            guard !Task.isCancelled, signedIn, !demo else { return }
            // Spending shows any bank error recorded by the server. Calendar loading has its own request.
            _ = try? await json("api/bank/sync-on-login", body: [:])
        }
    }

    func refresh() async {
        guard !demo, !Task.isCancelled else { return }
        do {
            let (data,_) = try await request("api/mobile/calendar")
            let updated = try await ResponseDecoder.decode(CalendarSnapshot.self, from: data)
            guard signedIn, !demo, !Task.isCancelled else { return }
            snapshot = updated
            error = nil
            await refreshWorkspace()
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
    func toggle(_ payment: Payment) async {
        guard !demo, let snapshot, !snapshot.viewOnly, saving == nil else { return }
        saving = payment.id
        defer { saving = nil }
        do {
            let body = try JSONSerialization.data(withJSONObject:["id":payment.id,"completed":!payment.completed,"revision":snapshot.revision])
            let (data,_) = try await request("api/mobile/completion",method:"POST",body:body)
            self.snapshot = try JSONDecoder().decode(CalendarSnapshot.self,from:data)
            error = nil
            await refreshWorkspace()
        } catch { self.error = error.localizedDescription }
    }
    func addItem(_ input: NewItemInput) async throws {
        guard !demo, let snapshot, !snapshot.viewOnly, saving == nil else { throw APIError.message("Sign in with an owner account to add calendar items.") }
        saving = input.requestId
        defer { saving = nil }
        func submit(revision: Int) async throws -> CalendarSnapshot {
            var payload = input
            payload.revision = revision
            let body = try JSONEncoder().encode(payload)
            let (data,_) = try await request("api/mobile/items",method:"POST",body:body)
            return try JSONDecoder().decode(CalendarSnapshot.self,from:data)
        }
        do {
            self.snapshot = try await submit(revision:snapshot.revision)
        } catch APIError.conflict(let message) {
            await refresh()
            guard let current = self.snapshot, !current.viewOnly, current.revision != snapshot.revision else {
                throw APIError.conflict(message)
            }
            self.snapshot = try await submit(revision:current.revision)
        }
        error = nil
        await refreshWorkspace()
        notice = "Added \(input.name) · \(Dates.label(input.date))"
    }
    func json(_ path: String, body: [String:Any]? = nil) async throws -> JSONValue {
        guard !demo else { throw APIError.message("Planning changes are unavailable with sample data.") }
        let bytes = try body.map { try JSONSerialization.data(withJSONObject:$0) }
        let (data,_) = try await request(path,method:body == nil ? "GET" : "POST",body:bytes)
        return try await ResponseDecoder.decode(JSONValue.self, from: data)
    }
    func refreshWorkspace() async {
        guard !demo, signedIn else { return }
        do {
            let workspace = try await json("api/mobile/workspace"), planning = try await json("api/planning")
            guard signedIn, !demo, !Task.isCancelled else { return }
            self.workspace = workspace; self.planning = planning
            await PlanNotifications.refresh(snapshot:snapshot, floor:workspace["floor"].number)
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
    func mutate(_ action: String, values: [String:Any], retryingCalendarConflict: Bool = false) async throws {
        guard !demo, snapshot?.viewOnly == false, saving == nil else { throw APIError.message("Sign in with an owner account to make changes.") }
        saving = action
        defer { saving = nil }
        func submit() async throws -> CalendarSnapshot {
            var body = values
            body["revision"] = values["revision"] ?? snapshot?.revision ?? -1
            body["sourceVersion"] = values["sourceVersion"] ?? (snapshot?.sourceVersion.map { $0 as Any } ?? NSNull())
            let result = try await json("api/mobile/"+action,body:body)
            return try JSONDecoder().decode(CalendarSnapshot.self,from:JSONEncoder().encode(result))
        }
        do {
            snapshot = try await submit()
        } catch APIError.conflict(let message) where retryingCalendarConflict {
            let revision = snapshot?.revision
            let sourceVersion = snapshot?.sourceVersion
            await refresh()
            guard let current = snapshot, !current.viewOnly,
                  current.revision != revision || current.sourceVersion != sourceVersion else { throw APIError.conflict(message) }
            snapshot = try await submit()
        }
        error = nil
        await refreshWorkspace()
    }
    func plan(_ action: String, values: [String:Any] = [:]) async throws {
        guard !demo, snapshot?.viewOnly == false, saving == nil, planning != .null else { throw APIError.message("Refresh planning before making changes.") }
        saving = "planning"; defer { saving = nil }
        var body = values
        body["action"] = action; body["revision"] = planning["revision"].number
        body["calendarRevision"] = planning["calendarRevision"].number; body["sourceVersion"] = planning["sourceVersion"].any
        planning = try await json("api/planning",body:body)
    }
    func showDemo() { demo = true; snapshot = .demo; signedIn = true; error = nil }
    func logout() async {
        loginSpendingSync?.cancel()
        loginSpendingSync = nil
        spendingSyncInProgress = false
        if !demo { _ = try? await request("logout",method:"POST") }
        PlanNotifications.clear(); planning = .null; workspace = .null; snapshot = nil; signedIn = false; demo = false; error = nil; notice = nil
        await SessionVault.clear()
    }
}
