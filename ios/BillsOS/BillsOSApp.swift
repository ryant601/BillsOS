import SwiftUI

#if os(iOS)
@main struct BillsOSApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var notificationDelegate
    @StateObject private var store = BillsStore()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Group {
                if store.signedIn { AppLockView { WorkspaceView() } }
                else { LoginView() }
            }
            .onOpenURL { url in
                if url.scheme == "billsos", url.host == "bank-link-complete", url.path.isEmpty {
                    // A browser return only navigates; the authenticated server verifies the outcome.
                    NotificationRoute.shared.tab = .spending
                    return
                }
                guard url.scheme == "billsos", url.host == "calendar" else { return }
                let date = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name == "date"})?.value
                NotificationRoute.shared.open(["destination":"calendar","date":date ?? Dates.today])
            }
            .environmentObject(store)
            .task { await store.restore() }
            .onChange(of:phase) { _, next in
                if next == .active && store.signedIn { Task { await store.refresh() } }
            }
            .overlay {
                if phase != .active { AppBackground().overlay(Text("Spareday").font(.largeTitle.bold()).foregroundStyle(.primary)) }
            }
            .modifier(AppAppearanceStyle())
        }
    }
}
#endif
struct Panel<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder var content: () -> Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SparedayLayout.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: SparedayLayout.section, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(SparedayLayout.panelInset)
            .background(theme.panel, in: shape)
            .overlay { shape.strokeBorder(theme.border).allowsHitTesting(false) }
    }
}
struct BuildVersionLabel: View {
    private static let label: String = {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
        let base = "Version \(version) (\(build))"
        guard let url = bundle.url(forResource:"BuildRevision",withExtension:"txt"),
              let contents = try? String(contentsOf:url,encoding:.utf8) else { return base }
        let revision = contents.trimmingCharacters(in:.whitespacesAndNewlines)
        return revision.isEmpty ? base : "\(base) · \(revision)"
    }()

    var body: some View {
        Text(verbatim:Self.label)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }
}

