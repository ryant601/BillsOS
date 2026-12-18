import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct AlertReview: Identifiable {
    let id = UUID()
    let kind: String
    let date: String
}

@MainActor final class NotificationRoute: ObservableObject {
    static let shared = NotificationRoute()
    @Published var tab = AppTab.thisWeek
    @Published var date: String?
    @Published var review: AlertReview?
    @Published var requestID: String?
    func open(_ info: [AnyHashable: Any]) {
        guard let destination = info["destination"] as? String, ["calendar","suggestions"].contains(destination) else { return }
        let kind = info["kind"] as? String ?? ""
        review = nil
        if ["daily","weekly","relief"].contains(kind), let day = info["date"] as? String {
            review = AlertReview(kind:kind,date:day)
        }
        date = info["date"] as? String
        requestID = UUID().uuidString
        tab = .calendar
    }
}

#if os(iOS)
final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { @MainActor in await LiveAlerts.shared.received(token) }
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in LiveAlerts.shared.failed() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        Task { @MainActor in
            NotificationRoute.shared.open(info)
            completionHandler()
        }
    }
}

#endif
@MainActor final class LiveAlerts: ObservableObject {
    static let shared = LiveAlerts()
    private static let key = "spareday.liveAlerts"
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "spareday.liveAlerts")
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var options = UserDefaults.standard.dictionary(forKey:"spareday.pushOptions") as? [String:Bool] ?? [:]
    func update(_ name: String, value: Bool, store: BillsStore) async {
        guard enabled, !busy, !store.demo else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await store.json("api/mobile/push",body:["action":"preferences",name:value])
            guard enabled, store.signedIn else { return }
            options[name] = value
            UserDefaults.standard.set(options,forKey:"spareday.pushOptions")
            status = "Saved on this device."
        } catch { status = RequestFeedback.message(error) }
    }
    private weak var store: BillsStore?
    private var registered = false
    private var attempt = 0

    func restore(_ store: BillsStore) {
        guard enabled, !registered, !busy, !store.demo, store.snapshot?.viewOnly == false else { return }
        register(store)
    }
    func register(_ store: BillsStore) {
        guard !busy, store.signedIn, !store.demo else { return }
        self.store = store
        busy = true
        status = "Connecting to Apple…"
        attempt += 1
        let ticket = attempt
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #else
        NSApplication.shared.registerForRemoteNotifications()
        #endif
        Task {
            try? await Task.sleep(for: .seconds(30))
            if ticket == attempt && busy { failed() }
        }
    }
    func failed() {
        guard busy else { return }
        busy = false
        status = "Couldn’t register with Apple. Check your connection and try again."
    }
    func received(_ data: Data) async {
        guard let store, store.signedIn, !store.demo, enabled || busy else { return }
        attempt += 1
        let ticket = attempt
        busy = true
        defer { if ticket == attempt { busy = false } }
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "mac"
        #endif
        do {
            let token = data.map { String(format:"%02x", $0) }.joined()
            var registration: [String:Any] = ["action":"enable","platform":platform,"token":token]
            for (name,value) in options { registration[name] = value }
            _ = try await store.json("api/mobile/push",body:registration)
            guard ticket == attempt, store.signedIn else { return }
            registered = true
            enabled = true
            UserDefaults.standard.set(true,forKey:Self.key)
            status = "Connected on this device."
        } catch { status = RequestFeedback.message(error) }
    }
    func perform(_ action: String, store: BillsStore) async {
        guard !busy, !store.demo else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await store.json("api/mobile/push", body:["action":action])
            if action == "disable" { reset() }
            else { status = "Apple accepted the test. Check Notification Center." }
        } catch { status = RequestFeedback.message(error) }
    }
    func reset() {
        attempt += 1
        store = nil
        busy = false
        registered = false
        enabled = false
        status = ""
        options = [:]
        UserDefaults.standard.removeObject(forKey:"spareday.pushOptions")
        UserDefaults.standard.removeObject(forKey:Self.key)
        #if os(iOS)
        UIApplication.shared.unregisterForRemoteNotifications()
        #else
        NSApplication.shared.unregisterForRemoteNotifications()
        #endif
    }
}

