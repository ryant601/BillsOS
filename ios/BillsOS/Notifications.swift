import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor final class NotificationRoute: ObservableObject {
    static let shared = NotificationRoute()
    @Published var tab = AppTab.thisWeek
    @Published var date: String?
    @Published var requestID: String?
    func open(_ info: [AnyHashable: Any]) {
        guard info["destination"] as? String == "calendar" else { return }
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
                Section("Calendar reminders") {
                    Toggle("Remind me on this device",isOn:$reminders)
                    Text("Schedules tomorrow’s outflows and a cash-cushion alert from your latest calendar. Open Spareday regularly: changes made elsewhere cannot update these reminders until this device refreshes. These are local reminders; live push is not connected yet.").font(.footnote).foregroundStyle(.secondary)
                    if reminders { Text("A successful refresh replaces the next 14 days of reminders. Notification text omits account names and amounts.").font(.caption) }
                }
                Section {
                    Label("Notification preview", systemImage:"bell.badge")
                    Text("Try the banner, sound, and tap-to-open experience with sample alerts. These examples do not use or change your bills.")
                    Text("Live push alerts are not connected yet. This preview schedules one alert on this device.").font(.footnote).foregroundStyle(.secondary)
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
            }.scrollContentBackground(.hidden)
        }.navigationTitle("Notifications")
        .task { await updatePermission() }
        .onChange(of:reminders) { _, next in
            Task {
                if next {
                    do {
                        if await center.notificationSettings().authorizationStatus == .notDetermined { _ = try await center.requestAuthorization(options:[.alert,.sound]) }
                        await updatePermission()
                        guard NotificationPermission.allowed(permission) else { reminders = false; message = "Allow notifications in system settings first."; return }
                        await PlanNotifications.refresh(snapshot:store.snapshot,floor:store.workspace["floor"].number)
                    } catch { reminders = false; message = error.localizedDescription }
                } else { PlanNotifications.clear() }
            }
        }
        .onChange(of:phase) { _, next in
            if next == .active { Task { await updatePermission() } }
        }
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
            message = "Could not schedule the preview: \(error.localizedDescription)"
        }
    }
}

// Local reminders need no APNs account. Rebuild only after a successful calendar refresh.
@MainActor enum PlanNotifications {
    static let key = "billsos-plan-reminders"
    private static var generation = 0
    private static var suspended = false
    static func clear() {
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
        for day in snapshot.days {
            guard generation == version, !suspended else { return }
            let date = Dates.date(day.date)
            guard date >= calendar.startOfDay(for:now),date <= end else { continue }
            let unpaid = day.items.filter { $0.amount < 0 && !$0.completed }
            if !unpaid.isEmpty {
                let fireDay = calendar.date(byAdding:.day,value:-1,to:date) ?? date
                if let fire = calendar.date(bySettingHour:18,minute:0,second:0,of:fireDay), fire > now {
                    await add(id:"billsos-plan-bills-"+day.date,title:"Spareday · Upcoming payments",body:"You have \(unpaid.count) scheduled outflow\(unpaid.count == 1 ? "" : "s") tomorrow. Review your latest calendar before paying.",date:day.date,fire:fire,calendar:calendar,center:center,version:version)
                }
            }
        }
        guard generation == version, !suspended else { return }
        if let low = snapshot.days.first(where: { $0.date > Dates.today && Dates.date($0.date) <= end && $0.ending < floor }) {
            let before = calendar.date(byAdding:.day,value:-1,to:Dates.date(low.date)) ?? now
            let proposed = calendar.date(bySettingHour:9,minute:0,second:0,of:before) ?? now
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
