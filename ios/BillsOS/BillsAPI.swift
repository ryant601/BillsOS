import Foundation
import Security
import Combine
#if os(macOS)
import LocalAuthentication
#endif

#if os(macOS)
private struct MacLogin: Codable, Sendable {
    let username: String
    let password: String

    // Keep protected credentials separate from the restorable session cookie.
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Spareday.mac.saved-login",
         kSecAttrAccount as String: "billsos-production.up.railway.app",
         kSecUseDataProtectionKeychain as String: true]
    }

    static func read() async throws -> MacLogin {
        try await Task.detached(priority: .userInitiated) {
            let context = LAContext()
            context.localizedReason = "Sign in to Spareday on this Mac."
            defer { context.invalidate() }
            var request = query
            request[kSecUseAuthenticationContext as String] = context
            request[kSecReturnData as String] = true
            request[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data,
                  let login = try? JSONDecoder().decode(MacLogin.self, from: data) else {
                if status == errSecItemNotFound { UserDefaults.standard.removeObject(forKey: "macSavedLogin") }
                throw APIError.message("Sign-in didn’t finish. Try Touch ID again or use your Spareday password.")
            }
            return login
        }.value
    }

    func save() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                                .userPresence, nil),
                  let data = try? JSONEncoder().encode(self) else { return false }
            var request = Self.query
            request[kSecAttrAccessControl as String] = access
            request[kSecValueData as String] = data
            return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
        }.value
    }

    static func forget() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }.value
    }
}
#endif

private enum SessionVault {
    private static let queue = DispatchQueue(label: "com.billsos.session-vault", qos: .userInitiated)