struct AlertReviewSheet: View {
    let alert: AlertReview
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: BillsStore
    private var days: [CashDay] {
        guard let days = store.snapshot?.days, let start = days.firstIndex(where:{ $0.date == alert.date }) else { return [] }
        return Array(days.dropFirst(start).prefix(alert.kind == "weekly" ? 7 : 1))
    }
    private func outstanding(_ day: CashDay) -> [Payment] {
        day.items.filter { item in
            item.canComplete && item.amount < 0 && item.incomeSource != true && !item.completed &&
            item.name.range(of: #"transfer|fund(ing)? (the )?(everyday )?spending|sweep|reconciliation|balance adjustment"#,
                            options:[.regularExpression,.caseInsensitive]) == nil
        }
    }
    var body: some View {
        NavigationStack {
            Group {
                if alert.kind == "relief" {
                    SuggestionsView(reliefOnly:true)
                } else {
                    List {
                        if days.isEmpty {
                            Text("Calendar unavailable for this date.")
                        } else if days.allSatisfy({ outstanding($0).isEmpty }) {
                            Label("You’re all caught up for this period.",systemImage:"checkmark.circle")
                        }
                        ForEach(days) { day in
                            let items = outstanding(day)
                            if !items.isEmpty {
                                Section(Dates.label(day.date)) {
                                    ForEach(items) { payment in PaymentRow(payment:payment) }
                                }
                            }
                        }
                    }
                    .navigationTitle(alert.kind == "weekly" ? "Bills for the week" : "Bills due")
                    .task { await store.refresh() }
                }
            }
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() } } }
        }.billsSheetSize()
    }
}

enum NotificationSample: String, CaseIterable, Identifiable, Hashable {
    case today = "Today’s payments", tomorrow = "Tomorrow’s bills", cushion = "Cash cushion"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return "Spareday · Sample daily summary"
        case .tomorrow: return "Spareday · Sample bill reminder"
        case .cushion: return "Spareday · Sample cash outlook"
        }
    }
    var body: String {
        switch self {
        case .today: return "You have 2 scheduled payments today. Tap to review your calendar."
        case .tomorrow: return "A household bill is scheduled for tomorrow. Tap to review your calendar."
        case .cushion: return "Projected cash falls below your chosen cushion this week. Tap to review your calendar."
        }
    }
}

