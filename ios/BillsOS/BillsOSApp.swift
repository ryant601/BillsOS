import SwiftUI

#if os(iOS)
import UIKit

@main struct BillsOSApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var notificationDelegate
    @StateObject private var store = BillsStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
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
            .modifier(SparedayOpening())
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
        #if os(macOS)
        let platform = "macOS"
        #else
        let platform = "iOS"
        #endif
        let base = "Version \(version) · \(platform) build \(build)"
        #if DEBUG
        guard let url = bundle.url(forResource:"BuildRevision",withExtension:"txt"),
              let contents = try? String(contentsOf:url,encoding:.utf8) else { return base }
        let revision = contents.trimmingCharacters(in:.whitespacesAndNewlines)
        return revision.isEmpty ? base : "\(base) · \(revision)"
        #else
        return base
        #endif
    }()

    var body: some View {
        Text(verbatim:Self.label)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }
}

struct LoginView: View {
    @State private var joining = false
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @State private var username = ""
    @State private var password = ""
    @State private var remember = false
    #if os(macOS)
    @AppStorage("macSavedLogin") private var savedLogin = false
    @Environment(\.scenePhase) private var phase
    private var shouldPrompt: Bool {
        !joining && savedLogin && store.offerSavedLogin && !store.loading && !store.readingLogin && phase == .active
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
                    Button("Join a household", systemImage:"person.2.fill") { joining = true }
                        .disabled(store.loading)
                        .sheet(isPresented:$joining) { JoinHouseholdView().billsSheetSize() }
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

    var body: some View {
        TabView(selection:$route.tab) {
            TodayHome().tabItem { Label("Today",systemImage:"sun.max.fill").accessibilityLabel("Today") }.tag(AppTab.thisWeek)
            PaymentCalendarView().tabItem { Label("Bills",systemImage:"calendar").accessibilityLabel("Bills Calendar") }.tag(AppTab.calendar)
            NavigationStack { SpendingView() }.tabItem { Label("Spending",systemImage:"cart.fill") }.tag(AppTab.spending)
            NavigationStack { ForecastReportsView() }.tabItem { Label("Reports", systemImage: "chart.bar.xaxis").accessibilityLabel("Reports") }.tag(AppTab.reports)
            NavigationStack { ControlCenterView() }.tabItem { Label("Hub", systemImage: "square.grid.2x2.fill").accessibilityLabel("Hub") }.tag(AppTab.manage)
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
struct TodayHome: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    @AppStorage("spending-cushion") private var cushion = 0.0
    @AppStorage("today-large-transaction") private var threshold = 50
    @State private var report: JSONValue = .null
    @State private var reviews: JSONValue?
    @State private var failed = false
    @State private var request = 0
    @State private var expanded = false
    @State private var week = false
    @State private var refreshing = false
    private var owner: Bool { store.signedIn && !store.demo && store.snapshot?.viewOnly == false }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { tick in
                let date = store.demo ? "2027-03-10" : Dates.iso(tick.date)
                GeometryReader { bounds in
                    ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                            todayHeading(date)
                            StatusBanner()
                            if let day = store.snapshot?.days.first(where: { $0.date == date }) {
                                summary(day)
                            }
                            if owner {
                                if let reviews {
                                    TodayReviews(data:reviews,syncActivity:{ Task { await refresh() } }) { Task { await load() } }
                                } else {
                                    ProgressView("Loading reviews…")
                                }
                            }
                            if bounds.size.width >= 800 && owner {
                                HStack(alignment:.top,spacing:20) {
                                    calendar(date).frame(maxWidth:.infinity)
                                    banking(date,tick.date).frame(maxWidth:.infinity)
                                }
                            } else {
                                calendar(date)
                                if owner { banking(date,tick.date) }
                            }
                            #if os(iOS)
                            Button { week = true } label: {
                                Label("View this week",systemImage:"calendar.badge.clock")
                            }.buttonStyle(.borderless)
                            #endif
                        }.padding(18).frame(maxWidth:1080).frame(maxWidth:.infinity)
                    }.refreshable { await refresh() }
                }
                .task(id:date + (owner ? "-owner" : "-limited")) { await load() }
            }
            .background(AppBackground())
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup(placement:.billsTrailing) {
                    Button { Task { await refresh() } } label: {
                        Label("Refresh today",systemImage:"arrow.clockwise")
                    }.disabled(refreshing || store.spendingSyncInProgress || store.demo)
                    AddItemMenu()
                }
            }
            .sheet(isPresented:$week) { DashboardView().billsSheetSize() }
            .onChange(of:phase) { _, value in if value == .active { Task { await load() } } }
            .onChange(of:store.spendingSyncInProgress) { _, busy in if !busy { Task { await load() } } }
            .onChange(of:store.bankLinkRevision) { _, _ in Task { await load() } }
        }
    }

    private func todayHeading(_ date: String) -> some View {
        let title = Text("Today").font(.largeTitle.bold())
        let stamp = Text(fullDate(date)).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                title.fixedSize()
                stamp.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                stamp.fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func fullDate(_ iso: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = Dates.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from:iso) else { return iso }
        formatter.dateFormat = "EEEE, MMMM d, yyyy"
        return formatter.string(from:day)
    }

    private func summaryRow(_ title: String, _ amount: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title).fixedSize()
                Spacer(minLength: 12)
                Text(amount).bold().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(amount).bold()
            }
        }
        .font(.subheadline).monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func summary(_ day: CashDay) -> some View {
        let bills = day.items.filter { !$0.isReconciliation && $0.amount < 0 }
        let due = bills.filter { !$0.completed }
        let paid = bills.filter { $0.completed }
        let upcoming = store.snapshot?.days.filter { candidate in
            candidate.date > day.date && candidate.items.contains {
                !$0.isReconciliation && !$0.completed && $0.amount < 0
            }
        }.min(by: { $0.date < $1.date })
        return VStack(alignment:.leading,spacing:8) {
            Text("DUE TODAY").tracking(1.4).font(.caption.bold()).opacity(0.9)
            Text(due.reduce(0.0) { $0 - $1.amount }.dollars)
                .font(.system(size:38,weight:.semibold,design:.rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            Label(due.isEmpty ? (paid.isEmpty ? "No bills due today" : "All bills marked paid") :
                  (due.count == 1 ? "1 bill left to pay" : "\(due.count) bills left to pay"),
                  systemImage:due.isEmpty ? "checkmark.circle.fill" : "clock")
                .font(.subheadline.weight(.medium))
            if !paid.isEmpty {
                ProgressView(value:Double(paid.count),total:Double(bills.count))
                    .tint(.white).accessibilityLabel("Bills marked paid")
            }
            Divider().overlay(Color.white.opacity(0.35))
            summaryRow("Projected Bills balance tonight", day.ending.dollars)
            if let next = upcoming {
                let open = next.items.filter { !$0.isReconciliation && !$0.completed && $0.amount < 0 }
                Divider().overlay(Color.white.opacity(0.35))
                summaryRow("Next due · " + Dates.label(next.date), open.reduce(0.0) { $0 - $1.amount }.dollars)
                Text(open.prefix(2).map { $0.name }.joined(separator:", ") +
                     (open.count > 2 ? " and \(open.count - 2) more" : ""))
                    .font(.subheadline).opacity(0.9)
            }
        }.frame(maxWidth:.infinity, alignment:.leading).padding(20).foregroundStyle(.white)
            .background(LinearGradient(colors:[Color(red:0.05,green:0.19,blue:0.26),Color(red:0.04,green:0.35,blue:0.31)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22,style:.continuous))
    }

    @ViewBuilder private func calendar(_ date: String) -> some View {
        if let day = store.snapshot?.days.first(where:{ $0.date == date }) {
            let bills = day.items.filter { !$0.isReconciliation && $0.amount < 0 }
            let due = bills.filter { !$0.completed }
            let paid = bills.filter { $0.completed }
            let income = day.items.filter { !$0.isReconciliation && $0.amount > 0 }
            VStack(alignment:.leading,spacing:14) {
                if !due.isEmpty || !paid.isEmpty || !income.isEmpty {
                    Panel {
                        ForEach(due) { payment in PaymentRow(payment:payment) }
                        if !paid.isEmpty {
                            DisclosureGroup("Marked paid (\(paid.count))") {
                                ForEach(paid) { payment in PaymentRow(payment:payment) }
                            }.font(.subheadline)
                        }
                        if !income.isEmpty {
                            Text("Income on the calendar").font(.headline)
                            ForEach(income) { payment in PaymentRow(payment:payment) }
                        }
                    }
                }
            }
        } else if store.snapshot == nil {
            ProgressView("Loading today…")
        } else {
            Panel { Text("No calendar data for \(Dates.label(date))").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func banking(_ date:String,_ now:Date) -> some View {
        VStack(alignment:.leading,spacing:14) {
            if report["today"].text == date {
                spending(date,now)
                postings
                if store.spendingSyncInProgress || refreshing { ProgressView("Updating accounts…") }
            } else if failed {
                Panel { Label("Bank summary unavailable. Refresh to retry.",systemImage:"exclamationmark.circle") }
            } else { ProgressView("Loading accounts…") }
        }
    }

    private func spending(_ date:String,_ now:Date) -> some View {
        let a = report["spending"]
        let funding = SpendingFunding.next(in:store.snapshot?.days ?? [],after:date)
        let balance = a["availableCents"]
        let checked = Dates.timestamp(a["checkedAt"].text)
        let age = checked.map { now.timeIntervalSince($0) } ?? Double.infinity
        let synced = report["accounts"].list.first { $0["role"].text == "Spending" }
        let syncAge = Dates.timestamp(synced?["syncedAt"].text ?? "").map { now.timeIntervalSince($0) } ?? Double.infinity
        let ready = a["eligible"].flag && balance != .null && age >= 0 && age < 7200 && syncAge >= 0 && syncAge < 7200
        return Panel {
            HStack {
                Label("Spending",systemImage:"cart.fill").font(.headline)
                Spacer()
                if a != .null { Text("••••" + (synced?["mask"].text ?? "")).font(.caption.monospaced()).foregroundStyle(.secondary) }
            }
            if balance != .null {
                SparedayValueRow {
                    Text("Available").foregroundStyle(.secondary)
                } value: {
                    Text((balance.number/100).dollars).font(.title3.bold()).monospacedDigit()
                }
            }
            if ready, let next = funding, a["fundedCents"].number > 0,
               a["fundedOn"].text <= date, !a["fundedOn"].text.isEmpty,
               SpendingFunding.days(from:a["fundedOn"].text,to:next.date) > 0,
               SpendingFunding.days(from:a["fundedOn"].text,to:next.date) <= 14 {
                pace(a,next,date)
            } else {
                Text(a == .null ? "Choose an account in Spending." : ready ? "Pace needs a recent transfer and the next funding date." : "Pace unavailable until balance and activity are up to date.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let checked { Text("Plaid checked \(checked.formatted(date:.abbreviated,time:.shortened))").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func pace(_ a:JSONValue,_ next:SpendingFunding,_ date:String) -> some View {
        let days = SpendingFunding.days(from:a["fundedOn"].text,to:next.date)
        let remaining = max(0,SpendingFunding.days(from:date,to:next.date)-1)
        let reserve = max(0,(cushion*100).rounded())
        let budget = max(0,a["fundedCents"].number-reserve)
        let target = reserve + (budget * Double(remaining) / Double(days)).rounded()
        let delta = a["availableCents"].number-target
        let color = delta >= 0 ? Theme.positive : Theme.coral
        return VStack(alignment:.leading,spacing:6) {
            Label(delta >= 0 ? "On track" : "Off track",systemImage:delta >= 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(color)
            Text("\((abs(delta)/100).dollars) \(delta >= 0 ? "above" : "below") today’s closing target of \((target/100).dollars).")
            Text("Based on the last transfer, your cushion and equal daily spending until \(Dates.label(next.date)).")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline)
    }

    private var postings: some View {
        let rows = report["posted"].list.filter { abs($0["amountCents"].number) >= Double(threshold)*100 }
        let sources = report["accounts"].list
        return Panel {
            HStack {
                Text("Posted today").font(.headline)
                Spacer()
                Menu {
                    Picker("Minimum amount",selection:$threshold) {
                        ForEach([50,100,250,500],id:\.self) { amount in Text("$\(amount)+").tag(amount) }
                    }
                } label: { Text("$\(threshold)+").font(.subheadline.bold()) }
                .fixedSize().accessibilityLabel("Minimum transaction amount, \(threshold) dollars")
            }
            if rows.isEmpty {
                Text(sources.isEmpty ? "No linked accounts available." : "No matching transactions in the latest sync.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(0..<(expanded ? rows.count : min(3,rows.count)),id:\.self) { i in
                posting(rows[i])
            }
            if rows.count > 3 {
                Button(expanded ? "Show less" : "Show all \(rows.count)") { expanded.toggle() }.buttonStyle(.borderless)
            }
            Divider()
            ForEach(["Bills","Spending"],id:\.self) { role in
                if let source = sources.first(where:{ $0["role"].text == role }),
                   let stamp = Dates.timestamp(source["syncedAt"].text) {
                    Text("\(role) · \(source["activityOK"].flag ? "Synced" : "Last saved") \(stamp.formatted(date:.abbreviated,time:.shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("\(role) · Activity unavailable").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func posting(_ row:JSONValue) -> some View {
        let cents = row["amountCents"].number
        return SparedayValueRow {
            VStack(alignment:.leading,spacing:3) {
                Text(row["merchant"].text).font(.subheadline.weight(.medium)).lineLimit(2)
                Text(row["role"].text + " ••••" + row["mask"].text).font(.caption).foregroundStyle(.secondary)
            }
        } value: {
            Text((cents < 0 ? "+" : "−") + (abs(cents)/100).dollars)
                .font(.body.monospacedDigit()).foregroundStyle(cents < 0 ? Theme.positive : Color.primary)
        }
    }

    @MainActor private func load() async {
        request += 1
        let version = request
        guard owner else { report = .null; reviews = nil; return }
        do {
            let result = try await store.json("api/bank/today")
            guard version == request, owner else { return }
            report = result
            failed = result["today"].text.isEmpty
        } catch {
            if version == request, RequestFeedback.refresh(error) != nil { report = .null; failed = true }
        }
        guard version == request, owner, !Task.isCancelled else { return }
        let overview = try? await store.json("api/bank/overview?period=cycle")
        guard version == request, owner, !Task.isCancelled else { return }
        reviews = overview ?? JSONValue.null
    }
    @MainActor private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await store.refresh()
        if owner && !store.spendingSyncInProgress {
            let id = report["spending"]["connectionId"].text
            if !id.isEmpty {
                _ = try? await store.json("api/bank/balance",body:["connectionId":id])
            }
            for role in ["spending","bills"] {
                guard owner, !Task.isCancelled else { return }
                _ = try? await store.json("api/bank/sync-on-login",body:["role":role,"manual":true])
            }
            store.bankLinkRevision += 1
        }
        await load()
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
                                    ForEach(day.calendarItems) { payment in PaymentRow(payment:payment) }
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
        HStack(spacing:0) {
            if payment.canComplete {
                Button { Task { await store.toggle(payment) } } label: {
                    if store.saving == payment.id { ProgressView().frame(width:44,height:44) }
                    else { Image(systemName:payment.completed ? "checkmark.circle.fill" : "circle").font(.title2).frame(width:44,height:44) }
                }.buttonStyle(.plain).disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil)
                .accessibilityLabel("\(payment.completed ? "Mark unpaid" : "Mark paid"): \(payment.name)")
            }
            Button { editing = true } label: {
                HStack(spacing: 0) {
                    if !payment.canComplete {
                        Image(systemName:payment.amount > 0 ? "arrow.down.circle" : "arrow.up.circle").foregroundStyle(.secondary).frame(width:44)
                    }
                    SparedayValueRow {
                        VStack(alignment: .leading, spacing: SparedayLayout.tight) {
                            Text(payment.name).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                            Text(payment.isReconciliation ? "Balance adjustment" : payment.completed ? "Marked paid" : payment.amount > 0 ? "Expected income" : "Scheduled payment")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } value: {
                        Text((payment.amount > 0 ? "+" : payment.amount < 0 ? "−" : "") + abs(payment.amount).dollars).font(.body.monospacedDigit())
                            .foregroundStyle(payment.amount > 0 ? Theme.positive : .primary)
                    }
                    .padding(.leading, 14)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this calendar item for editing")
        }.sheet(isPresented:$editing) {
            if payment.isDailyGroup {
                DailyAdjustmentDetail(group:payment) { editing = false }.billsSheetSize()
            } else { OccurrenceEditor(payment:payment).billsSheetSize() }
        }
    }
}
struct PaymentCalendarView: View {
    private struct BalanceSelection: Identifiable {
        let day: CashDay
        let opening: Bool
        var id: String { day.id + (opening ? "-start" : "-end") }
    }
    @State private var editingBalance: BalanceSelection?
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
            let payments = day.calendarItems.filter {
                (!unpaidOnly || (!$0.completed && !$0.isReconciliation)) &&  $0.matchesCalendarSearch(search)
            }
            guard !payments.isEmpty || (search.isEmpty && day.ending < 0) else { return nil }
            return VisibleDay(day:day,payments:payments)
        }
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:14, pinnedViews: [.sectionHeaders]) {
                        StatusBanner()
                        CalendarMonthSelector(months: months, month: $month)
                        if search.isEmpty, let end = monthDays.last,
                           let low = monthDays.min(by: { $0.ending < $1.ending }) {
                            SparedayBalance(amount: end.ending, date: end.date, low: low,
                                            expanded: forecastExpanded, showDetails: {
                                detail = CashDetailSelection(title:"Month-end cash",start:month+"-01",end:end.date,kind:.balance)
                            }, toggleChart: {
                                forecastExpanded.toggle()
                            })
                            if forecastExpanded {
                                Panel {
                                    Text("Cash outlook").font(.headline)
                                    CashChart(days: monthDays, floor: store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number)
                                }
                            }
                        }
                        Toggle("Unpaid only",isOn:$unpaidOnly)

                        if search.isEmpty {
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
                            if search.isEmpty, canEditBalance,
                               let day = monthDays.first(where: { $0.date == Dates.today }) ?? monthDays.first {
                                dayHeader(day)
                            }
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
                            Section {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(row.payments) { payment in
                                        PaymentRow(payment: payment)
                                        if payment.id != row.payments.last?.id { Divider().padding(.leading, 52) }
                                    }
                                }
                            } header: {
                                dayHeader(day)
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
            .sheet(item:$route.review) { AlertReviewSheet(alert:$0) }
            .onChange(of:route.requestID) { openNotificationMonth(from:months) }
            .sheet(item: $editingBalance) { selection in
                CalendarBalanceEditor(day: selection.day, opening: selection.opening) { editingBalance = nil }
            }
            .sheet(item:$detail) { CashDetailSheet(selection:$0).billsSheetSize() }
        }
    }
    private func dayHeader(_ day: CashDay) -> some View {
        let date = Text(Dates.label(day.date)).font(.sparedayHeading(.headline))
            .accessibilityAddTraits(.isHeader)
        let start = balanceButton(day, opening: true)
        let end = balanceButton(day, opening: false)
        return ViewThatFits(in: .horizontal) {
            // Reserve the wider balance on both sides to keep the date centered.
            HStack(spacing: 6) {
                ZStack(alignment: .leading) { end.hidden(); start }
                    .frame(maxWidth: .infinity, alignment: .leading)
                date
                ZStack(alignment: .trailing) { start.hidden(); end }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            VStack(spacing: 4) {
                date
                HStack(spacing: 8) { start; Spacer(minLength: 0); end }
            }
            VStack(spacing: 6) { date; start; end }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
    }

    private func balanceButton(_ day: CashDay, opening: Bool) -> some View {
        let value = opening ? day.beginning : day.ending
        let title = opening ? "Beginning" : "Ending"
        return Button {
            editingBalance = BalanceSelection(day: day, opening: opening)
        } label: {
            VStack(alignment: opening ? .leading : .trailing, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value.dollars)
                    .font(.subheadline.monospacedDigit().weight(opening ? .medium : .bold))
                    .foregroundStyle(value < 0 ? Theme.coral : (opening ? Color.secondary : Theme.positive))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEditBalance)
        .accessibilityLabel("\(title) balance, \(Dates.label(day.date))")
        .accessibilityValue(value.dollars)
        .accessibilityHint(canEditBalance ? "Edit this balance" : "")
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
                    if !store.demo && store.snapshot?.viewOnly == false {
                        Section {
                            NavigationLink { HouseholdSettingsView() } label: { Label("Household",systemImage:"person.2.fill") }
                        }
                    }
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

struct JoinHouseholdView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var busy = false
    @State private var error: String?
    private var cleanCode: String { code.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var name: String { username.trimmingCharacters(in:.whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Use the private code from your partner. You’ll both be able to view balances and transactions, edit bills and manage your shared plan.")
                    TextField("Invitation code", text:$code)
                        .billsCapitalization(.never).autocorrectionDisabled()
                } header: { Text("Your invitation") }
                Section {
                    TextField("Username", text:$username).textContentType(.username)
                        .billsCapitalization(.never).autocorrectionDisabled()
                    SecureField("New password", text:$password).textContentType(.newPassword)
                    SecureField("Confirm password", text:$confirmation).textContentType(.newPassword)
                } header: { Text("Your Spareday login") } footer: {
                    Text("Use at least 12 characters. Your bank login stays separate.")
                }
                if !confirmation.isEmpty && confirmation != password {
                    Text("Passwords don’t match.").foregroundStyle(Theme.coral)
                }
                if let error { Text(error).foregroundStyle(Theme.coral) }
                Button {
                    Task { await join() }
                } label: {
                    if busy { ProgressView() } else { Text("Join household") }
                }.buttonStyle(.borderedProminent)
                    .disabled(cleanCode.isEmpty || name.isEmpty || password.count < 12 || password != confirmation || store.loading)
            }
            .formStyle(.grouped)
            .disabled(busy)
            .navigationTitle("Join household")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
            }
        }.interactiveDismissDisabled(busy)
    }

    @MainActor private func join() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await store.json("api/household/join",body:["code":cleanCode,"username":name,"password":password])
            guard result["joined"].flag else { throw APIError.message("Couldn’t confirm membership.") }
            await store.login(username:name,password:password)
            password = ""
            confirmation = ""
            if !store.signedIn {
                store.error = "Account created. Sign in with your new Spareday username and password."
                dismiss()
            }
        } catch { self.error = RequestFeedback.message(error) }
    }
}

struct HouseholdSettingsView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @State private var info: JSONValue = .null
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    @State private var removing = false
    private var partner: String { info["partner"].text }
    private var invited: Bool { !info["expires"].text.isEmpty }

    var body: some View {
        Form {
            if info != .null {
                Section {
                    member(info["primary"].text, me: !info["joined"].flag)
                    if !partner.isEmpty { member(partner, me: info["joined"].flag) }
                } header: { Text("Household members") } footer: {
                    Text("Both partners can edit bills, spending, debt and reports. Each device has its own alerts and appearance.")
                }
                Section {
                    Label("One shared transaction history",systemImage:"building.columns")
                    Text("Both partners can refresh balances and activity. Only the person who connected the bank can reconnect or disconnect it. No second bank login is needed.")
                        .foregroundStyle(.secondary).font(.subheadline)
                } header: { Text("Bank connections") }
                if !info["joined"].flag {
                    if partner.isEmpty {
                        Section {
                            if !code.isEmpty {
                                Text(code).font(.body.monospaced()).textSelection(.enabled)
                                    .privacySensitive()
                                ShareLink(item:code) { Label("Share code privately",systemImage:"square.and.arrow.up") }
                            }
                            if let date = Dates.timestamp(info["expires"].text) {
                                Text("Expires \(date.formatted(date:.abbreviated,time:.shortened))").font(.footnote)
                            }
                            Button(invited ? "Replace invitation code" : "Create invitation code") {
                                Task { await update("invite") }
                            }
                            if invited {
                                Button("Cancel invitation",role:.destructive) { Task { await update("cancel") } }
                            }
                        } header: { Text("Invite your partner") } footer: {
                            Text("Anyone with this single-use code can join and edit your finances. Share it only with your partner. It expires in 24 hours. Replacing it cancels the old code.")
                        }
                    } else {
                        Section {
                            Button("Remove household access",role:.destructive) { removing = true }
                        }
                    }
                }
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(Theme.coral) }
            Button("Refresh household", systemImage:"arrow.clockwise") { Task { await update() } }
        }
        .formStyle(.grouped)
        .navigationTitle("Household")
        .disabled(busy)
        .task { await update() }
        .onChange(of:phase) { _, next in if next == .active { Task { await update() } } }
        .confirmationDialog("Remove access for \(partner)?",isPresented:$removing,titleVisibility:.visible) {
            Button("Remove access",role:.destructive) { Task { await update("remove") } }
        } message: {
            Text("This removes their login and stops future access. Shared bills, transactions and bank connections stay in place.")
        }
    }

    private func member(_ name:String, me:Bool) -> some View {
        Label(me ? "\(name) (you)" : name, systemImage:"person.crop.circle")
    }

    @MainActor private func update(_ action:String? = nil) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let body: [String:Any]? = action.map { ["action":$0,"memberId":info["memberId"].text] }
            let next = try await store.json("api/household",body:body)
            if action != nil || next["expires"].text != info["expires"].text {
                code = next["code"].text
            }
            info = next
            error = nil
        } catch { self.error = RequestFeedback.message(error) }
    }
}

struct CalendarMonthSelector: View {
    let months: [String]
    @Binding var month: String

    var body: some View {
        if let index = months.firstIndex(of: month) {
            HStack(spacing: 8) {
                step(index - 1, "Previous month", "chevron.left")
                Menu {
                    Picker("Month", selection: $month) {
                        ForEach(months, id: \.self) { Text(Dates.monthLabel($0)).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 8) {
                        Text(Dates.monthLabel(month))
                            .font(.sparedayHeading(.title2))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.accentColor)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .menuIndicator(.hidden)
                .accessibilityLabel("Choose month")
                .accessibilityValue(Dates.monthLabel(month))
                step(index + 1, "Next month", "chevron.right")
            }
        }
    }

    private func step(_ index: Int, _ title: String, _ icon: String) -> some View {
        Button {
            if months.indices.contains(index) { month = months[index] }
        } label: {
            Image(systemName: icon).font(.headline)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
        .disabled(!months.indices.contains(index))
    }
}

struct DailyAdjustmentDetail: View {
    @EnvironmentObject private var store: BillsStore
    let group: Payment
    let close: () -> Void
    @State private var selected: Payment?
    @State private var details: JSONValue = .null
    @State private var revision = -1
    @State private var busy = false
    @State private var failure: String?
    @State private var confirmRemoval = false

    private func review(_ item: Payment, decision: String? = nil, target: String? = nil) {
        guard !busy else { return }
        busy = true
        if decision == nil {
            revision = store.snapshot?.revision ?? -1
            selected = nil
        }
        var body: [String:Any] = ["date":group.date ?? "", "sourceId":item.sourceId ?? "", "calendarRevision":revision]
        if let decision {
            body["decision"] = decision
            body["revision"] = Int(details["revision"].number)
            if let target { body["itemID"] = target }
        }
        Task { @MainActor in
            defer { busy = false }
            do {
                let result = try await store.json("api/bank/adjustment-detail",body:body)
                if decision != nil {
                    await store.refresh()
                    close()
                } else {
                    details = result
                    selected = item
                }
            } catch { failure = RequestFeedback.message(error) }
        }
    }

    var body: some View {
        let category = String(group.id.split(separator:"|").last ?? "")
        let day = store.snapshot?.days.first { $0.date == group.date }
        let members = day?.items.filter { $0.adjustmentCategory == category } ?? []
        VStack(alignment:.leading) {
            HStack {
                Text(category).font(.title2.bold())
                Spacer()
                Button("Done",action:close)
            }.padding()
            List {
                Section {
                    ForEach(members) { item in
                        VStack(alignment:.leading,spacing:8) {
                            LabeledContent(item.name.components(separatedBy:" · ").dropFirst().joined(separator:" · "),value:item.amount.dollars)
                            if store.snapshot?.viewOnly == false && !store.demo {
                                if selected?.sourceId == item.sourceId {
                                    let choices = details["choices"].list
                                    if choices.isEmpty {
                                        Text("No matching amount within 7 days.").font(.footnote).foregroundStyle(.secondary)
                                    }
                                    ForEach(choices.indices,id:\.self) { index in
                                        let choice = choices[index]
                                        Button("Match " + choice["name"].text + " · " + Dates.label(choice["date"].text)) {
                                            review(item,decision:"match",target:choice["id"].text)
                                        }.frame(minHeight:44)
                                    }
                                    Button("Remove from forecast",role:.destructive) { confirmRemoval = true }.frame(minHeight:44)
                                } else {
                                    Button("Rematch or remove") { review(item) }.frame(minHeight:44)
                                }
                            }
                        }.buttonStyle(.borderless)
                    }
                    LabeledContent("Total",value:members.reduce(0.0) { $0 + $1.amount }.dollars).font(.headline)
                } header: { Text(Dates.label(group.date ?? "")) } footer: {
                    Text("Matching removes the extra adjustment and keeps the scheduled item.")
                }
            }
            if busy { ProgressView().padding() }
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .confirmationDialog("Remove this adjustment from the forecast?",isPresented:$confirmRemoval,titleVisibility:.visible) {
            Button("Remove adjustment",role:.destructive) { if let selected { review(selected,decision:"remove") } }
        }
        .alert("Couldn’t update transaction",isPresented:Binding(get:{ failure != nil },set:{ if !$0 { failure = nil } })) {
            Button("Refresh") { Task { await store.refresh(); close() } }
        } message: { Text(failure ?? "") }
    }
}
