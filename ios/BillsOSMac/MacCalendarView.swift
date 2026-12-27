import SwiftUI
import Charts

private struct MacCalendarRow: Identifiable {
    let date: String
    let payment: Payment?
    let ending: Double
    var id: String { date+"|"+(payment?.id ?? "empty") }
}
struct MacCalendarView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @Environment(MacSpendingActivity.self) private var activity
    @AppStorage("billsCalendarForecastExpanded") private var forecastExpanded = false
    @AppStorage("macBillsMonthGrid") private var gridMode = false
    @State private var showBank = false
    @State private var balanceDay: CashDay?
    @State private var openedDay: CashDay?
    @State private var dayEditor: Payment?
    @State private var bankData: JSONValue = .null
    @State private var reloadAfterBalance = false
    @State private var bankError: String?
    @State private var loadingBank = false
    @ObservedObject private var route = NotificationRoute.shared
    @State private var month = ""
    @State private var search = ""
    @State private var unpaidOnly = false
    @State private var selected: String?
    private var months: [String] { Array(Set((store.snapshot?.days ?? []).map { String($0.date.prefix(7)) })).sorted() }
    private var days: [CashDay] {
        guard !month.isEmpty else { return [] }
        return (store.snapshot?.days ?? []).filter { $0.date.hasPrefix(month) }
    }
    private var rows: [MacCalendarRow] {
        let scope = search.isEmpty ? days : store.snapshot?.days ?? []
        return scope.flatMap { day -> [MacCalendarRow] in
            if day.items.isEmpty { return search.isEmpty ? [MacCalendarRow(date:day.date,payment:nil,ending:day.ending)] : [] }
            return day.calendarItems.filter { (!unpaidOnly || (!$0.completed && !$0.isReconciliation)) && $0.matchesCalendarSearch(search) }.map { MacCalendarRow(date:day.date,payment:$0,ending:day.ending) }
        }
    }
    private var selection: MacCalendarRow? { rows.first { $0.id == selected } }
    private var canViewBank: Bool { store.signedIn && !store.demo && store.snapshot?.viewOnly == false }
    private var billsAccount: JSONValue {
        let matches = bankData["accounts"].list.filter { $0["mask"].text == "6189" && $0["authorized"].flag }
        return matches.count == 1 ? matches[0] : .null
    }
    private var bankConnection: JSONValue {
        bankData["connections"].list.first { $0["id"] == billsAccount["connectionId"] } ?? .null
    }
    private var cushion: Double { store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                let showingPanel = dayEditor != nil || openedDay != nil || balanceDay != nil
                ZStack(alignment: .trailing) {
                    calendarContent
                        .disabled(dayEditor != nil || balanceDay != nil)
                        .padding(.trailing, showingPanel && area.size.width >= 1120 ? 331 : 0)
                    if showingPanel {
                        Group {
                            if let day = balanceDay {
                                CalendarBalanceEditor(day: day) { balanceDay = nil }.id(day.date)
                            } else if let payment = dayEditor {
                                if payment.isDailyGroup {
                                    DailyAdjustmentDetail(group:payment) { dayEditor = nil; openedDay = nil }
                                } else { OccurrenceEditor(payment: payment) { dayEditor = nil }
                                    .id(payment.id) }
                            } else if let day = openedDay {
                                dayDetails(day)
                            }
                        }
                        .frame(width: 330).frame(maxHeight: .infinity)
                        .background(.regularMaterial)
                        .overlay(alignment: .leading) { Divider() }
                    }
                }
            }
            .background(AppBackground()).navigationTitle("Bills Calendar")
            .searchable(text:$search,prompt:"Search all calendar items")
            .onChange(of: month) { openedDay = nil }
            .onChange(of: gridMode) { openedDay = nil }
            .onChange(of: search) { openedDay = nil }
            .toolbar { ToolbarItemGroup(placement:.primaryAction) { NavigationLink { PaymentDayView() } label: { Label("Find a day",systemImage:"calendar.badge.plus") }; NavigationLink { SuggestionsView() } label: { Label("Plan ahead",systemImage:"arrow.triangle.branch") }; AddItemMenu(); Button { Task { await store.refresh(); await loadBank() } } label: { Label("Refresh",systemImage:"arrow.clockwise") } } }
            .task(id:canViewBank) {
                if canViewBank { await loadBank() }
                else { bankData = .null; bankError = nil }
            }
            .onChange(of:store.spendingSyncInProgress) { _, syncing in
                if !syncing && canViewBank {
                    if loadingBank { reloadAfterBalance = true }
                    else { Task { await loadBank() } }
                }
            }
            .onAppear { selectMonth(); openRoute() }
            .onChange(of:months) { selectMonth(); openRoute() }
            .sheet(item:$route.review) { AlertReviewSheet(alert:$0) }
            .onChange(of:route.requestID) { openRoute() }
        }
    }

    private var calendarContent: some View {
            VStack(spacing:0) {
                if let low = days.min(by: { $0.ending < $1.ending }) {
                    HStack(spacing: 16) {
                        if canViewBank { accountSummary }
                        forecast(low: low)
                            .foregroundStyle(theme.paper)
                            .tint(theme.highlight)
                            .environment(\.colorScheme, .dark)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(theme.cover, in: RoundedRectangle(cornerRadius: 15))
                    .padding(.horizontal, 14).padding(.top, 6)
                } else if canViewBank {
                    accountSummary.padding(10).background(theme.cover, in: RoundedRectangle(cornerRadius: 15))
                }
                if canViewBank {
                    MorningBalanceFlag(data:bankData, busy:loadingBank || bankError != nil)
                        .padding(.horizontal,14)
                }
                HStack(spacing:12) {
                    CalendarMonthSelector(months: months, month: $month)
                        .frame(maxWidth: 320)
                    if gridMode && search.isEmpty {
                        Text("Projected endings").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Picker("Calendar layout", selection: $gridMode) {
                        Label("List", systemImage: "list.bullet").tag(false)
                        Label("Calendar", systemImage: "calendar").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Toggle("Unpaid only",isOn:$unpaidOnly).toggleStyle(.checkbox)
                }.padding(.horizontal,16).padding(.vertical,10)
                StatusBanner().padding(.horizontal,16)
                if gridMode && search.isEmpty && !month.isEmpty {
                    monthGrid
                } else {
                    if !search.isEmpty { Text("Search results across all forecast months").font(.caption).foregroundStyle(.secondary).padding(8) }
                    GeometryReader { area in
                        if area.size.width >= 1000 {
                            HSplitView { calendarLedger.frame(minWidth:560); inspector.frame(minWidth:270,idealWidth:300,maxWidth:370) }
                        } else {
                            VSplitView {
                                calendarLedger.frame(minHeight:140)
                                if selection != nil { inspector.frame(minHeight:120,idealHeight:220,maxHeight:360) }
                            }
                        }
                    }
                }
            }
    }

    private var monthGrid: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Dates.timeZone
        let first = Dates.date(month + "-01")
        let offset = calendar.component(.weekday, from: first) - 1
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 31
        let weeks = (offset + count + 6) / 7
        let byDate = Dictionary(grouping: days, by: \.date)
        let today = Dates.today
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 7)
        // Let the busiest day determine its week's height. Spare space goes to all weeks.
        var required = Array(repeating: 0, count: weeks)
        for day in days {
            guard let number = Int(day.date.suffix(2)), (1...count).contains(number) else { continue }
            let week = (offset + number - 1) / 7
            let rows = visiblePayments(day).count
            required[week] = max(required[week], rows)
        }
        let rowCounts = required
        return GeometryReader { area in
            let compact = area.size.width < 1015
            let heights = rowCounts.map { max(CGFloat(104), 68 + CGFloat($0) * (compact ? 39 : 24)) }
            let extra = max(0, area.size.height - 25 - CGFloat(weeks) * 6 - heights.reduce(0,+))
            ScrollView([.vertical, .horizontal]) {
                LazyVGrid(columns: columns, spacing: 6, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(0..<(weeks * 7), id: \.self) { slot in
                            let number = slot - offset + 1
                            let height = heights[slot / 7] + floor(extra / CGFloat(weeks))
                            if (1...count).contains(number) {
                                let date = month + String(format: "-%02d", number)
                                if let day = byDate[date]?.first {
                                    dayTile(day, number: number, height: height, today: date == today, compact: compact)
                                } else {
                                    Text(String(number)).foregroundStyle(.secondary)
                                        .padding(8).frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
                                        .help("Outside the available forecast")
                                }
                            } else {
                                Color.clear.frame(height: height).accessibilityHidden(true)
                            }
                        }
                    } header: {
                        HStack(spacing: 6) {
                            ForEach(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], id: \.self) { name in
                                Text(name.uppercased()).font(.spareday(12)).tracking(1).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(height: 25).background(.regularMaterial)
                    }
                }.frame(width: max(735, area.size.width))
            }
            .id(month)
        }
        .padding(.horizontal, 14).padding(.bottom, 10)
    }

    private func visiblePayments(_ day: CashDay) -> [Payment] {
        day.calendarItems.filter { !unpaidOnly || (!$0.completed && !$0.isReconciliation) }
    }

    private func compactAmount(_ value: Double) -> String {
        let amount = abs(value)
        let formatted = amount.rounded() == amount
            ? amount.formatted(.currency(code: "USD").precision(.fractionLength(0)))
            : amount.dollars
        return (value > 0 ? "+" : value < 0 ? "−" : "") + formatted
    }

    private func dayTile(_ day: CashDay, number: Int, height: CGFloat, today: Bool, compact: Bool) -> some View {
        let items = visiblePayments(day)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let negative = day.ending < 0
        return VStack(alignment: .leading, spacing: 2) {
            Button { openedDay = day } label: {
                HStack(spacing: 3) {
                    Text(String(number)).font(.spareday(17))
                        .frame(minWidth: 21, minHeight: 21)
                        .foregroundStyle(today ? theme.paper : Color.primary)
                        .background(today ? theme.ink : Color.clear, in: Circle())
                    if today { Text("Today").font(.caption2.bold()).foregroundStyle(theme.accent) }
                    Spacer(minLength: 0)
                    if negative { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.coral) }
                }.frame(height: 20).contentShape(Rectangle())
            }
            .accessibilityLabel(Dates.label(day.date) + ", \(items.count) items")
            ForEach(items) { item in
                HStack(spacing: 2) {
                    if item.canComplete { completionButton(item, size: 19) }
                    Button { dayEditor = item } label: {
                        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 3))
                        layout {
                            Text(item.name).lineLimit(1).strikethrough(item.completed)
                            if !compact { Spacer(minLength: 0) }
                            Text(compactAmount(item.amount)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
                        }
                        .font(.spareday(13))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(item.completed ? Color.secondary : item.amount > 0 ? Theme.positive : Color.primary)
                        .frame(height: compact ? 37 : 22).contentShape(Rectangle())
                    }
                    .help("Edit " + item.name + " · " + item.amount.dollars)
                    .disabled(store.demo || store.snapshot?.viewOnly != false)
                }
            }
            Spacer(minLength: 0)
            Divider()
            Button {
                if canViewBank { balanceDay = day } else { openedDay = day }
            } label: {
                HStack(spacing: 3) {
                    if !compact { Text("End").font(.spareday(11)).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    Text(day.ending.dollars).font(.spareday(14)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(negative ? Theme.coral : Color.primary)
                }.frame(height: 21).contentShape(Rectangle())
            }.help(canViewBank ? "Edit starting or ending balance" : "Projected ending · " + SpendingFunding.postedDate(day.date))
        }
        .buttonStyle(.plain)
        .padding(8).frame(maxWidth: .infinity).frame(height: height)
        .background(today ? theme.accent.opacity(0.09) : Color.clear, in: shape)
        .background(theme.panel, in: shape)
        .background(negative ? Theme.coral.opacity(0.12) : Color.clear, in: shape)
        .overlay(shape.strokeBorder(today || openedDay?.date == day.date ? theme.accent : negative ? Theme.coral : theme.border, lineWidth: today ? 2 : 1).allowsHitTesting(false))
    }

    private func dayDetails(_ original: CashDay) -> some View {
        let day = days.first { $0.date == original.date } ?? original
        let items = day.calendarItems.filter { !unpaidOnly || (!$0.completed && !$0.isReconciliation) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(SpendingFunding.postedDate(day.date)).font(.sparedayHeading(.title2))
                Spacer()
                Button("Done") { openedDay = nil }.keyboardShortcut(.cancelAction)
            }
            MetricLine(label: "Starting balance", value: day.beginning)
            MetricLine(label: "Projected ending", value: day.ending)
            if canViewBank { Button("Edit balances", systemImage: "pencil") { balanceDay = day } }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if items.isEmpty {
                        Text(unpaidOnly ? "No unpaid items" : "No scheduled items").foregroundStyle(.secondary)
                    }
                    ForEach(items) { item in
                        calendarEntry(MacCalendarRow(date: day.date, payment: item, ending: day.ending))
                    }
                }
            }
        }
        .padding(18)
        .background(AppBackground())
    }

    private var calendarLedger: some View {
        let rowsByDate = Dictionary(grouping: rows, by: \.date)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(rowsByDate.keys.sorted(), id: \.self) { date in
                    if let dayRows = rowsByDate[date], let first = dayRows.first {
                        VStack(alignment: .leading, spacing: 5) {
                            SparedayValueRow {
                                Text(Dates.label(date)).font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                            } value: {
                                Button {
                                    balanceDay = store.snapshot?.days.first { $0.date == date }
                                } label: {
                                    HStack {
                                        Text("Projected ending").foregroundStyle(.secondary)
                                        Text(first.ending.dollars).monospacedDigit()
                                            .foregroundStyle(first.ending < 0 ? Theme.coral : .primary)
                                        if canViewBank { Image(systemName: "pencil") }
                                    }
                                }.buttonStyle(.plain).disabled(!canViewBank)
                                .help("Edit starting or ending balance")
                            }
                            .font(.caption)
                            .padding(.horizontal, 4)
                            ForEach(dayRows) { row in calendarEntry(row) }
                        }
                    }
                }
            }.padding([.horizontal, .bottom], 16)
        }
        .overlay {
            if rowsByDate.isEmpty, store.snapshot != nil {
                ContentUnavailableView("No matching calendar items", systemImage: "calendar")
            }
        }
    }

    private func completionButton(_ item: Payment, size: CGFloat) -> some View {
        Button {
            Task { await store.toggle(item) }
        } label: {
            Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(item.completed ? Theme.positive : theme.accent)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil)
        .accessibilityLabel((item.completed ? "Mark unpaid: " : "Mark paid: ") + item.name)
        .help((item.completed ? "Mark unpaid: " : "Mark paid: ") + item.name)
    }

    private func calendarEntry(_ row: MacCalendarRow) -> some View {
        HStack(spacing: 8) {
            if let item = row.payment, item.canComplete {
                completionButton(item, size: 28)
            }
            Button {
                if openedDay != nil || row.payment?.isDailyGroup == true {
                    dayEditor = row.payment
                } else {
                    selected = row.id
                }
            } label: {
                HStack(spacing: 10) {
                    if let item = row.payment {
                        SparedayValueRow {
                            Text(item.name).font(.subheadline.weight(.medium))
                        } value: {
                            Text(item.amount.dollars).font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(item.amount > 0 ? Theme.positive : .primary)
                        }
                    } else {
                        Text("No scheduled items").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .disabled(openedDay != nil && (store.demo || store.snapshot?.viewOnly != false))
            .buttonStyle(MacLedgerRowStyle(selected: selected == row.id))
            .accessibilityHint(openedDay == nil ? "Shows details for this calendar entry" : "Edits this occurrence")
        }
    }
    @ViewBuilder private var inspector: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if let row = selection {
                    Text(SpendingFunding.postedDate(row.date)).font(.headline)
                    if let item = row.payment {
                        Text(item.name).font(.title2.bold())
                        Text(abs(item.amount).dollars).font(.system(size:32,weight:.bold)).foregroundStyle(item.amount > 0 ? Theme.positive : .primary)
                        if item.isDailyGroup {
                            Button("View transactions") { dayEditor = item }
                        } else {
                        Label(item.completed ? "Marked paid" : item.amount > 0 ? "Expected income" : "Scheduled payment",systemImage:item.completed ? "checkmark.circle" : "calendar")
                        if let notes = item.notes, !notes.isEmpty { Text(notes).foregroundStyle(.secondary) }
                        Button("Edit this occurrence",systemImage:"pencil") { dayEditor = item }.buttonStyle(.borderedProminent).disabled(store.demo || store.snapshot?.viewOnly != false)
                        }
                    } else { Text("No scheduled transactions on this date.").foregroundStyle(.secondary) }
                    Divider()
                    MetricLine(label:"Projected day ending",value:row.ending)
                } else {
                    Text("Select a calendar row to see its details.").foregroundStyle(.secondary)
                }
            }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private var accountSummary: some View {
        let current = billsAccount["currentCents"]
        let amount = current == .null ? billsAccount["availableCents"] : current
        return Button { showBank.toggle() } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "building.columns").foregroundStyle(theme.highlight)
                    Text("Bills ••••6189").font(.spareday(13))
                    Spacer(minLength: 2)
                    if loadingBank { ProgressView().controlSize(.mini) }
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                }
                if amount != .null {
                    Text(current == .null ? "Available balance" : "Current balance")
                        .font(.caption).foregroundStyle(.secondary)
                    Text((amount.number / 100).dollars)
                        .font(.spareday(23)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(amount.number < 0 ? Theme.coral : theme.highlight)
                } else {
                    Text(loadingBank ? "Loading balance…" : "Balance unavailable").font(.subheadline)
                }
                Group {
                    if bankConnection["status"].text == "reconnect_required" { Text("Reconnect in Spending") }
                    else if bankError != nil || bankConnection["status"].text == "refresh_failed" { Text("Refresh failed · Details") }
                    else if let date = Dates.timestamp(billsAccount["retrievedAt"].text) {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    } else { Text("Account details") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 174, alignment: .leading)
            .foregroundStyle(theme.paper)
            .environment(\.colorScheme, .dark)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("View recent activity or sync the bills account")
        .popover(isPresented: $showBank) {
            billsAccountCard
                .frame(width: 350)
                .padding(10)
                .sparedayPopoverSurface()
        }
    }

    private func forecast(low: CashDay) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:3) {
                    Text("Lowest projected").font(.spareday(13)).foregroundStyle(.secondary)
                    Text(low.ending.dollars).font(.spareday(23)).monospacedDigit()
                        .foregroundStyle(low.ending < 0 ? Theme.coral : .primary)
                    Text(Dates.label(low.date)).font(.caption).foregroundStyle(.secondary)
                }
                if let last = days.last {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Month-end forecast").font(.spareday(13)).foregroundStyle(.secondary)
                        Text(last.ending.dollars).font(.spareday(23)).monospacedDigit()
                            .foregroundStyle(last.ending < 0 ? Theme.coral : theme.paper)
                        Text(Dates.label(last.date)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Chart {
                    ForEach(days) { day in
                        LineMark(x:.value("Day",Dates.date(day.date)),y:.value("Projected balance",day.ending))
                            .foregroundStyle(theme.highlight)
                    }
                    RuleMark(y:.value("Cash cushion",cushion))
                        .foregroundStyle(Theme.coral)
                        .lineStyle(StrokeStyle(dash:[4]))
                }
                .chartXAxis {
                    AxisMarks(values:.automatic(desiredCount:4)) { _ in
                        AxisValueLabel(format:.dateTime.month(.abbreviated).day())
                    }
                }
                .chartYAxis(forecastExpanded ? .automatic : .hidden)
                .frame(height:forecastExpanded ? 155 : 58)
                Button {
                    forecastExpanded.toggle()
                } label: {
                    Label(forecastExpanded ? "Collapse" : "Expand",systemImage:forecastExpanded ? "chevron.up" : "chevron.down")
                }.buttonStyle(.borderless).labelStyle(.iconOnly)
                .help(forecastExpanded ? "Collapse cash outlook" : "Expand cash outlook")
            }
            if forecastExpanded {
                Text("The dashed line marks your cash cushion. The forecast includes all scheduled items, including paid items.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(2)
    }

    private var billsAccountCard: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Bills account ••••6189").font(.headline)
                Spacer()
                if loadingBank { ProgressView().controlSize(.small) }
                if ["connected","awaiting_sync","refresh_failed"].contains(bankConnection["status"].text) {
                    Button {
                        Task { await loadBank(sync:true) }
                    } label: {
                        Label("Sync bills account",systemImage:"arrow.clockwise").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless).foregroundStyle(.tint).disabled(loadingBank)
                }
            }
            if billsAccount != .null {
                let current = billsAccount["currentCents"]
                let available = billsAccount["availableCents"]
                if current != .null || available != .null {
                    Text(((current == .null ? available : current).number / 100).dollars)
                        .font(.spareday(23)).monospacedDigit()
                    Text(current == .null ? "Available bank balance" : "Current bank balance")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Balance unavailable").font(.caption).foregroundStyle(.secondary)
                }
                if let date = Dates.timestamp(billsAccount["retrievedAt"].text) {
                    Text("Bank reported \(date.formatted(date:.abbreviated,time:.shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if bankConnection["status"].text == "reconnect_required" {
                    Text("Reconnect this account in Spending to refresh its balance.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                let recent = bankData["transactions"].list.prefix(3)
                if recent.isEmpty {
                    Text("No recent bank activity").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(recent.indices,id:\.self) { index in
                    let transaction = recent[index]
                    let amount = transaction["amountCents"].number
                    HStack(spacing:6) {
                        Text(Dates.label(transaction["date"].text)).foregroundStyle(.secondary)
                        Text(transaction["merchant"].text).lineLimit(1)
                        if transaction["pending"].flag { Text("Pending").foregroundStyle(.secondary) }
                        Spacer(minLength:2)
                        Text((amount < 0 ? "+" : amount > 0 ? "−" : "") + (abs(amount) / 100).dollars)
                            .monospacedDigit()
                    }.font(.caption)
                }
                Button("View account history") {
                    activity.request = .init(
                        drill:SpendingDrill(title:"Bills account ••••6189"),
                        accountId:billsAccount["id"].text,
                        start:bankData["start"].text,
                        end:bankData["end"].text
                    )
                    openWindow(id:MacSpendingActivity.windowID)
                }.buttonStyle(.link).foregroundStyle(.tint)
            } else if !loadingBank && bankError == nil {
                Text("Connect account ••••6189 in Spending to see its balance and activity.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let bankError { Text(bankError).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(12)
    }

    @MainActor private func loadBank(sync: Bool = false) async {
        guard canViewBank, !loadingBank else { return }
        loadingBank = true
        bankError = nil
        defer {
            loadingBank = false
            if reloadAfterBalance {
                reloadAfterBalance = false
                Task { await loadBank() }
            }
        }
        do {
            if sync {
                _ = try await store.json("api/bank/sync",body:["connectionId":bankConnection["id"].text])
            }
            let start = Dates.iso(Calendar.current.date(byAdding:.day,value:-89,to:Date()) ?? Date())
            let query = "api/bank/overview?period=custom&start=\(start)&end=\(Dates.today)"
            let overview = try await store.json(query)
            let matches = overview["accounts"].list.filter { $0["mask"].text == "6189" && $0["authorized"].flag }
            guard !Task.isCancelled, canViewBank else { return }
            if matches.count == 1 {
                let accountID = matches[0]["id"].text
                if overview["selectedAccountId"].text == accountID {
                    bankData = overview
                    return
                }
                var accountQuery = URLComponents(string:query)
                accountQuery?.queryItems?.append(URLQueryItem(name:"accountId",value:accountID))
                guard let path = accountQuery?.string else { return }
                let detail = try await store.json(path)
                guard !Task.isCancelled, canViewBank, detail["selectedAccountId"].text == accountID else { return }
                bankData = detail
            } else {
                bankData = .null
                if matches.count > 1 { bankError = "More than one linked account ends in 6189." }
            }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, canViewBank { bankError = RequestFeedback.refresh(error) }
        }
    }
    private func selectMonth() { if !months.contains(month) { let current = String(Dates.today.prefix(7)); month = months.contains(current) ? current : months.first ?? "" } }
    private func openRoute() { if let date = route.date, months.contains(String(date.prefix(7))) { month = String(date.prefix(7)); selected = rows.first { $0.date == date }?.id; route.date = nil } }
}