struct NotificationSettingsView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @AppStorage(PlanNotifications.key) private var reminders = false
    @ObservedObject private var live = LiveAlerts.shared
    @AppStorage("spareday.evening") private var evening = true
    @AppStorage("spareday.morning") private var morning = false
    @AppStorage("spareday.cushion") private var cushion = true
    @AppStorage("spareday.am") private var am = 8
    @AppStorage("spareday.pm") private var pm = 18
    @State private var upcoming = ""
    @State private var sample = NotificationSample.today
    @State private var permission = UNAuthorizationStatus.notDetermined
    @State private var sending = false
    @State private var message: String?
    private let center = UNUserNotificationCenter.current()
    private var permissionLabel: String {
        switch permission {
        case .authorized: return "Allowed"
        case .provisional: return "Quiet delivery"
        #if os(iOS)
        case .ephemeral: return "Quiet delivery"
        #endif
        case .denied: return "Off in system settings"
        default: return "Not requested yet"
        }
    }
    var body: some View {
        ZStack {
            AppBackground()
            Form {
                if !store.demo && store.snapshot?.viewOnly == false { pushSection }
                Section("Calendar reminders") {
                    Toggle("Remind me on this device",isOn:$reminders)
                    if reminders {
                        Toggle("Tomorrow’s payments",isOn:$evening)
                        if evening {
                            Picker("Evening",selection:$pm) {
                                ForEach(16...21,id:\.self) { Text("\($0-12) PM").tag($0) }
                            }
                        }
                        if !live.enabled { Toggle("Payments due today",isOn:$morning) }
                        Toggle("Below cushion tomorrow",isOn:$cushion)
                        if (morning && !live.enabled) || cushion {
                            Picker("Morning",selection:$am) {
                                ForEach(6...11,id:\.self) { Text("\($0) AM").tag($0) }
                            }
                        }
                        Text("Times are Eastern. Reminders use the next 14 days of your calendar and update when you refresh this device.").font(.footnote).foregroundStyle(.secondary)
                        Text(upcoming).font(.footnote)
                    }
                }
                Section("Preview an alert") {
                    Picker("Example", selection:$sample) {
                        ForEach(NotificationSample.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Text(sample.title).font(.headline)
                    Text(sample.body).foregroundStyle(.secondary)
                    Button {
                        Task { await sendPreview() }
                    } label: {
                        Label(sending ? "Scheduling…" : "Send preview in 10 seconds", systemImage:"bell.and.waves.left.and.right")
                    }.disabled(sending)
                    Text("You can switch apps, then tap the notification to open Calendar. Focus and notification settings may silence it.").font(.footnote).foregroundStyle(.secondary)
                    if let message { Text(message).font(.footnote) }
                    Button("Clear preview alerts", systemImage:"bell.slash") {
                        center.removePendingNotificationRequests(withIdentifiers:["billsos-preview"])
                        center.removeDeliveredNotifications(withIdentifiers:["billsos-preview"])
                        message = "Preview alerts cleared."
                    }
                }
                Section("Permission") {
                    LabeledContent("Notifications", value:permissionLabel)
                    #if os(iOS)
                    if let url = URL(string:UIApplication.openSettingsURLString) {
                        Link("Open iPhone Settings", destination:url)
                    }
                    #else
                    Text("Change permission in System Settings → Notifications → Spareday.").font(.footnote)
                    #endif
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }.navigationTitle("Notifications")
        .task { await updatePermission(); await showUpcoming() }
        .onChange(of:live.enabled) { _, _ in if reminders { Task { await reschedule() } } }
        .onChange(of:[am,pm,evening ? 1:0,morning ? 1:0,cushion ? 1:0]) { _, _ in
            Task { await reschedule() }
        }
        .onChange(of:reminders) { _, next in
            Task {
                if next {
                    do {
                        if await center.notificationSettings().authorizationStatus == .notDetermined { _ = try await center.requestAuthorization(options:[.alert,.sound]) }
                        await updatePermission()
                        guard NotificationPermission.allowed(permission) else { reminders = false; message = "Allow notifications in system settings first."; return }
                        await reschedule()
                    } catch { reminders = false; message = RequestFeedback.message(error) }
                } else { await PlanNotifications.stopReminders() }
            }
        }
        .onChange(of:phase) { _, next in
            if next == .active { Task { await updatePermission(); await showUpcoming() } }
        }
    }
    private func pushOption(_ title: String, _ key: String) -> some View {
        Toggle(title, isOn:Binding(get:{ live.options[key] ?? (key != "names" && key != "paidAmounts") }, set:{ value in
            Task { await live.update(key,value:value,store:store) }
        }))
    }
    private var pushSection: some View {
        Section("Calendar push alerts") {
            Text("Uses your saved calendar. Times are Eastern.").font(.footnote).foregroundStyle(.secondary)
            if live.enabled {
                pushOption("Monday outlook · 7 AM","weekly")
                pushOption("Today’s bills · 7:30 AM","daily")
                pushOption("Celebrate bills marked paid","paid")
                pushOption("Cash flow ideas · 8 AM","relief")
                pushOption("Show bill names on the lock screen","names")
                pushOption("Show amounts in paid alerts","paidAmounts")
                Text("Paid alerts can show the bill name and amount on this device’s lock screen.").font(.footnote).foregroundStyle(.secondary)
                Text("Ideas open Plan ahead for review. Marking a bill paid records a checkmark and never sends money.").font(.footnote).foregroundStyle(.secondary)
                Button("Send a test push") { Task { await live.perform("test",store:store) } }
                Button("Turn off push",role:.destructive) { Task { await live.perform("disable",store:store) } }
            } else {
                Text("Get weekly and daily bill summaries, paid confirmations, cash flow ideas and calendar changes.").font(.footnote)
                Button("Enable push on this device") { Task { await enablePush() } }
            }
            if !live.status.isEmpty { Text(live.status).font(.footnote) }
        }.disabled(live.busy)
    }
    private func enablePush() async {
        do {
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options:[.alert,.sound])
            }
            await updatePermission()
            guard NotificationPermission.allowed(permission) else { message = "Allow notifications in system settings first."; return }
            live.register(store)
        } catch { message = RequestFeedback.message(error) }
    }
    private func reschedule() async {
        guard !store.demo else { return }
        await PlanNotifications.refresh(snapshot:store.snapshot,floor:store.workspace["floor"].number)
        await showUpcoming()
    }
    private func showUpcoming() async {
        let requests = await center.pendingNotificationRequests()
        let dates = requests.filter { $0.identifier.hasPrefix("billsos-plan-") }
            .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        if let next = dates.min() {
            upcoming = "\(dates.count) scheduled · Next \(next.formatted(date:.abbreviated,time:.shortened)) local time"
        } else { upcoming = "No upcoming reminders scheduled." }
    }
    private func updatePermission() async {
        permission = await center.notificationSettings().authorizationStatus
    }
    private func sendPreview() async {
        sending = true
        defer { sending = false }
        do {
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options:[.alert, .sound])
            }
            await updatePermission()
            guard NotificationPermission.allowed(permission) else {
                message = "Allow Spareday notifications in system settings, then try again."
                return
            }
            let content = UNMutableNotificationContent()
            content.title = sample.title
            content.body = sample.body
            content.sound = .default
            content.userInfo = ["destination":"calendar", "date":store.demo ? "2027-03-10" : Dates.today]
            let request = UNNotificationRequest(identifier:"billsos-preview", content:content, trigger:UNTimeIntervalNotificationTrigger(timeInterval:10, repeats:false))
            try await center.add(request)
            message = "Sample alert scheduled for 10 seconds from now. Tap it to open Calendar."
        } catch {
            message = "Could not schedule the preview: \(RequestFeedback.message(error))"
        }
    }
}