struct LoginView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @State private var username = ""
    @State private var password = ""
    @State private var remember = false
    #if os(macOS)
    @AppStorage("macSavedLogin") private var savedLogin = false
    @Environment(\.scenePhase) private var phase
    private var shouldPrompt: Bool {
        savedLogin && store.offerSavedLogin && !store.loading && !store.readingLogin && phase == .active
    }
    #endif
    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment:.leading,spacing:28) {
                    Image("SparedayMark").resizable().frame(width:76,height:76).clipShape(RoundedRectangle(cornerRadius:17,style:.continuous)).accessibilityHidden(true)
                    Text("Spareday").font(.system(size:44,weight:.semibold,design:.serif))
                    Text("See what’s due and what’s left.").font(.title3).foregroundStyle(.secondary)
                    Panel {
                        Text("Sign in").font(.sparedayHeading(.title2))
                        #if os(macOS)
                        if savedLogin {
                            Button("Sign in with Touch ID or Mac password", systemImage: "touchid") {
                                Task { await store.signInWithMac() }
                            }.buttonStyle(.borderedProminent).controlSize(.large)
                            ForgetMacLogin()
                            Divider()
                            Text("Or sign in with your Spareday account").font(.subheadline)
                        }
                        #endif
                        TextField("Username",text:$username).sparedayEntryField().textContentType(.username).billsCapitalization(.never).autocorrectionDisabled()
                        SecureField("Password",text:$password).sparedayEntryField().textContentType(.password)
                        #if os(macOS)
                        Toggle(savedLogin ? "Replace saved login" : "Save login with Touch ID", isOn: $remember)
                        Text(remember ? "Saves your Spareday login in Keychain on this Mac and turns on App Lock. Use Touch ID or your Mac password." : savedLogin ? "Signing in manually will forget the saved login." : "You can also use your Mac password with Touch ID sign-in.")
                            .font(.caption).foregroundStyle(.secondary)
                        #endif
                        if let error = store.error { Text(error).foregroundStyle(Theme.coral).accessibilityLabel("Error: \(error)") }
                        Button { Task { let secret = password; password = ""; await store.login(username:username,password:secret,remember:remember) } } label: {
                            HStack { Spacer(); if store.loading { ProgressView() } else { Text("Continue").bold() }; Spacer() }.padding(8)
                        }.buttonStyle(.borderedProminent).disabled(store.loading || username.isEmpty || password.isEmpty)
                    }
                    Button("Explore with sample data",systemImage:"sparkles") { store.showDemo() }
                    Text("Use the same login as the Spareday website.").font(.footnote).foregroundStyle(.secondary)
                    BuildVersionLabel()
                }.padding(28).padding(.top,40)
            }
        }
        #if os(macOS)
        .disabled(store.readingLogin || store.loading)
        .task(id: shouldPrompt) {
            guard shouldPrompt else { return }
            // The prompt itself deactivates the window. Let it finish independently.
            Task { await store.signInWithMac() }
        }
        #endif
    }
}
#if os(iOS)
struct WorkspaceView: View {
    @ObservedObject private var route = NotificationRoute.shared
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    // Keep the system tabs on iPad and at accessibility text sizes.
    private var equalTabs: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && !typeSize.isAccessibilitySize
    }

    var body: some View {
        TabView(selection: $route.tab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                destination(tab)
                    .toolbar(equalTabs ? .hidden : .automatic, for: .tabBar)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if equalTabs {
                HStack(spacing: 0) {
                    ForEach(AppTab.allCases, id: \.self) { tab in
                        tabButton(tab)
                    }
                }
                .padding(4)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(theme.border).allowsHitTesting(false) }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
            }
        }
    }

    @ViewBuilder private func destination(_ tab: AppTab) -> some View {
        switch tab {
        case .thisWeek: DashboardView()
        case .calendar: PaymentCalendarView()
        case .spending: NavigationStack { SpendingView() }
        case .debt: DebtWorkspaceView()
        case .manage: NavigationStack { ControlCenterView() }
        }
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let selected = route.tab == tab
        return Button {
            route.tab = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(height: 24)
                // Measure the longest title in every slot so a wrap moves all icons together.
                Text(AppTab.calendar.title)
                    .hidden()
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .overlay {
                        Text(tab.title)
                            .minimumScaleFactor(0.75)
                    }
                    .font(.caption2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(.vertical, 6)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? theme.accent : Color.primary)
            .background(theme.accent.opacity(selected ? 0.13 : 0), in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension AppTab {
    var title: String {
        switch self {
        case .thisWeek: "This Week"
        case .calendar: "Bills Calendar"
        case .spending: "Spending"
        case .debt: "Debt"
        case .manage: "Manage"
        }
    }

    var symbol: String {
        switch self {
        case .thisWeek: "calendar.badge.clock"
        case .calendar: "calendar"
        case .spending: "cart.fill"
        case .debt: "creditcard"
        case .manage: "slider.horizontal.3"
        }
    }
}
#endif
struct StatusBanner: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        if let notice = store.notice { Label(notice,systemImage:"checkmark.circle").font(.footnote).foregroundStyle(Theme.positive) }
        if store.demo { Label("Sample data · changes disabled",systemImage:"sparkles").font(.footnote).foregroundStyle(theme.accent) }
        if let error = store.error {
            VStack(alignment:.leading,spacing:8) {
                Label(error,systemImage:"exclamationmark.circle").foregroundStyle(Theme.coral)
                Button("Refresh calendar") { Task { await store.refresh() } }
            }.font(.footnote)
        }
        if store.snapshot?.viewOnly == true && !store.demo { Label("View only",systemImage:"eye").font(.footnote) }
    }
}
struct DashboardView: View {
    @Environment(\.theme) private var theme
    @State private var detail: CashDetailSelection?
    @EnvironmentObject private var store: BillsStore
    private var week: WeekWindow {
        let date = store.demo ? ISO8601DateFormatter().date(from:"2027-03-10T12:00:00Z")! : Date()
        return WeekWindow(containing:date)
    }
    var body: some View {
        let week = self.week
        let weekDays = store.snapshot?.days.filter { week.contains($0.date) } ?? []
        let weekItems = weekDays.filter { !$0.items.isEmpty }
        let today = Dates.today
        let remainingDays = store.demo ? weekDays : weekDays.filter { $0.date >= today }
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        StatusBanner()
                        PaydayPanel()
                        PlanningHomePanel()
                        if let day = weekDays.last {
                            Panel {
                                Text(store.demo ? "SAMPLE WEEK" : "THIS WEEK").font(.caption.bold()).tracking(2).foregroundStyle(theme.accent)
                                Text(week.label).font(.subheadline).foregroundStyle(.secondary)
                                Button { detail = CashDetailSelection(title:"Week-end cash",start:week.start,end:day.date,kind:.balance) } label: {
                                    HStack(spacing:12) {
                                        Text(day.ending.dollars).font(.system(size:42,weight:.semibold,design:.serif)).minimumScaleFactor(0.5).lineLimit(1)
                                        Image(systemName:"chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityHint("Shows how this week’s projected ending cash is built.")
                                Text("Projected cash at end of \(Dates.label(day.date))").foregroundStyle(.secondary)
                                Text("Calendar forecast · not a bank balance").font(.caption).foregroundStyle(.secondary)
                            }
                            if let low = remainingDays.min(by:{$0.ending < $1.ending}) {
                                Button { detail = CashDetailSelection(title:"This week’s low",start:remainingDays.first?.date ?? low.date,end:low.date,kind:.balance) } label: {
                                    Panel {
                                        HStack { Label("Rest of this week",systemImage:"waveform.path.ecg").font(.headline); Spacer(); Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary) }
                                        Text("Lowest projected cash: \(low.ending.dollars)").foregroundStyle(low.ending < 0 ? Theme.coral : Theme.positive)
                                        Text(Dates.label(low.date)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain).accessibilityHint("Shows the activity leading to this low balance.")
                            }
                            CashChart(days:weekDays,floor:store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number)
                            Text("This week’s items").font(.sparedayHeading(.title2))
                            if weekItems.isEmpty { Text("No calendar items this week.").foregroundStyle(.secondary) }
                            ForEach(weekItems) { day in
                                Panel {
                                    Text(Dates.label(day.date)).font(.headline)
                                    ForEach(day.items) { payment in PaymentRow(payment:payment) }
                                }
                            }
                        } else if store.snapshot != nil {
                            ContentUnavailableView("No forecast available",systemImage:"calendar.badge.exclamationmark",description:Text("No forecast is available for this week. Open Calendar to review another month."))
                        } else { ProgressView("Loading your calendar…").frame(maxWidth:.infinity) }
                    }.padding(20)
                }.refreshable { await store.refresh() }
            }.navigationTitle("This Week")
            .toolbar { ToolbarItem(placement:.billsTrailing) { AddItemMenu() } }
            .sheet(item:$detail) { CashDetailSheet(selection:$0).billsSheetSize() }
        }
    }
}
struct PaymentRow: View {
    @EnvironmentObject private var store: BillsStore
    let payment: Payment
    @State private var editing = false
    var body: some View {
        HStack(spacing:14) {
            if payment.canComplete {
                Button { Task { await store.toggle(payment) } } label: {
                    if store.saving == payment.id { ProgressView().frame(width:28,height:28) }
                    else { Image(systemName:payment.completed ? "checkmark.circle.fill" : "circle").font(.title2).frame(width:44,height:44) }
                }.buttonStyle(.plain).disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil)
                .accessibilityLabel("\(payment.completed ? "Mark unpaid" : "Mark paid"): \(payment.name)")
            } else { Image(systemName:payment.amount > 0 ? "arrow.down.circle" : "arrow.up.circle").foregroundStyle(.secondary).frame(width:44) }
            SparedayValueRow {
                VStack(alignment: .leading, spacing: SparedayLayout.tight) {
                    Button { editing = true } label: { Text(payment.name).font(.body.weight(.medium)).multilineTextAlignment(.leading) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit \(payment.name)")
                    Text(payment.isReconciliation ? "Balance adjustment" : payment.completed ? "Marked paid" : payment.amount > 0 ? "Expected income" : "Scheduled payment")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } value: {
                Text((payment.amount > 0 ? "+" : payment.amount < 0 ? "−" : "") + abs(payment.amount).dollars).font(.body.monospacedDigit())
                    .foregroundStyle(payment.amount > 0 ? Theme.positive : .primary)
            }
        }.sheet(isPresented:$editing) { OccurrenceEditor(payment:payment).billsSheetSize() }
    }
}
struct PaymentCalendarView: View {
    @State private var editingBalance: CashDay?
    private var canEditBalance: Bool { store.signedIn && !store.demo && store.snapshot?.viewOnly == false }

    private struct VisibleDay: Identifiable {
        let day: CashDay
        let payments: [Payment]
        var id: String { day.id }
    }

    @State private var detail: CashDetailSelection?
    @ObservedObject private var route = NotificationRoute.shared
    @EnvironmentObject private var store: BillsStore
    @State private var month = ""
    @State private var search = ""
    @State private var bankRefreshRevision = 0
    @AppStorage("calendar-forecast-expanded") private var forecastExpanded = false
    @AppStorage("calendar-unpaid-only") private var unpaidOnly = false
    var body: some View {
        let calendarDays = store.snapshot?.days ?? []
        let months = Set(calendarDays.map { String($0.date.prefix(7)) }).sorted()
        let monthDays = month.isEmpty ? [] : calendarDays.filter { $0.date.hasPrefix(month) }
        let visibleDays = (search.isEmpty ? monthDays : calendarDays).compactMap { day -> VisibleDay? in
            let payments = day.items.filter {
                (!unpaidOnly || (!$0.completed && !$0.isReconciliation)) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
            }
            guard !payments.isEmpty || (search.isEmpty && day.ending < 0) else { return nil }
            return VisibleDay(day:day,payments:payments)
        }
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:14) {
                        StatusBanner()
                        if search.isEmpty, let end = monthDays.last {
                            Button {
                                detail = CashDetailSelection(title:"Month-end cash",start:month+"-01",end:end.date,kind:.balance)
                            } label: {
                                SparedayBalance(amount:end.ending,date:end.date)
                            }.buttonStyle(.plain)
                        }
                        if canEditBalance, let day = monthDays.first(where: { $0.date == Dates.today }) ?? monthDays.first {
                            Button("Edit daily balance", systemImage: "pencil") { editingBalance = day }
                        }
                        Toggle("Unpaid only",isOn:$unpaidOnly)
                        if months.contains(month) {
                            Picker("Month", selection: $month) {
                                ForEach(months, id: \.self) { Text(Dates.monthLabel($0)).tag($0) }
                            }.pickerStyle(.menu).font(.sparedayHeading(.title3))
                        }
                        if search.isEmpty {
                            if let low = monthDays.min(by: { $0.ending < $1.ending }) {
                                forecast(days:monthDays,low:low)
                            }
                            #if os(iOS)
                            if store.signedIn && !store.demo && store.snapshot?.viewOnly == false {
                                BillsCalendarAccountCard(refreshRevision:bankRefreshRevision)
                            }
                            #endif
                        }
                        Panel {
                            PanelNavigationLink(title: "Find a payment day", systemImage: "calendar.badge.plus") { PaymentDayView() }
                            PanelNavigationLink(title: "Plan ahead", systemImage: "arrow.triangle.branch") { SuggestionsView() }
                        }
                        if !search.isEmpty {
                            Text("Search results across all months").font(.headline)
                        }
                        if visibleDays.isEmpty, store.snapshot != nil {
                            if !search.isEmpty {
                                ContentUnavailableView.search(text: search)
                            } else if unpaidOnly {
                                ContentUnavailableView("No unpaid items", systemImage: "checkmark.circle",
                                                       description: Text("Turn off Unpaid only to see all scheduled items."))
                            } else {
                                ContentUnavailableView("No scheduled items", systemImage: "calendar",
                                                       description: Text("Choose another month or add a calendar item."))
                            }
                        }
                        ForEach(visibleDays) { row in
                            let day = row.day
                            VStack(alignment:.leading, spacing:8) {
                                SparedayValueRow {
                                    Text(Dates.label(day.date)).font(.sparedayHeading(.headline))
                                } value: {
                                    Button { editingBalance = day } label: {
                                        HStack(spacing: 6) {
                                            Text(day.ending.dollars).font(.subheadline.bold().monospacedDigit())
                                                .foregroundStyle(day.ending < 0 ? Theme.coral : Theme.positive)
                                            if canEditBalance { Image(systemName: "pencil").font(.caption) }
                                        }
                                    }.buttonStyle(.plain).disabled(!canEditBalance)
                                    .accessibilityHint("Edit the starting or ending balance")
                                }
                                .padding(.horizontal,12).padding(.vertical,9)
                                .background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                                ForEach(row.payments) { payment in
                                    PaymentRow(payment:payment)
                                    if payment.id != row.payments.last?.id { Divider().padding(.leading,52) }
                                }
                            }
                        }
                    }.padding(20)
                }.refreshable { await refreshCalendar() }
            }.navigationTitle("Bills Calendar").searchable(text:$search,prompt:"Search all calendar items")
            .toolbar {
                ToolbarItemGroup(placement:.billsTrailing) {
                    AddItemMenu()
                    Button { Task { await refreshCalendar() } } label: { Label("Refresh calendar",systemImage:"arrow.clockwise") }
                }
            }
            .onAppear { selectMonth(from:months); openNotificationMonth(from:months) }
            .onChange(of:months) { _, updated in selectMonth(from:updated); openNotificationMonth(from:updated) }
            .onChange(of:route.requestID) { openNotificationMonth(from:months) }
            .sheet(item: $editingBalance) { day in
                CalendarBalanceEditor(day: day) { editingBalance = nil }
            }
            .sheet(item:$detail) { CashDetailSheet(selection:$0).billsSheetSize() }
        }
    }
    private func forecast(days: [CashDay], low: CashDay) -> some View {
        Panel {
            DisclosureGroup(isExpanded:$forecastExpanded) {
                CashChart(days:days,floor:store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number)
                if let end = days.last {
                    Button {
                        detail = CashDetailSelection(title:"Month-end cash",start:month+"-01",end:end.date,kind:.balance)
                    } label: {
                        LabeledContent("Month-end forecast") {
                            Text(end.ending.dollars).monospacedDigit()
                            Image(systemName:"chevron.right").font(.caption)
                        }
                    }.accessibilityHint("Shows this month’s income, outflows, and projected ending cash.")
                }
            } label: {
                VStack(alignment:.leading,spacing:4) {
                    Text("Cash outlook").font(.headline).foregroundStyle(Color.primary)
                    Text("Month’s lowest projected balance").font(.caption).foregroundStyle(Color.secondary)
                    Text(low.ending.dollars).font(.title3.bold()).monospacedDigit()
                        .foregroundStyle(low.ending < 0 ? Theme.coral : .primary)
                    Text(Dates.label(low.date)).font(.caption).foregroundStyle(Color.secondary)
                }
            }
        }
    }

    @MainActor private func refreshCalendar() async {
        await store.refresh()
        bankRefreshRevision += 1
    }

    private func openNotificationMonth(from months: [String]) {
        guard let date = route.date else { return }
        let requested = String(date.prefix(7))
        if months.contains(requested) { month = requested; route.date = nil }
    }
    private func selectMonth(from months: [String]) {
        if !months.contains(month) { let current = String(Dates.today.prefix(7)); month = months.contains(current) ? current : months.first ?? "" }
    }
}
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                List {
                    AppearancePicker()
                    Section("Privacy") { AppLockSettings() }
                    Section {
                        NavigationLink { NotificationSettingsView() } label: { Label("Notifications",systemImage:"bell.badge") }
                    }
                    Section("Tools") {
                        NavigationLink { ForecastReportsView() } label: { Label("Reports",systemImage:"chart.bar.xaxis") }
                        #if os(iOS)
                        NavigationLink { WidgetSetupView() } label: { Label("Home Screen widget",systemImage:"rectangle.on.rectangle") }
                        #endif
                    }
                    Section("Web workspace") {
                        Link(destination:BillsStore.base.appendingPathComponent("planning.html")) { Label("Planning on the web",systemImage:"leaf") }
                        Link(destination:BillsStore.base.appendingPathComponent("control")) { Label("Larger edits on the web",systemImage:"desktopcomputer") }
                    }
                    Section {
                        Text("Both versions use the same saved calendar. Web links open in your browser and may need a separate sign-in.").font(.footnote)
                        Text("Marking a payment paid updates its status. It does not send money or change the forecast amount.").font(.footnote)
                    }
                    Section {
                        Button(store.demo ? "Leave demo" : "Sign out",role:.destructive) { Task { await store.logout() } }
                    }
                    Section { BuildVersionLabel() }
                }.scrollContentBackground(.hidden)
            }.navigationTitle("Settings").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

