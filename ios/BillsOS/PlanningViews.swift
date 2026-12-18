import SwiftUI
import Charts

struct PlanningHomePanel: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        if store.planning != .null {
            Panel {
                PanelNavigationLink(title: "Your plan", systemImage: "leaf") { PlanningHubView() }
                let current = store.planning["current"]
                if current != .null {
                    NavigationLink { PaycheckPlanView() } label: {
                        VStack(alignment:.leading,spacing:6) {
                            Text(current["headroom"].number.dollars).font(.title.bold()).foregroundStyle(theme.accent)
                            Text("Projected flexibility through \(Dates.label(current["end"].text))").font(.subheadline)
                        }
                    }.buttonStyle(.plain)
                    Text("After scheduled outflows, your cushion, and bill-pay savings pockets. Based on daily ending balances.").font(.caption).foregroundStyle(.secondary)
                }
                PanelNavigationLink(title: "Weekly review", systemImage: "checklist") { WeeklyReviewView() }
            }
        }
    }
}
struct PlanningHubView: View {
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        List {
            Section {
                NavigationLink { SearchPlanView() } label: { Label("Search your finances",systemImage:"magnifyingglass") }
                NavigationLink { PaycheckPlanView() } label: { Label("Paycheck plan",systemImage:"banknote") }
                NavigationLink { BreathingRoomView() } label: { Label("Monthly breathing room",systemImage:"wind") }
                NavigationLink { SavingsPocketsView() } label: { Label("Savings pockets",systemImage:"tray.2") }
                NavigationLink { SavedScenariosView() } label: { Label("Scenario workspace",systemImage:"arrow.triangle.branch") }
                NavigationLink { WeeklyReviewView() } label: { Label("Weekly review",systemImage:"checklist") }
                NavigationLink { PlanningActivityView() } label: { Label("Planning activity",systemImage:"clock.arrow.circlepath") }
            }
            Section("Forecast confidence") {
                Text("Scheduled and marked-paid items remain in the forecast. Bank-confirmed payments will be separate when bank connections return.")
                if !store.planning["forecastUpdatedAt"].text.isEmpty { Text("Calendar updated: \(store.planning["forecastUpdatedAt"].text)").font(.caption) }
                Text("Through \(Dates.label(store.planning["through"].text)). Future interest, new purchases, and unscheduled expenses can change the outcome.").font(.footnote).foregroundStyle(.secondary)
            }
            if store.planning == .null { Text("Refresh to load your shared plan.").foregroundStyle(.secondary) }
        }.navigationTitle("Your plan").refreshable { await store.refresh() }
    }
}
struct PaycheckPlanView: View {
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        List {
            if store.planning["current"] != .null { PaycheckSection(value:store.planning["current"]) }
            if store.planning["upcoming"] != .null { PaycheckSection(value:store.planning["upcoming"]) }
            Section {
                Text("All scheduled income on the same date is grouped. Funding the spending account counts as an outflow; purchases made from that separate account are not added again.")
                Text("Flexibility is the lowest daily ending forecast minus your cushion and bill-pay earmarks, floored at zero. It is an estimate, not a bank balance or intraday overdraft guarantee.")
                Text("If another paycheck is outside the forecast, the displayed end date is the forecast boundary.")
            }.font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("Paycheck plan").refreshable { await store.refresh() }
    }
}
struct PaycheckSection: View {
    let value: JSONValue
    var body: some View {
        Section(value["label"].text) {
            Text("\(Dates.label(value["start"].text)) – \(Dates.label(value["end"].text))").font(.subheadline)
            Text(value["shortfall"].number > 0 ? "Review your cushion" : "Scheduled outflows covered").font(.headline).foregroundStyle(value["shortfall"].number > 0 ? Theme.coral : Theme.positive)
            MetricLine(label:"Projected flexibility",value:value["headroom"].number)
            MetricLine(label:"Opening forecast",value:value["opening"].number)
            MetricLine(label:"Scheduled income",value:value["income"].number)
            MetricLine(label:"Scheduled outflows",value:value["outflow"].number)
            if value["adjustments"].number != 0 { MetricLine(label:"Balance adjustments",value:value["adjustments"].number) }
            MetricLine(label:"Protected cushion",value:value["floor"].number)
            MetricLine(label:"Bill-pay earmarks",value:value["earmarked"].number)
            MetricLine(label:"Lowest projected cash",value:value["lowest"].number)
            Text("Low on \(Dates.label(value["lowestDate"].text))").font(.caption).foregroundStyle(.secondary)
            if value["shortfall"].number > 0 { MetricLine(label:"Below cushion + earmarks",value:value["shortfall"].number).foregroundStyle(Theme.coral) }
            DisclosureGroup("Included items (\(value["items"].list.count))") {
                ForEach(value["items"].list.indices,id:\.self) { i in PlanningPaymentLink(value:value["items"].list[i]) }
            }
        }
    }
}
struct PlanningPaymentLink: View {
    let value: JSONValue
    var body: some View {
        Button { NotificationRoute.shared.open(["destination":"calendar","date":value["date"].text]) } label: {
            HStack {
                VStack(alignment:.leading,spacing:4) { Text(value["name"].text); Text(Dates.label(value["date"].text)).font(.caption).foregroundStyle(.secondary) }
                Spacer(); Text(abs(value["amount"].number).dollars).monospacedDigit(); Image(systemName:"chevron.right").font(.caption)
            }
        }.buttonStyle(.plain)
    }
}
struct BreathingRoomView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    private var months: [JSONValue] { store.planning["months"].list }
    var body: some View {
        List {
            Section {
                Text("Watch your scheduled commitments change").font(.headline)
                Chart(Array(months.enumerated()),id:\.offset) { _,m in
                    BarMark(x:.value("Month",Dates.date(m["month"].text+"-01")),y:.value("Recurring commitments",m["committed"].number)).foregroundStyle(theme.accent)
                }.frame(height:190).chartXAxis { AxisMarks(values:.automatic(desiredCount:4)) { _ in AxisValueLabel(format:.dateTime.month(.abbreviated).year(.twoDigits)) } }
                Text("Recurring calendar outflows, including spending-account funding and linked splits. These are scheduled commitments, not a prediction of all spending.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Month by month") {
                ForEach(months.indices,id:\.self) { i in
                    let m = months[i]
                    DisclosureGroup(Dates.monthLabel(m["month"].text)) {
                        MetricLine(label:"Recurring commitments",value:m["committed"].number)
                        MetricLine(label:"All scheduled outflows",value:m["outflow"].number)
                        if i > 0 { MetricLine(label:"Change from prior month",value:m["committed"].number-months[i-1]["committed"].number) }
                        ForEach(m["items"].list.indices,id:\.self) { j in PlanningPaymentLink(value:m["items"].list[j]) }
                    }
                }
            }
            Section("Payments with an end date") {
                if store.planning["endings"].list.isEmpty { Text("Add end months to bills in Hub → Recurring bills to track future relief.") }
                ForEach(store.planning["endings"].list.indices,id:\.self) { i in
                    let b = store.planning["endings"].list[i]
                    VStack(alignment:.leading,spacing:6) {
                        Text(b["name"].text).bold()
                        Text("\(b["amount"].number.dollars) scheduled amount · ends \(Dates.monthLabel(b["endMonth"].text))")
                        if !b["lastPayment"].text.isEmpty { Text("Last scheduled item: \(Dates.label(b["lastPayment"].text))").font(.caption) }
                    }
                }
                Text("An end date reflects the saved bill schedule. Confirm payoff with the lender before stopping payments. Lower totals may also reflect date moves or other schedule changes.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("Breathing room").refreshable { await store.refresh() }
    }
}
struct SavingsPocketsView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @State private var selected: SourceSelection?
    var body: some View {
        List {
            Section {
                MetricLine(label:"Earmarked in bill-pay",value:store.planning["earmarked"].number)
                Text("Bill-pay pockets reduce projected flexibility without adding another calendar expense. External savings stay outside bill-pay cash. Updating a pocket records an earmark; it does not transfer money.").font(.footnote).foregroundStyle(.secondary)
                Button("Create a pocket",systemImage:"plus.circle") { selected = SourceSelection(value:.null) }.disabled(store.demo || store.snapshot?.viewOnly != false)
            }
            ForEach(store.planning["pockets"].list.indices,id:\.self) { i in
                let p = store.planning["pockets"].list[i]
                Section(p["name"].text) {
                    ProgressView(value:min(p["balance"].number,max(1,p["target"].number)),total:max(1,p["target"].number)).tint(theme.accent)
                    MetricLine(label:"Earmarked",value:p["balance"].number)
                    MetricLine(label:"Target",value:p["target"].number)
                    Text("\(p["location"].text == "bill-pay" ? "In bill-pay" : "External savings") · by \(Dates.label(p["targetDate"].text))").font(.caption)
                    if p["remaining"].number > 0 { MetricLine(label:p["overdue"].flag ? "Past target · still needed" : "Suggested monthly earmark",value:p[p["overdue"].flag ? "remaining" : "monthlyNeeded"].number) }
                    Button("Edit pocket",systemImage:"pencil") { selected = SourceSelection(value:p) }.disabled(store.demo || store.snapshot?.viewOnly != false)
                }
            }
        }.navigationTitle("Savings pockets").refreshable { await store.refresh() }
        .sheet(item:$selected) { PocketEditor(value:$0.value).billsSheetSize() }
    }
}
struct PocketEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let value: JSONValue
    @State private var name: String
    @State private var balance: String
    @State private var target: String
    @State private var date: Date
    @State private var location: String
    @State private var id: String
    @State private var removing = false
    @State private var error: String?
    init(value: JSONValue) {
        self.value = value
        _name = State(initialValue:value["name"].text); _balance = State(initialValue:value == .null ? "0" : value["balance"].text)
        _target = State(initialValue:value["target"].text); _date = State(initialValue:Dates.date(value["targetDate"].text))
        _location = State(initialValue:value == .null ? "external" : value["location"].text)
        _id = State(initialValue:value == .null ? UUID().uuidString : value["id"].text)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Home renovations",text:$name).sparedayEntryField()
                    MoneyField(title:"Currently earmarked ($)",value:$balance)
                    MoneyField(title:"Target ($)",value:$target)
                    DatePicker("Target date",selection:$date,displayedComponents:.date)
                    Picker("Held in",selection:$location) { Text("External savings").tag("external"); Text("Bill-pay account").tag("bill-pay") }
                    Text("Enter only money already earmarked. Suggestions for future contributions are not automatically added to the calendar.").font(.footnote)
                }
                if value != .null { Button("Remove pocket",role:.destructive) { removing = true } }
                if let error { Text(error).foregroundStyle(Theme.coral) }
            }.navigationTitle(value == .null ? "New pocket" : "Edit pocket")
            .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .saveCancelEditor(disabled:store.saving != nil || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) {
                try await store.plan("pocket",values:["id":id,"name":name,"balance":Double(balance) ?? -1,"target":Double(target) ?? -1,"targetDate":Dates.iso(date),"location":location])
                dismiss()
            }
            .confirmationDialog("Remove this earmark? Money stays in its account.",isPresented:$removing) {
                Button("Remove pocket",role:.destructive) { Task { do { try await store.plan("remove-pocket",values:["id":id]); dismiss() } catch { self.error = RequestFeedback.message(error) } } }
            }
        }
    }
}
struct WeeklyReviewView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @State private var balance = ""
    @State private var checkedBalance = false
    @State private var checkedPayments = false
    @State private var checkedOutlook = false
    @State private var message: String?
    private var week: JSONValue { store.planning["week"] }
    var body: some View {
        List {
            Section {
                Text("A short check for the week of \(Dates.label(week["start"].text))").font(.headline)
                let previous = week["lastReview"]
                if previous != .null {
                    Text("Last reviewed \(Dates.label(previous["date"].text))").foregroundStyle(theme.accent)
                    if previous["calendarRevision"] != store.planning["calendarRevision"] { Text("Your calendar has changed since that review.").font(.caption) }
                }
            }
            Section("1 · Confirm your cash") {
                MoneyField(title:"Bill-pay bank balance you checked ($)",value:$balance)
                Text("This records your manual check. It does not reset the calendar. A current bank balance can differ from today’s ending forecast because payments have not cleared yet.").font(.footnote).foregroundStyle(.secondary)
                Toggle("I checked the bank balance",isOn:$checkedBalance)
            }
            Section("2 · Review upcoming payments") {
                ForEach(week["unpaid"].list.indices,id:\.self) { i in PlanningPaymentLink(value:week["unpaid"].list[i]) }
                if week["unpaid"].list.isEmpty { Text("No unmarked outflows through next week.") }
                Toggle("I reviewed the payment list",isOn:$checkedPayments)
            }
            Section("3 · Check the outlook") {
                if week["low"] != .null { MetricLine(label:"Lowest through next week",value:week["low"]["ending"].number); Text(Dates.label(week["low"]["date"].text)).font(.caption) }
                NavigationLink { SuggestionsView() } label: { Label("Review timing suggestions",systemImage:"arrow.triangle.branch") }
                Toggle("I reviewed next week’s outlook",isOn:$checkedOutlook)
            }
            Section {
                AsyncAction(title:"Mark week reviewed",disabled:!checkedBalance || !checkedPayments || !checkedOutlook || Double(balance) == nil || store.snapshot?.viewOnly != false) {
                    try await store.plan("review",values:["balance":Double(balance) ?? 0,"balanceChecked":checkedBalance,"paymentsChecked":checkedPayments,"outlookChecked":checkedOutlook]); message = "Week reviewed. Balance check recorded; forecast unchanged."
                }
                if let message { Text(message).foregroundStyle(theme.accent) }
            }
            Section("Recent balance checks") {
                ForEach(Array(store.planning["reviews"].list.suffix(8).reversed().enumerated()),id:\.offset) { _,r in
                    VStack(alignment:.leading,spacing:4) { Text(Dates.label(r["date"].text)).bold(); MetricLine(label:"Manually checked",value:r["balance"].number); if r["forecast"] != .null { MetricLine(label:"That day’s ending forecast",value:r["forecast"].number) } }
                }
            }
        }.navigationTitle("Weekly review").refreshable { await store.refresh() }
        .onChange(of:store.planning["calendarRevision"]) { checkedBalance = false; checkedPayments = false; checkedOutlook = false; message = nil }
        .onChange(of:store.planning["sourceVersion"]) { checkedBalance = false; checkedPayments = false; checkedOutlook = false; message = nil }
    }
}
struct SavedScenariosView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var selected: SourceSelection?
    private var scenarios: [JSONValue] { store.planning["scenarios"].list }
    var body: some View {
        List {
            Section {
                NavigationLink { DebtPlannerView(bonus:true) } label: { Label("Bonus Sandbox",systemImage:"gift") }
                NavigationLink { DebtPlannerView(bonus:false) } label: { Label("Additional debt payments",systemImage:"creditcard") }
                Text("Keep named comparisons from either planner. Saved comparisons are dated estimates. Recalculate against current balances before adding payments.").font(.footnote).foregroundStyle(.secondary)
            }
            if scenarios.isEmpty { Text("No saved comparisons yet. Compare a plan, then choose Keep comparison.") }
            else {
                Section("Compare saved estimates") {
                    ScrollView(.horizontal) {
                        HStack(alignment:.top,spacing:20) {
                            ForEach(scenarios.indices,id:\.self) { i in
                                let s = scenarios[i],p = s["plan"]
                                VStack(alignment:.leading,spacing:14) {
                                    Text(s["name"].text).font(.headline)
                                    Text(String(s["at"].text.prefix(10))).font(.caption)
                                    Text("Potential monthly relief").font(.caption); Text(p["monthlyRelief"].number.dollars).font(.title.bold()).foregroundStyle(Theme.positive)
                                    MetricLine(label:"Interest saved",value:s["interestSaved"].number)
                                    MetricLine(label:"Debt remaining",value:p["remaining"].number)
                                    MetricLine(label:"Cash low",value:p["lowest"].number)
                                    Text("Through \(s["through"].text)").font(.caption)
                                    Button("Details & recalculate") { selected = SourceSelection(value:s) }
                                }.frame(width:260,alignment:.leading).padding(.vertical,8)
                            }
                        }
                    }
                }
            }
        }.navigationTitle("Scenarios").refreshable { await store.refresh() }
        .sheet(item:$selected) { SavedScenarioDetail(value:$0.value).billsSheetSize() }
    }
}
struct SavedScenarioDetail: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let value: JSONValue
    @State private var refreshed: JSONValue = .null
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Kept \(value["at"].text). These figures describe that comparison, not live account balances.").font(.footnote)
                    Text("Potential relief assumes confirmed payoff and removal of future bills. No recurring bill is stopped by keeping a comparison.").font(.footnote)
                    MetricLine(label:"Original monthly relief",value:value["plan"]["monthlyRelief"].number)
                    MetricLine(label:"Original interest saved",value:value["interestSaved"].number)
                    AsyncAction(title:"Recalculate with current data",disabled:store.demo) { refreshed = try await store.json("api/credit-cards/debt-scenarios",body:value["input"].any as? [String:Any]); }
                }
                if refreshed != .null {
                    let p = refreshed["scenarios"].list.first { $0["strategy"] == value["strategy"] } ?? .null
                    Section("Current estimate") {
                        MetricLine(label:"Potential monthly relief",value:p["monthlyRelief"].number)
                        MetricLine(label:"Cash low",value:p["lowest"].number)
                        MetricLine(label:"Remaining debt",value:p["remaining"].number)
                        Text("To edit inputs or schedule payments, open the planner and compare again.").font(.footnote)
                    }
                }
                Section("Original estimated payoffs") {
                    ForEach(value["plan"]["accounts"].list.indices,id:\.self) { i in
                        let a = value["plan"]["accounts"].list[i]
                        VStack(alignment:.leading) { Text(a["name"].text).bold(); Text(a["paidOn"].text.isEmpty ? "Not paid off within the modeled period" : "Estimated payoff: "+a["paidOn"].text); MetricLine(label:"Remaining",value:a["remaining"].number) }
                    }
                }
                Section {
                    AsyncAction(title:"Remove saved comparison",disabled:store.snapshot?.viewOnly != false,role:.destructive) { try await store.plan("remove-scenario",values:["id":value["id"].text]); dismiss() }
                }
            }.navigationTitle(value["name"].text).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
