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
    @State private var bankData: JSONValue = .null
    @State private var bankError: String?
    @State private var loadingBank = false
    @ObservedObject private var route = NotificationRoute.shared
    @State private var month = ""
    @State private var search = ""
    @State private var unpaidOnly = false
    @State private var selected: String?
    @State private var editing: Payment?
    private var months: [String] { Array(Set((store.snapshot?.days ?? []).map { String($0.date.prefix(7)) })).sorted() }
    private var days: [CashDay] {
        guard !month.isEmpty else { return [] }
        return (store.snapshot?.days ?? []).filter { $0.date.hasPrefix(month) }
    }
    private var rows: [MacCalendarRow] {
        let scope = search.isEmpty ? days : store.snapshot?.days ?? []
        return scope.flatMap { day -> [MacCalendarRow] in
            if day.items.isEmpty { return search.isEmpty ? [MacCalendarRow(date:day.date,payment:nil,ending:day.ending)] : [] }
            return day.items.filter { (!unpaidOnly || !$0.completed) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }.map { MacCalendarRow(date:day.date,payment:$0,ending:day.ending) }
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
            VStack(spacing:0) {
                HStack(spacing:12) {
                    monthButton(offset:-1, label:"Previous month", icon:"chevron.left")
                    if months.contains(month) {
                        Picker("Month", selection: $month) {
                            ForEach(months, id: \.self) { Text(Dates.monthLabel($0)).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    monthButton(offset:1, label:"Next month", icon:"chevron.right")
                    Spacer()
                    Toggle("Unpaid only",isOn:$unpaidOnly).toggleStyle(.checkbox)
                }.padding(.horizontal,16).padding(.vertical,10)
                StatusBanner().padding(.horizontal,16)
                if let low = days.min(by: { $0.ending < $1.ending }) {
                    forecast(low:low).padding([.horizontal,.bottom],12)
                }
                if !search.isEmpty { Text("Search results across all forecast months").font(.caption).foregroundStyle(.secondary).padding(8) }
                GeometryReader { area in
                    if area.size.width >= 1000 {
                        HSplitView { calendarLedger.frame(minWidth:560); inspector.frame(minWidth:270,idealWidth:300,maxWidth:370) }
                    } else {
                        VSplitView {
                            calendarLedger.frame(minHeight:140)
                            if selection != nil || canViewBank { inspector.frame(minHeight:120,idealHeight:220,maxHeight:360) }
                        }
                    }
                }
            }.background(AppBackground()).navigationTitle("Bills Calendar").searchable(text:$search,prompt:"Search all calendar items")
            .toolbar { ToolbarItemGroup(placement:.primaryAction) { NavigationLink { PaymentDayView() } label: { Label("Find a day",systemImage:"calendar.badge.plus") }; NavigationLink { SuggestionsView() } label: { Label("Plan ahead",systemImage:"arrow.triangle.branch") }; AddItemMenu(); Button { Task { await store.refresh(); await loadBank() } } label: { Label("Refresh",systemImage:"arrow.clockwise") } } }
            .task(id:canViewBank) {
                if canViewBank { await loadBank() }
                else { bankData = .null; bankError = nil }
            }
            .onAppear { selectMonth(); openRoute() }
            .onChange(of:months) { selectMonth(); openRoute() }
            .onChange(of:route.requestID) { openRoute() }
            .sheet(item:$editing) { OccurrenceEditor(payment:$0).billsSheetSize() }
        }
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
                                HStack {
                                    Text("Projected ending").foregroundStyle(.secondary)
                                    Text(first.ending.dollars).monospacedDigit()
                                        .foregroundStyle(first.ending < 0 ? Theme.coral : .primary)
                                }.accessibilityElement(children: .combine)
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

    private func calendarEntry(_ row: MacCalendarRow) -> some View {
        HStack(spacing: 8) {
            if let item = row.payment, item.canComplete {
                Button {
                    Task { await store.toggle(item) }
                } label: {
                    Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.completed ? Theme.positive : theme.accent)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil)
                .accessibilityLabel((item.completed ? "Mark unpaid: " : "Mark paid: ") + item.name)
            }
            Button {
                selected = row.id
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
            .buttonStyle(MacLedgerRowStyle(selected: selected == row.id))
            .accessibilityHint("Shows details for this calendar entry")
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
                        Label(item.completed ? "Marked paid" : item.amount > 0 ? "Expected income" : "Scheduled payment",systemImage:item.completed ? "checkmark.circle" : "calendar")
                        if let notes = item.notes, !notes.isEmpty { Text(notes).foregroundStyle(.secondary) }
                        Button("Edit this occurrence",systemImage:"pencil") { editing = item }.buttonStyle(.borderedProminent).disabled(store.demo || store.snapshot?.viewOnly != false)
                    } else { Text("No scheduled transactions on this date.").foregroundStyle(.secondary) }
                    Divider()
                    MetricLine(label:"Projected day ending",value:row.ending)
                } else {
                    Text("Select a calendar row to see its details.").foregroundStyle(.secondary)
                }
                if canViewBank { billsAccountCard }
            }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func monthButton(offset: Int, label: String, icon: String) -> some View {
        let index = months.firstIndex(of:month).map { $0 + offset }
        let destination = index.flatMap { months.indices.contains($0) ? months[$0] : nil }
        return Button {
            if let destination { month = destination }
        } label: {
            Label(label,systemImage:icon).labelStyle(.iconOnly)
        }.disabled(destination == nil)
    }

    private func forecast(low: CashDay) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:3) {
                    Text("Cash outlook").font(.headline)
                    Text("Month’s lowest projected balance").font(.caption).foregroundStyle(.secondary)
                    Text(low.ending.dollars).font(.title3.bold()).monospacedDigit()
                        .foregroundStyle(low.ending < 0 ? Theme.coral : .primary)
                    Text(Dates.label(low.date)).font(.caption).foregroundStyle(.secondary)
                }
                Chart {
                    ForEach(days) { day in
                        LineMark(x:.value("Day",Dates.date(day.date)),y:.value("Projected balance",day.ending))
                            .foregroundStyle(theme.accent)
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
                .frame(height:forecastExpanded ? 168 : 68)
                Button {
                    forecastExpanded.toggle()
                } label: {
                    Label(forecastExpanded ? "Collapse" : "Expand",systemImage:forecastExpanded ? "chevron.up" : "chevron.down")
                }.buttonStyle(.borderless)
            }
            if forecastExpanded {
                if let last = days.last { MetricLine(label:"Month-end forecast",value:last.ending) }
                Text("The dashed line marks your cash cushion. The forecast includes all scheduled items, including paid items.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(theme.panel,in:RoundedRectangle(cornerRadius:10))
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
                    }.buttonStyle(.borderless).disabled(loadingBank)
                }
            }
            if billsAccount != .null {
                let current = billsAccount["currentCents"]
                let available = billsAccount["availableCents"]
                if current != .null || available != .null {
                    Text(((current == .null ? available : current).number / 100).dollars)
                        .font(.title3.bold()).monospacedDigit()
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
                }.buttonStyle(.link)
            } else if !loadingBank && bankError == nil {
                Text("Connect account ••••6189 in Spending to see its balance and activity.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let bankError { Text(bankError).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(12)
        .background(theme.panel,in:RoundedRectangle(cornerRadius:10))
    }

    @MainActor private func loadBank(sync: Bool = false) async {
        guard canViewBank, !loadingBank else { return }
        loadingBank = true
        bankError = nil
        defer { loadingBank = false }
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
            if !Task.isCancelled, canViewBank { bankError = error.localizedDescription }
        }
    }
    private func selectMonth() { if !months.contains(month) { let current = String(Dates.today.prefix(7)); month = months.contains(current) ? current : months.first ?? "" } }
    private func openRoute() { if let date = route.date, months.contains(String(date.prefix(7))) { month = String(date.prefix(7)); selected = rows.first { $0.date == date }?.id; route.date = nil } }
}