enum AddItemKind: String, Identifiable {
    case expense, bill
    var id: String { rawValue }
    var title: String { self == .bill ? "Monthly bill" : "One-time expense" }
}
struct AddItemMenu: View {
    @EnvironmentObject private var store: BillsStore
    @State private var kind: AddItemKind?
    var body: some View {
        Menu {
            Button("One-time expense",systemImage:"plus.rectangle") { kind = .expense }
            Button("Monthly bill",systemImage:"arrow.triangle.2.circlepath") { kind = .bill }
        } label: { Label("Add calendar item",systemImage:"plus.circle.fill") }
        .disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil)
        .sheet(item:$kind) { selected in AddItemForm(kind:selected).billsSheetSize() }
    }
}
struct AddItemForm: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let kind: AddItemKind
    @State private var requestId = UUID().uuidString
    @State private var name = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var category = "Other"
    @State private var payMethod = "manual"
    @State private var notes = ""
    private var value: Double? { Double(amount.replacingOccurrences(of:",",with:".")) }
    private var valid: Bool {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 100, notes.count <= 1000, let value, value > 0, value <= 1_000_000 else { return false }
        return abs(value * 100 - (value * 100).rounded()) < 0.00001
    }
    private var usesFooter: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
    private var dateString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.calendar = Calendar(identifier:.gregorian)
        formatter.timeZone = TimeZone(identifier:"America/New_York")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from:date)
    }
    var body: some View {
        EditorPage(title: kind.title, icon: kind == .bill ? "calendar.badge.plus" : "plus.circle") {
            Form {
                Section("Details") {
                    TextField(kind == .bill ? "Bill name" : "Expense name",text:$name).sparedayEntryField()
                    TextField("Amount ($)",text:$amount).sparedayEntryField().billsKeyboard(.decimalPad)
                    DatePicker(kind == .bill ? "First due date" : "Payment date",selection:$date,displayedComponents:.date)
                        .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
                    if kind == .bill {
                        Text("Repeats monthly on this day, or month-end in shorter months. Manage an end date and other schedule changes in the web Control Center.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Organization") {
                    Picker("Category",selection:$category) {
                        ForEach(["Other","Housing","Utilities","Transportation","Credit Cards","Insurance","Subscriptions","Travel","Household"],id:\.self) { Text($0).tag($0) }
                    }
                    Picker("Payment method",selection:$payMethod) {
                        Text("Manual").tag("manual")
                        Text("Auto pay").tag("auto")
                    }
                    TextField("Notes (optional)",text:$notes,axis:.vertical).sparedayEntryField().lineLimit(2...5)
                }
                Section {
                    Text("Adds this item to the shared Spareday forecast. No money is sent. Dates are in New York time; the current forecast runs through December 2027.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .saveCancelEditor(disabled:!valid || store.saving != nil, inline: usesFooter) {
                let input = NewItemInput(requestId:requestId,kind:kind.rawValue,name:name,amount:value ?? 0,date:dateString,category:category,payMethod:payMethod,notes:notes)
                try await store.addItem(input)
                dismiss()
            }
        }.tint(theme.accent)
    }
}
