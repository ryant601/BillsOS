import SwiftUI
import UserNotifications
import UIKit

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

enum NotificationSample: String, CaseIterable, Identifiable, Hashable {
    case today = "Today’s payments", tomorrow = "Tomorrow’s bills", cushion = "Cash cushion"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return "BillsOS · Sample daily summary"
        case .tomorrow: return "BillsOS · Sample bill reminder"
        case .cushion: return "BillsOS · Sample cash outlook"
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
    @State private var sample = NotificationSample.today
    @State private var permission = UNAuthorizationStatus.notDetermined
    @State private var sending = false
    @State private var message: String?
    private let center = UNUserNotificationCenter.current()
    private var permissionLabel: String {
        switch permission {
        case .authorized: return "Allowed"
        case .provisional, .ephemeral: return "Quiet delivery"
        case .denied: return "Off in iPhone Settings"
        default: return "Not requested yet"
        }
    }
    var body: some View {
        ZStack {
            Theme.background
            Form {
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
                    Text("You can lock your phone or switch apps, then tap the notification to open Calendar. Focus and notification settings may silence it.").font(.footnote).foregroundStyle(.secondary)
                    if let message { Text(message).font(.footnote) }
                    Button("Clear preview alerts", systemImage:"bell.slash") {
                        center.removePendingNotificationRequests(withIdentifiers:["billsos-preview"])
                        center.removeDeliveredNotifications(withIdentifiers:["billsos-preview"])
                        message = "Preview alerts cleared."
                    }
                }
                Section("Permission") {
                    LabeledContent("Notifications", value:permissionLabel)
                    if let url = URL(string:UIApplication.openSettingsURLString) {
                        Link("Open iPhone Settings", destination:url)
                    }
                }
            }.scrollContentBackground(.hidden)
        }.navigationTitle("Notifications")
        .task { await updatePermission() }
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
            guard permission == .authorized || permission == .provisional || permission == .ephemeral else {
                message = "Allow BillsOS notifications in iPhone Settings, then try again."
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