struct PlanningActivityView: View {
    @EnvironmentObject private var store: BillsStore
    var body: some View {
        List {
            Section { NavigationLink { RecentChangesView() } label: { Label("Calendar changes",systemImage:"calendar") } }
            Section("Planning changes") {
                ForEach(store.planning["history"].list.indices,id:\.self) { i in
                    let h = store.planning["history"].list[i]
                    VStack(alignment:.leading,spacing:8) {
                        Text(h["label"].text).bold(); Text(h["at"].text).font(.caption)
                        if h["undone"].flag { Text("Undone").font(.caption) }
                        else { AsyncAction(title:"Undo",disabled:store.snapshot?.viewOnly != false) { try await store.plan("undo",values:["id":h["id"].text]) } }
                    }
                }
            }
        }.navigationTitle("Activity").refreshable { await store.refresh() }
    }
}
struct SearchPlanView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var query = ""
    @State private var selected: SourceSelection?
    @State private var cards: JSONValue = .null
    @State private var liabilities: JSONValue = .null
    @State private var error: String?
    private var favoriteIDs: Set<String> { Set(store.planning["favorites"].list.map { $0["id"].text }) }
    private var sources: [JSONValue] { store.workspace["sources"].list.filter { query.isEmpty ? favoriteIDs.contains($0["id"].text) : $0["name"].text.localizedCaseInsensitiveContains(query) } }
    private var cardMatches: [JSONValue] { cards["cards"].list.filter { $0["name"].text.localizedCaseInsensitiveContains(query) } }
    private var liabilityMatches: [JSONValue] { liabilities["items"].list.filter { $0["name"].text.localizedCaseInsensitiveContains(query) } }
    private var payments: [Payment] { Array((store.snapshot?.days ?? []).filter { $0.date >= Dates.today }.flatMap(\.items).filter { !query.isEmpty && $0.name.localizedCaseInsensitiveContains(query) }.prefix(60)) }
    var body: some View {
        List {
            Section(query.isEmpty ? "Favorite schedules" : "Schedules") {
                ForEach(sources.indices,id:\.self) { i in
                    let row = sources[i]
                    Button(row["name"].text) { selected = SourceSelection(value:row) }.disabled(store.snapshot?.viewOnly != false)
                }
                if query.isEmpty && sources.isEmpty { Text("Search a name, or favorite an item from Hub → Recurring bills for quick access.").foregroundStyle(.secondary) }
            }
            if !query.isEmpty {
                Section("Cards") {
                    ForEach(cardMatches.indices,id:\.self) { i in
                        let c = cardMatches[i]
                        NavigationLink { CardAccountView(id:c["id"].text,portfolio:$cards) } label: { Label(c["name"].text,systemImage:"creditcard") }
                    }
                }
                Section("Liabilities") {
                    ForEach(liabilityMatches.indices,id:\.self) { i in
                        let l = liabilityMatches[i]
                        NavigationLink { LiabilityAccountView(id:l["id"].text,portfolio:$liabilities) } label: { Label(l["name"].text,systemImage:"building.columns") }
                    }
                }
                Section("Upcoming calendar matches · up to 60") {
                    ForEach(payments) { p in
                        Button { NotificationRoute.shared.open(["destination":"calendar","date":p.date ?? Dates.today]) } label: { VStack(alignment:.leading) { Text(p.name); Text("\(p.date ?? "") · \(abs(p.amount).dollars)").font(.caption).foregroundStyle(.secondary) } }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(Theme.coral) }
        }.navigationTitle("Search").searchable(text:$query,prompt:"Bill, card, debt or income")
        .sheet(item:$selected) { SourceEditor(row:$0.value).billsSheetSize() }
        .task { do { cards = try await store.json("api/credit-cards"); liabilities = try await store.json("api/liabilities") } catch { self.error = RequestFeedback.refresh(error) } }
    }
}
