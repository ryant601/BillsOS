import SwiftUI
import AppKit
import UserNotifications

@main struct BillsOSMacApp: App {
    @NSApplicationDelegateAdaptor(MacNotificationDelegate.self) private var delegate
    @StateObject private var store = BillsStore()
    @State private var spendingActivity = MacSpendingActivity()
    @Environment(\.scenePhase) private var phase
    @AppStorage("billsos-app-lock") private var locked = false
    var body: some Scene {
        WindowGroup("Spareday") {
            Group {
                if let width = MacPreview.bonusWidth {
                    Group {
                        if store.demo { NavigationStack { DebtPlannerView(bonus: true) } }
                        else { ProgressView() }
                    }.frame(width: width, height: 680)
                } else if store.signedIn {
                    AppLockView {
                        MacWorkspaceView()
                            .environment(spendingActivity)
                            .onDisappear { spendingActivity.request = nil }
                    }
                }
                else { LoginView().frame(maxWidth:620,maxHeight:.infinity).frame(maxWidth:.infinity,maxHeight:.infinity).background(AppBackground()) }
            }
            .environmentObject(store)
            .frame(minWidth: MacPreview.bonusWidth ?? 1000, minHeight: 620)
            .task { if MacPreview.enabled {
                    #if DEBUG
                    do { try await BillsStore.verifySessionStorage(); FileHandle.standardOutput.write(Data("BillsOS Mac session storage check passed\n".utf8)) }
                    catch { preconditionFailure(error.localizedDescription) }
                    #endif
                    store.showDemo()
                } else if !store.signedIn { await store.restore() } }
            .alert("Spareday couldn’t save your sign-in", isPresented: Binding(
                get: { store.keychainWarning != nil },
                set: { if !$0 { store.keychainWarning = nil } }
            )) {
                Button("OK") { store.keychainWarning = nil }
            } message: {
                Text(store.keychainWarning ?? "")
            }
            .onOpenURL { url in
                guard url.scheme == "billsos-mac" else { return }
                if url.host == "bank-link-complete", url.path.isEmpty { NotificationRoute.shared.tab = .spending }
                if url.host == "calendar" {
                    let date = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name == "date"})?.value ?? Dates.today
                    NotificationRoute.shared.open(["destination":"calendar","date":date])
                }
            }
            .overlay { if locked && phase != .active { AppBackground().overlay(Text("Spareday").font(.largeTitle.bold())) } }
            .modifier(AppAppearanceStyle())
        }
        .windowResizability(MacPreview.bonusWidth == nil ? .automatic : .contentSize)
        .defaultSize(width: MacPreview.bonusWidth ?? 1400, height: MacPreview.bonusWidth == nil ? 920 : 680)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Show Running App in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
            }
            CommandGroup(replacing:.newItem) {
                Button("New one-time expense…") { NotificationCenter.default.post(name:.init("BillsOS.newExpense"),object:nil) }.keyboardShortcut("n").disabled(!store.signedIn || store.demo || store.snapshot?.viewOnly != false)
            }
            CommandMenu("Plan") {
                Button("Refresh shared data") { Task { await store.refresh() } }.keyboardShortcut("r").disabled(!store.signedIn || store.demo)
            }
        }
        Window("Spending Activity",id:MacSpendingActivity.windowID) {
            MacSpendingActivityWindow(activity:spendingActivity)
                .environmentObject(store)
                .modifier(AppAppearanceStyle())
        }
        .defaultSize(width:1160,height:720)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
        Settings {
            MacSettingsView()
                .environmentObject(store)
                .frame(minWidth: 420, idealWidth: 620, minHeight: 360, idealHeight: 650)
                .modifier(AppAppearanceStyle())
        }
    }
}
final class MacNotificationDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // Load the running bundle’s icon directly when switching between Xcode products.
        if let url = Bundle.main.url(forResource: "MacAppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
        if MacPreview.enabled { NSApplication.shared.activate() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter,willPresent notification: UNNotification,withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions)->Void) { completionHandler([.banner,.sound,.list]) }
    func userNotificationCenter(_ center: UNUserNotificationCenter,didReceive response: UNNotificationResponse,withCompletionHandler completionHandler: @escaping ()->Void) {
        let info = response.notification.request.content.userInfo
        Task { @MainActor in NotificationRoute.shared.open(info); NSApplication.shared.activate(); completionHandler() }
    }
}
private enum MacSection: String, CaseIterable, Identifiable {
    case week, calendar, spending, debt, plan, manage, reports, settings
    var id: String { rawValue }
    var title: String { switch self { case .week: return "This Week"; case .calendar: return "Bills Calendar"; case .spending: return "Spending"; case .debt: return "Debt"; case .plan: return "Your plan"; case .manage: return "Manage"; case .reports: return "Reports"; case .settings: return "Settings" } }
    var icon: String { switch self { case .week: return "calendar.badge.clock"; case .calendar: return "calendar"; case .spending: return "cart.fill"; case .debt: return "creditcard"; case .plan: return "leaf"; case .manage: return "slider.horizontal.3"; case .reports: return "chart.bar.xaxis"; case .settings: return "gearshape" } }
}
struct MacWorkspaceView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @ObservedObject private var route = NotificationRoute.shared
    @State private var section: MacSection? = .week
    @State private var newItem: AddItemKind?
    private func destination(_ item: MacSection) -> some View {
        Label {
            Text(item.title).font(.body.weight(section == item ? .semibold : .regular)).foregroundStyle(theme.paper)
        } icon: {
            Image(systemName: item.icon).foregroundStyle(theme.highlight)
        }
        .padding(.vertical, 6).tag(item)
    }

    var body: some View {
        NavigationSplitView {
            List(selection:$section) {
                Section {
                    ForEach(MacSection.allCases.filter { $0 != .settings }) { item in
                        destination(item)
                    }
                } header: { Text("Your household").foregroundStyle(theme.highlight) }
                Section { destination(.settings) }
                if store.demo { Text("Sample data").font(.caption).foregroundStyle(theme.highlight) }
                else if store.snapshot?.viewOnly == true { Label("View only",systemImage:"eye").font(.caption).foregroundStyle(theme.highlight) }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    Image("SparedayMark").resizable().frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Spareday").font(.system(size: 26, weight: .medium, design: .serif))
                        .foregroundStyle(theme.paper)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 20)
                .overlay(alignment: .bottom) { Divider().padding(.horizontal, 16) }
            }
            .background(theme.cover.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .tint(theme.highlight)
            .navigationSplitViewColumnWidth(min:220,ideal:240,max:280)
        } detail: {
            Group {
                switch section ?? .week {
                case .week: MacWeekWorkspace()
                case .calendar: MacCalendarView()
                case .spending: NavigationStack { SpendingView() }
                case .debt: DebtWorkspaceView()
                case .plan: NavigationStack { PlanningHubView() }
                case .manage: NavigationStack { ControlCenterView() }
                case .reports: NavigationStack { ForecastReportsView() }
                case .settings: MacSettingsView()
                }
            }.id(section).background(AppBackground())
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of:route.tab) { _, tab in if tab == .calendar { section = .calendar }; if tab == .spending { section = .spending } }
        .onChange(of:route.requestID) { _, _ in section = .calendar }
        .onReceive(NotificationCenter.default.publisher(for:.init("BillsOS.newExpense"))) { _ in if store.signedIn && store.snapshot?.viewOnly == false && !store.demo { newItem = .expense } }
        .sheet(item:$newItem) { AddItemForm(kind:$0).billsSheetSize() }
    }
}
struct MacSettingsView: View {
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        NavigationStack {
            Form {
                AppearancePicker()
                Section("Privacy") { AppLockSettings() }
                Section("Notifications") { NavigationLink { NotificationSettingsView() } label: { Label("Calendar reminders",systemImage:"bell.badge") } }
                Section("Web workspace") {
                    Link("Open Spareday on the web",destination:BillsStore.base)
                    Text("Your Mac, iPhone and web app use the same saved plan. Bank connections and categories are shared; appearance and notification preferences are local to this device.").font(.caption).foregroundStyle(.secondary)
                }
                Section { Button(store.demo ? "Leave demo" : "Sign out",role:.destructive) { Task { await store.logout() } } }
                Section { BuildVersionLabel() }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background { AppBackground() }
            .navigationTitle("Settings")
        }
    }
}

private enum MacPreview {
    static var bonusWidth: CGFloat? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if enabled, let index = arguments.firstIndex(of: "--bonus-preview-width"),
           arguments.indices.contains(index + 1), let width = Int(arguments[index + 1]),
           (420...1200).contains(width) { return CGFloat(width) }
        #endif
        return nil
    }

    static var enabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--billsos-preview")
        #else
        false
        #endif
    }
}