    #if os(macOS)
    private static var macSession = MacSession(service:"BillsOS.session.mac",account:"railway-owner-session")
    #else
    private static let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"BillsOS.session",
        kSecAttrAccount as String:"railway-owner-session"
    ]
    #endif

    static func read() async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                #if os(macOS)
                continuation.resume(returning:macSession.read())
                #else
                continuation.resume(returning:readItem(query))
                #endif
            }
        }
    }

    private static func readItem(_ query: [String:Any]) -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary,&value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }

    static func write(_ token: String) async throws -> Bool {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            queue.async {
                #if os(macOS)
                continuation.resume(returning:macSession.write(token))
                #else
                continuation.resume(with:Result {
                    SecItemDelete(query as CFDictionary)
                    let status = addItem(token,query:query)
                    guard status == errSecSuccess else {
                        throw APIError.message("Could not securely save your session (Keychain \(status)).")
                    }
                    return true
                })
                #endif
            }
        }
    }

    private static func addItem(_ token: String,query: [String:Any]) -> OSStatus {
        var request = query
        request[kSecValueData as String] = Data(token.utf8)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(request as CFDictionary,nil)
    }

    static func clear() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                #if os(macOS)
                macSession.clear()
                #else
                SecItemDelete(query as CFDictionary)
                #endif
                continuation.resume()
            }
        }
    }

    #if os(macOS)
    // Accessed only on the vault queue. Local builds without a provisioned
    // Keychain identity can still use the session for the life of the process.
    private struct MacSession {
        let service: String
        let account: String
        private var loaded = false
        private var token: String?

        init(service: String,account: String) {
            self.service = service
            self.account = account
        }

        var skipRestoreKey: String { service+"."+account+".skipRestore" }

        private var query: [String:Any] {
            let authentication = LAContext()
            authentication.interactionNotAllowed = true
            return [
                kSecClass as String:kSecClassGenericPassword,
                kSecAttrService as String:service,
                kSecAttrAccount as String:account,
                kSecUseDataProtectionKeychain as String:true,
                kSecUseAuthenticationContext as String:authentication
            ]
        }

        mutating func read() -> String? {
            if !loaded {
                loaded = true
                if !UserDefaults.standard.bool(forKey:skipRestoreKey) { token = readItem(query) }
            }
            return token
        }

        mutating func write(_ value: String) -> Bool {
            loaded = true
            token = value
            let key = query
            let replacement = [kSecValueData as String:Data(value.utf8)]
            let update = SecItemUpdate(key as CFDictionary,replacement as CFDictionary)
            let persisted = (update == errSecItemNotFound ? addItem(value,query:key) : update) == errSecSuccess
            UserDefaults.standard.set(!persisted,forKey:skipRestoreKey)
            return persisted
        }

        mutating func clear() {
            loaded = true
            token = nil
            // If access is unavailable, suppress restoration of the old cookie on the next launch.
            UserDefaults.standard.set(true,forKey:skipRestoreKey)
            SecItemDelete(query as CFDictionary)
        }
    }

    #if DEBUG
    static func verifyStorage() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                dispatchPrecondition(condition: .notOnQueue(.main))
                continuation.resume(with:Result {
                    let service = "BillsOS.session.mac.self-test"
                    let account = UUID().uuidString
                    var probe = MacSession(service:service,account:account)
                    let value = "synthetic-session-probe"
                    defer {
                        probe.clear()
                        UserDefaults.standard.removeObject(forKey:probe.skipRestoreKey)
                    }
                    let persisted = probe.write(value)
                    var reopened = MacSession(service:service,account:account)
                    if !persisted {
                        // CI uses an ad-hoc signature. Never accept a memory-only result in a provisioned preview.
                        guard Bundle.main.url(forResource: "embedded", withExtension: "provisionprofile", subdirectory: nil) == nil,
                              !FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile").path) else {
                            throw APIError.message("Provisioned Mac build could not persist the session.")
                        }
                        FileHandle.standardOutput.write(Data("Ad-hoc preview: persistent Keychain test skipped; checking memory only.\n".utf8))
                    }
                    guard probe.read() == value, reopened.read() == (persisted ? value : nil) else {
                        throw APIError.message("Mac session storage could not be verified.")
                    }
                    probe.clear()
                    reopened = MacSession(service:service,account:account)
                    guard probe.read() == nil, reopened.read() == nil else {
                        throw APIError.message("Mac session storage did not clear the test session.")
                    }
                })
            }
        }
    }
    #endif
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
    #if os(macOS)
    private var restoring = false
    @Published var keychainWarning: String?
    @Published var offerSavedLogin = false
    @Published private(set) var readingLogin = false
    var justVerifiedLogin = false

    func forgetLogin() async -> Bool {
        offerSavedLogin = false
        guard await MacLogin.forget() else { return false }
        UserDefaults.standard.removeObject(forKey: "macSavedLogin")
        return true
    }

    func signInWithMac() async {
        guard !signedIn, !readingLogin, !loading, !demo else { return }
        offerSavedLogin = false
        readingLogin = true
        defer { readingLogin = false }
        error = nil
        do {
            let login = try await MacLogin.read()
            guard !Task.isCancelled, !signedIn, !demo,
                  UserDefaults.standard.bool(forKey: "macSavedLogin") else { return }
            await loginWithCredentials(username: login.username, password: login.password, remember: false, verified: true)
        } catch { if let failure = RequestFeedback.refresh(error) { self.error = failure } }
    }
    #endif
    @Published private(set) var sharedMember = false
    @Published var signedIn = false
    @Published var loading = false
    @Published var saving: String?
    @Published var snapshot: CalendarSnapshot?
    @Published var error: String?
    @Published var demo = false
    @Published var notice: String?
    @Published var workspace: JSONValue = .null
    @Published var planning: JSONValue = .null
    @Published var depositRevision = 0
    @Published var bankLinkRevision = 0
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
    private func request(_ path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json", useSession: Bool = true) async throws -> (Data,HTTPURLResponse) {
        var request = URLRequest(url:URL(string:path,relativeTo:Self.base)!.absoluteURL)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(contentType,forHTTPHeaderField:"Content-Type")
        if useSession, let token = await SessionVault.read() { request.setValue("billsos_session=\(token)",forHTTPHeaderField:"Cookie") }
        try Task.checkCancellation()
        let (data,response) = try await session.data(for:request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw APIError.message("Could not reach Spareday.") }
        if http.statusCode == 401 {
            PlanNotifications.clear()
            planning = .null
            workspace = .null
            #if os(macOS)
            let expired = signedIn && useSession && path != "logout" && !readingLogin
            justVerifiedLogin = false
            #endif
            signedIn = false
            snapshot = nil
            await SessionVault.clear()
            #if os(macOS)
            if expired || (path == "api/session" && restoring) { offerSavedLogin = true }
            #endif
            throw APIError.message("Please sign in again.")
        }
        if !(200...399).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(APIMessage.self,from:data).error) ?? "Spareday could not complete this request."
            throw http.statusCode == 409 ? APIError.conflict(message) : APIError.message(message)
        }
        return (data,http)
    }
    func restore() async {
        guard !loading else { return }
        #if os(macOS)
        restoring = true
        defer { restoring = false; if !signedIn && error == nil { offerSavedLogin = true } }
        #endif
        loading = true
        defer { loading = false }
        guard await SessionVault.read() != nil else { return }
        do {
            let (data,_) = try await request("api/session")
            let info = try JSONDecoder().decode(SessionInfo.self,from:data)
            sharedMember = info.sharedMember == true
            signedIn = info.authenticated
            #if os(macOS)
            guard signedIn else {
                await SessionVault.clear()
                offerSavedLogin = true
                return
            }
            #endif
            bankOwner = info.authenticated && info.role == "owner"
            refreshLinkedAccounts(includeRetirement: true)
            await refresh()
        } catch { self.error = RequestFeedback.refresh(error) }
    }
    func login(username: String, password: String, remember: Bool = false) async {
        #if os(macOS)
        guard !readingLogin else { return }
        offerSavedLogin = false
        #endif
        await loginWithCredentials(username: username, password: password, remember: remember, verified: false)
    }

    private func loginWithCredentials(username: String, password: String, remember: Bool, verified: Bool) async {
        guard !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters:.alphanumerics) ?? "" }
            let body = Data("username=\(encode(username))&password=\(encode(password))".utf8)
            let (_,response) = try await request("login",method:"POST",body:body,contentType:"application/x-www-form-urlencoded",useSession:false)
            let fields = response.allHeaderFields.reduce(into:[String:String]()) { result,pair in result[String(describing:pair.key)] = String(describing:pair.value) }
            guard let cookie = HTTPCookie.cookies(withResponseHeaderFields:fields,for:Self.base).first(where:{$0.name == "billsos_session"}) else { throw APIError.message("Sign-in failed. Check your username and password.") }
            let persisted = try await SessionVault.write(cookie.value)
            let (data,_) = try await request("api/session")
            let info = try JSONDecoder().decode(SessionInfo.self,from:data)
            #if os(macOS)
            keychainWarning = nil
            if info.authenticated && !verified {
                let defaults = UserDefaults.standard
                if remember || defaults.bool(forKey: "macSavedLogin") {
                    let removed = await forgetLogin()
                    if !removed {
                        keychainWarning = defaults.bool(forKey: "macSavedLogin")
                            ? "The previous login may still be saved. Use Forget saved login in Settings → Privacy."
                            : "Keychain access failed. In Xcode, select your development team under SparedayMac → Signing & Capabilities, then run again."
                    } else if remember {
                        if await MacLogin(username: username, password: password).save() {
                            defaults.set(true, forKey: "billsos-app-lock")
                            defaults.set(true, forKey: "macSavedLogin")
                        } else {
                            keychainWarning = "Keychain couldn’t save the login. Check that SparedayMac uses your Apple Development team in Xcode."
                        }
                    }
                }
            }
            justVerifiedLogin = verified && info.authenticated
            #endif
            sharedMember = info.sharedMember == true
            signedIn = info.authenticated
            #if os(macOS)
            if signedIn && !persisted && !UserDefaults.standard.bool(forKey: "macSavedLogin") && keychainWarning == nil {
                keychainWarning = "You’ll need your Spareday password again after quitting. In Xcode, select your development team under SparedayMac → Signing & Capabilities and run again."
            }
            #else
            _ = persisted
            #endif
            bankOwner = info.authenticated && info.role == "owner"
            refreshLinkedAccounts(includeRetirement: true)
            await refresh()
        } catch { self.error = RequestFeedback.message(error) }
    }
    private var bankOwner = false
    private var lastBankCheck: Date?

    // Coalesce quick activation events. The server enforces the per-bank cooldown across devices.
    func refreshLinkedAccounts(includeRetirement: Bool = false) {
        guard signedIn, bankOwner, !demo, !spendingSyncInProgress else { return }
        if !includeRetirement, let lastBankCheck, Date().timeIntervalSince(lastBankCheck) < 5 { return }
        lastBankCheck = Date()
        spendingSyncInProgress = true
        loginSpendingSync = Task {
            defer {
                if !Task.isCancelled { spendingSyncInProgress = false }
            }
            guard !Task.isCancelled, signedIn, !demo else { return }
            // One check per linked bank covers both bills and spending, across devices.
            if let overview = try? await json("api/bank/overview") {
                let targets = overview["accounts"].list.filter {
                    $0["authorized"].flag && (["6189", "3829"].contains($0["mask"].text) || $0["id"] == overview["selectedAccountId"])
                }
                for id in Set(targets.map { $0["connectionId"].text }) where !id.isEmpty {
                    guard !Task.isCancelled, signedIn, !demo else { return }
                    _ = try? await json("api/bank/balance", body:["connectionId":id,"automatic":true])
                }
            }
            guard !Task.isCancelled, signedIn, !demo else { return }
            let spending = try? await json("api/bank/sync-on-login", body: [:])
            guard signedIn, !demo, !Task.isCancelled else { return }
            let bills = try? await json("api/bank/sync-on-login", body: ["role":"bills"])
            guard signedIn, !demo, !Task.isCancelled else { return }
            if spending?["changed"].flag == true || bills?["changed"].flag == true { await refresh() }
            guard includeRetirement, signedIn, !Task.isCancelled else { return }
            _ = try? await json("api/retirement", body: ["action":"refresh"])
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
            if !Task.isCancelled { self.error = RequestFeedback.refresh(error) }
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
        } catch { self.error = RequestFeedback.message(error) }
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
        let result = try await ResponseDecoder.decode(JSONValue.self, from: data)
        if ["api/bank/sync","api/bank/transaction","api/bank/link/finish","api/bank/select","api/bank/disconnect"].contains(path) ||
            (path == "api/bank/sync-on-login" && result["changed"].flag) {
            depositRevision += 1
        }
        return result
    }
    func refreshWorkspace() async {
        guard !demo, signedIn else { return }
        do {
            let workspace = try await json("api/mobile/workspace"), planning = try await json("api/planning")
            guard signedIn, !demo, !Task.isCancelled else { return }
            self.workspace = workspace; self.planning = planning
            LiveAlerts.shared.restore(self)
            await PlanNotifications.refresh(snapshot:snapshot, floor:workspace["floor"].number)
        } catch {
            if !Task.isCancelled { self.error = RequestFeedback.refresh(error) }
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
        bankOwner = false
        lastBankCheck = nil
        loginSpendingSync?.cancel()
        loginSpendingSync = nil
        spendingSyncInProgress = false
        #if os(macOS)
        justVerifiedLogin = false
        offerSavedLogin = false
        let removed = demo ? true : await forgetLogin()
        #endif
        if !demo { _ = try? await request("logout",method:"POST") }
        PlanNotifications.clear(); planning = .null; workspace = .null; snapshot = nil; signedIn = false; demo = false; error = nil; notice = nil
        await SessionVault.clear()
        #if os(macOS)
        offerSavedLogin = false
        if !removed { error = "Signed out, but Keychain couldn’t remove the saved login. Try Forget saved login." }
        #endif
    }
}