// Local reminders need no APNs account. Rebuild only after a successful calendar refresh.
@MainActor enum PlanNotifications {
    static let key = "billsos-plan-reminders"
    private static var generation = 0
    private static var suspended = false
    static func stopReminders() async {
        generation += 1
        let version = generation
        let center = UNUserNotificationCenter.current()
        let requests = await center.pendingNotificationRequests()
        guard version == generation else { return }
        center.removePendingNotificationRequests(withIdentifiers:requests.filter { $0.identifier.hasPrefix("billsos-plan-") }.map(\.identifier))
    }
    static func clear() {
        LiveAlerts.shared.reset()
        generation += 1; suspended = true
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests(); center.removeAllDeliveredNotifications()
    }
    static func refresh(snapshot: CalendarSnapshot?, floor: Double) async {
        generation += 1; let version = generation
        guard UserDefaults.standard.bool(forKey:key), let snapshot else { return }
        suspended = false
        let center = UNUserNotificationCenter.current(),settings = await center.notificationSettings()
        guard generation == version, !suspended, NotificationPermission.allowed(settings.authorizationStatus) else { return }
        let requests = await center.pendingNotificationRequests()
        guard generation == version, !suspended else { return }
        center.removePendingNotificationRequests(withIdentifiers:requests.filter { $0.identifier.hasPrefix("billsos-plan-") }.map(\.identifier))
        var calendar = Calendar(identifier:.gregorian); calendar.timeZone = TimeZone(identifier:"America/New_York")!
        let now = Date(),end = calendar.date(byAdding:.day,value:14,to:now) ?? now
        let prefs = UserDefaults.standard
        let am = prefs.object(forKey:"spareday.am") as? Int ?? 8
        let pm = prefs.object(forKey:"spareday.pm") as? Int ?? 18
        for day in snapshot.days {
            guard generation == version, !suspended else { return }
            let date = Dates.date(day.date)
            guard date >= calendar.startOfDay(for:now),date <= end else { continue }
            let unpaid = day.items.filter { $0.amount < 0 && !$0.completed }
            if !unpaid.isEmpty {
                if !LiveAlerts.shared.enabled, prefs.bool(forKey:"spareday.morning"),
                   let fire = calendar.date(bySettingHour:am,minute:0,second:0,of:date), fire > now {
                    await add(id:"billsos-plan-today-"+day.date,title:"Today’s payments",body:"You have \(unpaid.count) scheduled payment\(unpaid.count == 1 ? "" : "s") to review today.",date:day.date,fire:fire,calendar:calendar,center:center,version:version)
                }
                guard generation == version, (prefs.object(forKey:"spareday.evening") as? Bool ?? true) else { continue }
                let fireDay = calendar.date(byAdding:.day,value:-1,to:date) ?? date
                if let fire = calendar.date(bySettingHour:pm,minute:0,second:0,of:fireDay), fire > now {
                    await add(id:"billsos-plan-bills-"+day.date,title:"Spareday · Upcoming payments",body:"You have \(unpaid.count) scheduled outflow\(unpaid.count == 1 ? "" : "s") tomorrow. Review your latest calendar before paying.",date:day.date,fire:fire,calendar:calendar,center:center,version:version)
                }
            }
        }
        guard generation == version, !suspended else { return }
        if (prefs.object(forKey:"spareday.cushion") as? Bool ?? true), let low = snapshot.days.first(where: { $0.date > Dates.today && Dates.date($0.date) <= end && $0.ending < floor }) {
            let before = calendar.date(byAdding:.day,value:-1,to:Dates.date(low.date)) ?? now
            let proposed = calendar.date(bySettingHour:am,minute:0,second:0,of:before) ?? now
            if proposed > now { await add(id:"billsos-plan-cushion",title:"Spareday · Review your cushion",body:"Your saved forecast has a day below your chosen cushion. Tap to review the outlook.",date:low.date,fire:proposed,calendar:calendar,center:center,version:version) }
        }
    }
    private static func add(id: String,title: String,body: String,date: String,fire: Date,calendar: Calendar,center: UNUserNotificationCenter,version: Int) async {
        guard generation == version, !suspended else { return }
        let content = UNMutableNotificationContent(); content.title = title; content.body = body; content.sound = .default
        content.userInfo = ["destination":"calendar","date":date]
        let parts = calendar.dateComponents([.timeZone,.year,.month,.day,.hour,.minute],from:fire)
        do { try await center.add(UNNotificationRequest(identifier:id,content:content,trigger:UNCalendarNotificationTrigger(dateMatching:parts,repeats:false))); if suspended { center.removePendingNotificationRequests(withIdentifiers:[id]) } }
        catch { /* The settings screen reports system permission; refresh retries scheduling. */ }
    }
}

enum NotificationPermission {
    static func allowed(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional: return true
        #if os(iOS)
        case .ephemeral: return true
        #endif
        default: return false
        }
    }
}
