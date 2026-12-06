import SwiftUI
import Charts

struct MoneyField: View {
    let title: String
    @Binding var value: String
    var body: some View { TextField(title,text:$value).billsKeyboard(.decimalPad) }
}
struct AsyncAction: View {
    let title: String
    var disabled = false
    let action: () async throws -> Void
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Button { busy = true; error = nil; Task { do { try await action() } catch { self.error = error.localizedDescription }; busy = false } } label: {
                HStack { if busy { ProgressView() }; Text(title) }
            }.disabled(disabled || busy)
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.coral) }
        }
    }
}
struct MetricLine: View {
    let label: String
    let value: Double
    var body: some View { HStack { Text(label); Spacer(); Text(value.dollars).monospacedDigit().bold() } }
}
struct PaydayPanel: View {
    @EnvironmentObject private var store: BillsStore
    @State private var detail: CashDetailSelection?
    private var payday: JSONValue { store.workspace["payday"] }
    private var start: String { store.demo ? "2027-03-10" : Dates.today }
    private var end: String { payday["through"].text }
    private var window: [CashDay] { (store.snapshot?.days ?? []).filter { $0.date >= start && $0.date <= end } }
    private var summary: CashDetailSummary { CashDetailSummary(days:window,selection:CashDetailSelection(title:"Until next payday",start:start,end:end,kind:.balance)) }
    private var low: CashDay? { window.min { $0.ending < $1.ending } }
    var body: some View {
        if payday != .null {
            Panel {
                Label("Until next payday",systemImage:"banknote").font(.headline)
                if payday["paydayToday"].flag {
                    Text("Payday is today. Review today’s income and payments.").foregroundStyle(Theme.positive)
                    Button("View today’s activity",systemImage:"chevron.right") { detail = CashDetailSelection(title:"Today’s activity",start:start,end:start,kind:.balance) }
                } else {
                    Text(payday["nextDate"].text.isEmpty ? "Next payday is outside the forecast. Showing the next two weeks." : "Before \(Dates.label(payday["nextDate"].text))").font(.subheadline).foregroundStyle(.secondary)
                    DetailMetricButton(label:"Scheduled income",value:summary.income) { detail = CashDetailSelection(title:"Scheduled income",start:start,end:end,kind:.income) }
                    DetailMetricButton(label:"Scheduled outflows",value:summary.outflow) { detail = CashDetailSelection(title:"Scheduled outflows",start:start,end:end,kind:.outflow) }
                    if let low {
                        DetailMetricButton(label:"Lowest projected cash",value:low.ending) { detail = CashDetailSelection(title:"Lowest projected cash",start:start,end:low.date,kind:.balance) }
                            .foregroundStyle(low.ending < 0 ? Theme.coral : Theme.positive)
                        Text("Low on \(Dates.label(low.date)) · forecast, not a bank balance").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.sheet(item:$detail) { CashDetailSheet(selection:$0) }
        }
    }
}
struct CashChart: View {
    @Environment(\.theme) private var theme
    let days: [CashDay]
    var floor: Double = 950
    var body: some View {
        if !days.isEmpty {
            Panel {
                Label("Cash outlook",systemImage:"chart.xyaxis.line").font(.headline)
                Chart {
                    ForEach(days) { day in
                        LineMark(x:.value("Day",Dates.date(day.date)),y:.value("Projected cash",day.ending)).foregroundStyle(theme.accent)
                    }
                    RuleMark(y:.value("Cushion",floor)).foregroundStyle(Theme.coral.opacity(0.7)).lineStyle(StrokeStyle(dash:[4]))
                }.frame(height:170)
                .chartXAxis { AxisMarks(values:.automatic(desiredCount:4)) { _ in AxisValueLabel(format:.dateTime.month(.abbreviated).day()) } }
                Text("Daily ending forecast · dashed line is your cash cushion. All scheduled items count, including paid items.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
struct ImpactView: View {
    let value: JSONValue
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Before → After").font(.headline)
            Text("Lowest projected cash: \(value["lowestBefore"].number.dollars) → \(value["lowestAfter"].number.dollars)")
            Text("Negative days: \(Int(value["negativeBefore"].number)) → \(Int(value["negativeAfter"].number))")
            ForEach(value["months"].list.indices,id:\.self) { i in
                let month = value["months"].list[i]
                VStack(alignment:.leading) {
                    Text(Dates.monthLabel(month["month"].text)).bold()
                    Text("Ending: \(month["before"].number.dollars) → \(month["after"].number.dollars)")
                    Text("Low: \(month["lowestBefore"].number.dollars) → \(month["lowestAfter"].number.dollars)").font(.caption)
                }
            }
            Text("Forecast through December 2027. Saving changes your plan; no money is sent.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct OccurrenceEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let payment: Payment
    @State private var amount: String
    @State private var date: Date
    @State private var notes: String
    @State private var split = false
    @State private var secondAmount = ""
    @State private var secondDate = Date()
    @State private var preview: JSONValue = .null
    @State private var fingerprint = ""
    init(payment: Payment) {
        self.payment = payment
        _amount = State(initialValue:String(abs(payment.amount)))
        _date = State(initialValue:Dates.date(payment.date ?? String(payment.id.prefix(10))))
        _notes = State(initialValue:payment.notes ?? "")
    }
    private var signature: String { amount+Dates.iso(date)+notes+String(split)+secondAmount+Dates.iso(secondDate) }
    private var payload: [String:Any] {
        var p: [String:Any] = ["id":payment.id,"amount":Double(amount) ?? -1,"date":Dates.iso(date),"notes":notes]
        if split { p["split"] = ["amount":Double(secondAmount) ?? -1,"date":Dates.iso(secondDate)] }
        return p
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(payment.name) {
                    MoneyField(title:split ? "First payment ($)" : "Amount ($)",value:$amount)
                    DatePicker("Payment date",selection:$date,displayedComponents:.date)
                    TextField("Notes",text:$notes,axis:.vertical)
                    if payment.amount < 0 && !payment.completed { Toggle("Split this payment",isOn:$split) }
                    if split {
                        MoneyField(title:"Second payment ($)",value:$secondAmount)
                        DatePicker("Second date",selection:$secondDate,displayedComponents:.date)
                        Text("The two payments must total \(abs(payment.amount).dollars).").font(.footnote)
                    }
                    Text("Changes apply to this occurrence only. The recurring schedule stays in Control Center.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    AsyncAction(title:"Preview cash-flow impact",disabled:store.snapshot?.viewOnly != false || store.demo) {
                        let version = signature
                        var body = payload; body["revision"] = store.snapshot?.revision ?? -1
                        body["sourceVersion"] = store.snapshot?.sourceVersion.map { $0 as Any } ?? NSNull()
                        let result = try await store.json("api/mobile/occurrence-preview",body:body)
                        if signature == version { preview = result["impact"]; fingerprint = result["fingerprint"].text }
                    }
                }
                Section {
                    AsyncAction(title:"Refresh calendar, keep these details") { await store.refresh(); preview = .null }
                }
                if preview != .null {
                    Section { ImpactView(value:preview) }
                    Section { AsyncAction(title:"Save to calendar",disabled:store.saving != nil) { var body = payload; body["fingerprint"] = fingerprint; try await store.mutate("occurrence",values:body); dismiss() } }
                }
            }.navigationTitle("Edit item").billsTitleStyle()
            .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .onChange(of:signature) { preview = .null }
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
struct SourceSelection: Identifiable { let value: JSONValue; var id: String { value["collection"].text+value["id"].text } }
struct ControlCenterView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var search = ""
    @State private var section = "bills"
    @State private var selected: SourceSelection?
    @State private var income = false
    @AppStorage("manage-show-hidden") private var showHidden = false
    @State private var settings = false
    @State private var visibilityError: String?
    private func isHidden(_ row: JSONValue) -> Bool {
        store.planning["hiddenSources"].list.contains { $0["sourceId"] == row["id"] && $0["collection"] == row["collection"] }
    }
    private var rows: [JSONValue] { matchingRows.filter { showHidden || !isHidden($0) } }
    private var hiddenCount: Int { matchingRows.filter { isHidden($0) }.count }
    private var matchingRows: [JSONValue] {
        store.workspace["sources"].list.filter { row in
            let funding = row["name"].text.localizedCaseInsensitiveContains("fund") && row["name"].text.localizedCaseInsensitiveContains("spending")
            let match = section == "funding" ? funding : row["collection"].text == section && !funding
            return match && (search.isEmpty || row["name"].text.localizedCaseInsensitiveContains(search))
        }.sorted { a,b in
            let ids = Set(store.planning["favorites"].list.map { $0["id"].text })
            if ids.contains(a["id"].text) != ids.contains(b["id"].text) { return ids.contains(a["id"].text) }
            return a["name"].text < b["name"].text
        }
    }
    var body: some View {
        List {
            Section {
                NavigationLink { PlanningHubView() } label: { Label("Your plan",systemImage:"leaf") }
            }
            Section {
                Picker("Section",selection:$section) {
                    Text("Bills").tag("bills"); Text("Income").tag("income"); Text("One-time").tag("oneTimeEvents"); Text("Funding").tag("funding")
                }.pickerStyle(.menu)
                Button("Add one-time income",systemImage:"banknote") { income = true }.disabled(store.demo || store.snapshot?.viewOnly != false)
                AddItemMenu()
                Toggle("Show hidden items (\(hiddenCount))",isOn:$showHidden)
                Text("Hidden items stay on the calendar. Turn this on to find and restore them.").font(.caption).foregroundStyle(.secondary)
                if let visibilityError { Text(visibilityError).font(.footnote).foregroundStyle(Theme.coral) }
            }
            if rows.isEmpty { Text(store.demo ? "Sign in to manage your saved schedules." : "No matching items.").foregroundStyle(.secondary) }
            ForEach(rows.indices,id:\.self) { i in
                let row = rows[i]
                Button { selected = SourceSelection(value:row) } label: {
                    HStack {
                        VStack(alignment:.leading) { Text(row["name"].text); if isHidden(row) { Label("Hidden from Manage",systemImage:"eye.slash").font(.caption).foregroundStyle(.secondary) }; Text(row["active"] == .bool(false) ? "Inactive" : row["date"].text.isEmpty ? "Recurring schedule" : Dates.label(row["date"].text)).font(.caption).foregroundStyle(.secondary) }
                        Spacer(); Text(abs(row["amount"].number).dollars).monospacedDigit()
                    }
                }.disabled(store.demo || store.snapshot?.viewOnly != false)
                .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                    Button {
                        let hidden = !isHidden(row)
                        Task { do {
                            try await store.plan("source-visibility",values:["id":row["id"].text,"collection":row["collection"].text,"hidden":hidden]); visibilityError = nil
                        } catch { visibilityError = error.localizedDescription } }
                    } label: { Label(isHidden(row) ? "Restore" : "Hide",systemImage:isHidden(row) ? "eye" : "eye.slash") }
                    .tint(isHidden(row) ? .teal : .gray)
                    .disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil || store.planning == .null)
                }
            }
        }.navigationTitle("Manage").searchable(text:$search,prompt:"Search saved items")
        .toolbar { ToolbarItemGroup(placement:.billsTrailing) { NavigationLink { RecentChangesView() } label: { Label("Recent changes",systemImage:"clock.arrow.circlepath") }; Button { settings = true } label: { Label("Settings",systemImage:"gearshape") } } }
        .sheet(isPresented:$settings) { SettingsView().billsSheetSize() }
        .refreshable { await store.refresh() }
        .sheet(item:$selected) { SourceEditor(row:$0.value).billsSheetSize() }
        .sheet(isPresented:$income) { IncomeForm().billsSheetSize() }
        .task { await store.refresh() }
    }
}
struct SourceEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let row: JSONValue
    @State private var amount: String
    @State private var notes: String
    @State private var active: Bool
    @State private var dueDay: Int
    @State private var date: Date
    @State private var schedule: String
    @State private var payMethod: String
    @State private var start: String
    @State private var end: String
    @State private var paymentAccount: String
    @State private var billerURL: String
    @State private var promoEnd: String
    init(row: JSONValue) {
        self.row = row
        _paymentAccount = State(initialValue:row["paymentAccount"].text)
        _billerURL = State(initialValue:row["billerURL"].text)
        _promoEnd = State(initialValue:row["promoEnd"].text)
        _amount = State(initialValue:String(abs(row["amount"].number)))
        _notes = State(initialValue:row["notes"].text)
        _active = State(initialValue:row["active"] != .bool(false))
        _dueDay = State(initialValue:max(1,Int(row["dueDay"].number)))
        _date = State(initialValue:Dates.date(row["collection"].text == "income" ? row["startDate"].text : row["date"].text))
        _schedule = State(initialValue:row["schedule"].text.isEmpty ? "manual" : row["schedule"].text)
        _payMethod = State(initialValue:row["payMethod"].text == "auto" ? "auto" : "manual")
        _start = State(initialValue:row["startMonth"].text); _end = State(initialValue:row["endMonth"].text)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(row["name"].text) {
                    MoneyField(title:"Amount ($)",value:$amount)
                    if row["collection"].text != "oneTimeEvents" { Toggle("Active",isOn:$active) }
                    if row["collection"].text == "bills" {
                        Stepper("Due day: \(dueDay)",value:$dueDay,in:1...31)
                        Picker("Payment",selection:$payMethod) { Text("Manual").tag("manual"); Text("Auto pay").tag("auto") }
                        TextField("Start month (YYYY-MM)",text:$start)
                        TextField("End month (optional)",text:$end)
                    } else {
                        DatePicker(row["collection"].text == "income" ? "Start date" : "Date",selection:$date,displayedComponents:.date)
                        if row["collection"].text == "income" {
                            Picker("Schedule",selection:$schedule) { Text("Manual").tag("manual"); Text("Monthly").tag("monthly"); Text("Every two weeks").tag("biweekly"); Text("15th and 30th").tag("semi-monthly-15-30") }
                            Stepper("Monthly day: \(dueDay)",value:$dueDay,in:1...31)
                        }
                    }
                    TextField("Payment account (label only)",text:$paymentAccount)
                    TextField("Biller website (https://…)",text:$billerURL).billsCapitalization(.never).billsKeyboard(.URL)
                    if let url = URL(string:billerURL), url.scheme == "https" { Link("Open biller",destination:url) }
                    TextField("Promo APR ends (YYYY-MM-DD, optional)",text:$promoEnd)
                    AsyncAction(title:store.planning["favorites"].list.contains(where: { $0["id"].text == row["id"].text }) ? "Remove favorite" : "Favorite this item") {
                        let favorite = !store.planning["favorites"].list.contains { $0["id"].text == row["id"].text }
                        try await store.plan("favorite",values:["id":row["id"].text,"favorite":favorite])
                    }
                    TextField("Notes",text:$notes,axis:.vertical)
                    Text("Schedule changes affect all eligible occurrences. Separate date and amount adjustments remain attached to their original occurrences.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Manage visibility") {
                    let hidden = store.planning["hiddenSources"].list.contains { $0["sourceId"] == row["id"] && $0["collection"] == row["collection"] }
                    AsyncAction(title:hidden ? "Restore in Manage" : "Hide from Manage",disabled:store.planning == .null || store.snapshot?.viewOnly != false) {
                        try await store.plan("source-visibility",values:["id":row["id"].text,"collection":row["collection"].text,"hidden":!hidden]); dismiss()
                    }
                    Text("This changes visibility in Manage only. The saved schedule, payments, and cash-flow forecast stay the same.").font(.footnote).foregroundStyle(.secondary)
                }
                Section { AsyncAction(title:"Refresh calendar, keep these details") { await store.refresh() } }
                Section { AsyncAction(title:"Save schedule",disabled:store.saving != nil) {
                    try await store.mutate("source",values:["collection":row["collection"].text,"id":row["id"].text,"amount":Double(amount) ?? -1,"notes":notes,"active":active,"dueDay":dueDay,"date":Dates.iso(date),"startDate":Dates.iso(date),"schedule":schedule,"payMethod":payMethod,"startMonth":start,"endMonth":end,"paymentAccount":paymentAccount,"billerURL":billerURL,"promoEnd":promoEnd]); dismiss()
                } }
            }.navigationTitle("Edit schedule").billsTitleStyle()
            .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
struct IncomeForm: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = ""
    @State private var notes = ""
    @State private var date = Date()
    @State private var requestId = UUID().uuidString
    var body: some View {
        NavigationStack {
            Form {
                TextField("Income name",text:$name)
                MoneyField(title:"Amount ($)",value:$amount)
                DatePicker("Date",selection:$date,displayedComponents:.date)
                TextField("Notes",text:$notes,axis:.vertical)
                AsyncAction(title:"Add income",disabled:name.isEmpty || store.saving != nil) { try await store.mutate("income",values:["requestId":requestId,"name":name,"amount":Double(amount) ?? -1,"date":Dates.iso(date),"notes":notes]); dismiss() }
            }.navigationTitle("One-time income").environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
struct RecentChangesView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var confirm: String?
    private var entries: [JSONValue] { store.workspace["history"].list }
    var body: some View {
        List {
            Text("Undo restores the selected change only. Items edited again on either device must be reviewed before they can be restored.").font(.footnote).foregroundStyle(.secondary)
            if entries.isEmpty { Text("No recent app changes.") }
            ForEach(entries.indices,id:\.self) { i in
                let entry = entries[i]
                VStack(alignment:.leading,spacing:8) {
                    Text(entry["label"].text).bold()
                    Text(Dates.timestamp(entry["at"].text)?.formatted(date:.abbreviated,time:.shortened) ?? entry["at"].text).font(.caption).foregroundStyle(.secondary)
                    if entry["undone"].flag { Text("Undone").foregroundStyle(Theme.positive) }
                    else { AsyncAction(title:"Undo this change",disabled:store.snapshot?.viewOnly != false || store.saving != nil) { try await store.mutate("undo",values:["id":entry["id"].text]) } }
                }
            }
        }.navigationTitle("Recent changes").refreshable { await store.refresh() }.task { await store.refresh() }
    }
}
struct SuggestionsView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var choices: [JSONValue] = []
    @State private var floor = 950.0
    @State private var message: String?
    var body: some View {
        List {
            Section("Cash cushion") {
                Slider(value:$floor,in:0...2000,step:25)
                Text(floor.dollars).bold()
                AsyncAction(title:"Save cushion & find suggestions",disabled:store.demo || store.snapshot?.viewOnly != false) {
                    try await store.mutate("floor",values:["floor":floor])
                    let result = try await store.json("api/mobile/suggestions?floor=\(Int(floor))")
                    choices = result["choices"].list
                    message = choices.isEmpty ? "No eligible payment changes improve the forecast at this cushion." : nil
                }
                Text("Mortgage and Jeep deadlines stay protected. Spending-account funding is never a suggested timing lever.").font(.footnote).foregroundStyle(.secondary)
            }
            if let message { Text(message) }
            ForEach(choices.indices,id:\.self) { i in SuggestionCard(choice:choices[i]) { choices = []; message = "Suggestion applied. Find suggestions again to review the updated calendar." } }
        }.navigationTitle("Plan ahead")
        .task {
            await store.refresh()
            floor = store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number
            if !store.demo {
                do { let result = try await store.json("api/mobile/suggestions?floor=\(Int(floor))"); choices = result["choices"].list; if choices.isEmpty { message = "No eligible payment changes improve the forecast at this cushion." } }
                catch { message = error.localizedDescription }
            }
        }
    }
}
struct SuggestionCard: View {
    @EnvironmentObject private var store: BillsStore
    let choice: JSONValue
    let applied: () -> Void
    var body: some View {
        Section(choice["name"].text) {
            Text(choice["kind"].text.capitalized).font(.headline)
            if !choice["firstDate"].text.isEmpty {
                Text("\(choice["firstAmount"].number.dollars) on \(Dates.label(choice["firstDate"].text))")
                Text("\(choice["secondAmount"].number.dollars) on \(Dates.label(choice["secondDate"].text))")
            } else {
                Text("\(choice["amount"].number.dollars): \(Dates.label(choice["from"].text)) → \(Dates.label(choice["to"].text))")
            }
            ForEach(choice["monthImpacts"].list.indices,id:\.self) { i in
                let m = choice["monthImpacts"].list[i]
                Text("\(Dates.monthLabel(m["month"].text)): low \(m["lowestBefore"].number.dollars) → \(m["lowestAfter"].number.dollars)").font(.footnote)
            }
            AsyncAction(title:"Apply to calendar",disabled:store.saving != nil || store.snapshot?.viewOnly != false) { try await store.mutate("accept",values:["choice":choice.any]); applied() }
        }
    }
}
struct PaymentDayView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var name = ""
    @State private var amount = ""
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(14*86400)
    @State private var choices: [JSONValue] = []
    @State private var requestId = UUID().uuidString
    @State private var comparedRevision = -1
    @State private var comparedSource: JSONValue = .null
    @State private var message: String?
    private var signature: String { name+amount+Dates.iso(start)+Dates.iso(end) }
    var body: some View {
        Form {
            Section("Plan a one-time expense") {
                TextField("Expense name",text:$name)
                MoneyField(title:"Amount ($)",value:$amount)
                DatePicker("Earliest date",selection:$start,displayedComponents:.date)
                DatePicker("Pay by",selection:$end,displayedComponents:.date)
                AsyncAction(title:"Compare payment days",disabled:store.demo || name.isEmpty || store.snapshot?.viewOnly != false) {
                    let version = signature
                    let result = try await store.json("api/mobile/plan-expense",body:["amount":Double(amount) ?? -1,"start":Dates.iso(start),"end":Dates.iso(end)])
                    if signature == version { choices = result["choices"].list; comparedRevision = Int(result["revision"].number); comparedSource = result["sourceVersion"]; message = choices.isEmpty ? "No dates available in this window." : nil }
                }
                Text("Compares up to 120 days. Ranked by negative days, days below $300, and the lowest projected balance.").font(.footnote).foregroundStyle(.secondary)
            }
            if let message { Text(message) }
            ForEach(choices.indices,id:\.self) { i in
                let choice = choices[i]
                Section(i == 0 ? "Best forecast outcome" : "Alternative") {
                    let part = choice["parts"].list.first ?? .null
                    Text(Dates.label(part["date"].text)).font(.headline)
                    MetricLine(label:"Lowest projected cash",value:choice["lowestAfter"].number)
                    Text("Negative days: \(Int(choice["negativeDaysBefore"].number)) → \(Int(choice["negativeDaysAfter"].number))")
                    ForEach(choice["monthImpacts"].list.indices,id:\.self) { j in
                        let m = choice["monthImpacts"].list[j]
                        Text("\(Dates.monthLabel(m["month"].text)): ending \(m["endingBefore"].number.dollars) → \(m["endingAfter"].number.dollars)").font(.footnote)
                    }
                    AsyncAction(title:"Add expense on this date",disabled:store.saving != nil) {
                        try await store.mutate("plan-expense/save",values:["revision":comparedRevision,"sourceVersion":comparedSource.any,"requestId":requestId,"name":name,"amount":Double(amount) ?? -1,"date":part["date"].text,"category":"Other","notes":"Planned with Find a payment day","payMethod":"manual"])
                        choices = []; requestId = UUID().uuidString; message = "Expense added to the shared calendar."
                    }
                }
            }
        }.navigationTitle("Find a payment day").environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
        .onChange(of:signature) { choices = []; message = nil }
    }
}
