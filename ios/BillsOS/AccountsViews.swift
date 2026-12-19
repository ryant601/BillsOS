import SwiftUI

struct DebtWorkspaceView: View {
    var body: some View { NavigationStack { DebtAccountsContent() } }
}

struct DebtAccountsContent: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @State private var cards: JSONValue = .null
    @State private var liabilities: JSONValue = .null
    @State private var section = "cards"
    @State private var search = ""
    @State private var addLiability = false
    @State private var loading = false
    @State private var error: String?
    private var rows: [JSONValue] {
        let all = section == "cards" ? cards["cards"].list : liabilities["items"].list
        return all.filter { search.isEmpty || $0["name"].text.localizedCaseInsensitiveContains(search) }.sorted { $0["name"].text < $1["name"].text }
    }
    var body: some View {
        let rows = self.rows
        Group {
            ZStack {
                AppBackground()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:20) {
                        StatusBanner()
                        Panel {
                            Text("Make room in your monthly cash flow.").font(.headline)
                            PanelNavigationLink(title: "Compare payoff options", systemImage: "arrow.down.right.circle") { DebtPlannerView(bonus:false) }
                            PanelNavigationLink(title: "Bonus Sandbox", systemImage: "gift") { DebtPlannerView(bonus:true) }
                            PanelNavigationLink(title: "Saved comparisons", systemImage: "square.on.square") { SavedScenariosView() }
                        }
                        Picker("Accounts",selection:$section) { Text("Credit cards").tag("cards"); Text("Liabilities").tag("liabilities") }.pickerStyle(.segmented)
                        if loading { ProgressView("Loading accounts…") }
                        if let error {
                            Text(error).foregroundStyle(Theme.coral)
                            Button("Try again") { Task { await load() } }
                        }
                        if !loading && error == nil && rows.isEmpty { Text(store.demo ? "Sign in to see your saved accounts." : "No matching accounts.").foregroundStyle(.secondary) }
                        ForEach(rows.indices,id:\.self) { i in
                            let item = rows[i]
                            if section == "cards" {
                                NavigationLink { CardAccountView(id:item["id"].text,portfolio:$cards, moved: { section = "liabilities"; search = ""; Task { await load() } }) } label: { CardAccountSummary(card:item,estimate:estimate(item["id"].text)) }.buttonStyle(.plain)
                            } else {
                                NavigationLink { LiabilityAccountView(id:item["id"].text,portfolio:$liabilities) } label: {
                                    Panel {
                                        HStack { Text(item["name"].text).font(.headline); Spacer(); Image(systemName:"chevron.right").foregroundStyle(.secondary) }
                                        if item["balance"] != .null { MetricLine(label:"Recorded balance",value:item["balance"].number) } else { Text("Balance needed").foregroundStyle(.secondary) }
                                        Text(item["category"].text).font(.caption).foregroundStyle(.secondary)
                                        if item["archived"].flag { Text("Archived").font(.caption) }
                                        if item["monthlyCharge"].number > 0 { MetricLine(label:"New charges / month",value:item["monthlyCharge"].number).font(.subheadline) }
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                        if section == "liabilities" && !store.demo {
                            DisclosureGroup("Removed liabilities") {
                                ForEach(liabilities["removed"].list.indices,id:\.self) { i in
                                    let item = liabilities["removed"].list[i]
                                    HStack { Text(item["name"].text); Spacer(); AsyncAction(title:"Restore",disabled:store.snapshot?.viewOnly != false) { liabilities = try await store.json("api/liabilities/restore",body:["id":item["id"].text,"revision":liabilities["revision"].number]) } }
                                }
                            }
                        }
                    }.padding(20)
                }.refreshable { await load() }
            }.navigationTitle("Debt").searchable(text:$search,prompt:"Search accounts")
            .toolbar {
                if section == "liabilities" { ToolbarItem(placement:.billsTrailing) { Button { addLiability = true } label: { Label("Add liability",systemImage:"plus.circle") }.disabled(store.demo || store.snapshot?.viewOnly != false || liabilities == .null) } }
            }
            .sheet(isPresented:$addLiability) { LiabilityEditor(item:.null,portfolio:$liabilities).billsSheetSize() }
            .task { await load() }
            .onChange(of:phase) { _, next in if next == .active { Task { await load() } } }
        }
    }
    private func estimate(_ id: String) -> JSONValue { cards["estimates"].list.first { $0["cardId"].text == id } ?? .null }
    private func load() async {
        guard !store.demo, !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        do { cards = try await store.json("api/credit-cards"); liabilities = try await store.json("api/liabilities") }
        catch { self.error = RequestFeedback.refresh(error) }
    }
}
struct CardAccountSummary: View {
    @Environment(\.theme) private var theme
    let card: JSONValue
    let estimate: JSONValue
    var showsChevron = true
    var body: some View {
        Panel {
            HStack { Text(card["name"].text).font(.headline); Spacer(); if showsChevron { Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary) } }
            if card["balance"] != .null { MetricLine(label:"Recorded balance",value:card["balance"].number) }
            else { Text("Add a confirmed balance").foregroundStyle(.secondary) }
            if estimate["available"].flag { MetricLine(label:"Estimated today",value:estimate["current"].number).foregroundStyle(theme.accent) }
            else { Text("Estimate needs a dated balance and APR").font(.caption).foregroundStyle(.secondary) }
            HStack {
                Text(card["apr"] == .null ? "APR needed" : "APR \(card["apr"].text)%")
                Spacer()
                Text(card["dueDay"] == .null ? "No linked due date" : "Due day \(Int(card["dueDay"].number))")
            }.font(.caption).foregroundStyle(.secondary)
            if card["archived"].flag { Text("Archived").font(.caption) }
            if card["limit"].number > 0 && card["balance"] != .null {
                CreditUseView(balance:card["balance"].number,limit:card["limit"].number)
            }
        }
    }
}
struct CreditUseView: View {
    @Environment(\.theme) private var theme
    let balance: Double
    let limit: Double
    private var ratio: Double { limit > 0 ? balance/limit : 0 }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            ProgressView(value:min(1,max(0,ratio))).tint(theme.accent)
            Text(String(format:"%.1f%%",ratio*100)+" of recorded limit used").font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children:.combine)
    }
}
struct CardAccountView: View {
    @EnvironmentObject private var store: BillsStore
    let id: String
    @Binding var portfolio: JSONValue
    var moved: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var moving = false
    @State private var editing = false
    private var card: JSONValue { portfolio["cards"].list.first { $0["id"].text == id } ?? .null }
    private var estimate: JSONValue { portfolio["estimates"].list.first { $0["cardId"].text == id } ?? .null }
    var body: some View {
        List {
            Section { CardAccountSummary(card:card,estimate:estimate,showsChevron:false) }
            Section("Recorded details") {
                Text("Balance as of \(Dates.label(card["balanceAsOf"].text))").font(.subheadline)
                if card["payment"] != .null { MetricLine(label:"Monthly payment",value:card["payment"].number) }
                if card["limit"] != .null { MetricLine(label:"Credit limit",value:card["limit"].number) }
                Button("Update card details",systemImage:"square.and.pencil") { editing = true }.disabled(store.snapshot?.viewOnly != false)
                if !card["archived"].flag {
                    Button("Move to payment plan", systemImage:"arrow.right.circle") { moving = true }
                        .disabled(store.snapshot?.viewOnly != false || store.demo)
                }
                NavigationLink { DebtPlannerView(bonus:false) } label: { Label("Compare payoff options",systemImage:"arrow.down.right.circle") }
            }
            Section("Month-by-month estimates") {
                if !estimate["available"].flag { Text("Enter a confirmed balance, its date, and APR to see estimates.") }
                ForEach(estimate["months"].list.indices,id:\.self) { i in
                    let m = estimate["months"].list[i]
                    VStack(alignment:.leading,spacing:6) {
                        MetricLine(label:Dates.monthLabel(m["month"].text),value:m["ending"].number)
                        Text("Interest \(m["interest"].number.dollars) · planned payments \(m["planned"].number.dollars)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Estimates use the recorded APR and scheduled payments, with no new purchases or fees assumed. Confirm issuer balances before paying.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle(card["name"].text).billsTitleStyle()
        .sheet(isPresented:$moving) {
            MoveCardToPlan(card:card, revision:portfolio["revision"].number) { updated in
                moving = false
                portfolio = updated
                dismiss()
                moved?()
            }.billsSheetSize()
        }
        .sheet(isPresented:$editing) { CardBalanceEditor(card:card,revision:Int(portfolio["revision"].number)) { portfolio = $0 }.billsSheetSize() }
        .refreshable { do { portfolio = try await store.json("api/credit-cards") } catch { store.error = RequestFeedback.refresh(error) } }
    }
}
struct LiabilityAccountView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @Binding var portfolio: JSONValue
    @State private var editing = false
    @State private var confirmRemoval = false
    @State private var removalError: String?
    private var item: JSONValue { portfolio["items"].list.first { $0["id"].text == id } ?? .null }
    var body: some View {
        List {
            Section(item["name"].text) {
                if item["balance"] != .null { MetricLine(label:"Recorded balance",value:item["balance"].number) }
                Text("As of \(Dates.label(item["balanceAsOf"].text))").font(.caption).foregroundStyle(.secondary)
                Text(item["apr"] == .null ? "APR needed" : "APR \(item["apr"].text)%")
                MetricLine(label:"New charges / month",value:item["monthlyCharge"].number)
                if item["payment"].number > 0 { MetricLine(label:"Fixed payment",value:item["payment"].number) }
                if item["archived"].flag { Text("Archived · excluded from active planning").font(.caption) }
                if !bonusEnabled(item) { Label("Excluded from Bonus Sandbox", systemImage:"gift").font(.caption) }
                Button("Edit liability",systemImage:"square.and.pencil") { editing = true }.disabled(store.snapshot?.viewOnly != false)
            }
            Section("Payments") {
                if !item["linkedBillId"].text.isEmpty {
                    Text("This account is linked to an existing bill. Manage its schedule in Hub → Recurring bills to avoid duplicate payments.")
                    Button("Open Hub",systemImage:"slider.horizontal.3") { NotificationRoute.shared.tab = .manage }
                } else {
                    NavigationLink { LiabilityPaymentView(item:item,revision:Int(portfolio["revision"].number),portfolio:$portfolio) } label: { Label("Plan payments",systemImage:"calendar.badge.plus") }
                        .disabled(item["archived"].flag || store.snapshot?.viewOnly != false)
                }
                ForEach(planned.indices,id:\.self) { i in
                    let p = planned[i]
                    MetricLine(label:Dates.label(p.date ?? String(p.id.prefix(10))),value:abs(p.amount))
                }
            }
            if !fixedRows.isEmpty {
                Section("Configured fixed-payment estimate") {
                    Text("Next 24 payments under the recorded balance, APR and new monthly charges. These estimates are not automatically added to Calendar.").font(.footnote).foregroundStyle(.secondary)
                    ForEach(fixedRows.indices,id:\.self) { i in
                        let row = fixedRows[i]
                        VStack(alignment:.leading) { MetricLine(label:Dates.label(row["date"].text),value:row["payment"].number); Text("Remaining \(row["ending"].number.dollars)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            if let removalError { Section { Text(removalError).foregroundStyle(Theme.coral) } }
            Section { Button("Remove from tracking",role:.destructive) { confirmRemoval = true }.disabled(store.snapshot?.viewOnly != false) }
        }.navigationTitle("Liability").billsTitleStyle()
        .sheet(isPresented:$editing) { LiabilityEditor(item:item,portfolio:$portfolio).billsSheetSize() }
        .confirmationDialog("Remove from tracking? Existing calendar payments will stay in place.",isPresented:$confirmRemoval,titleVisibility:.visible) {
            Button("Remove from tracking",role:.destructive) {
                Task { do { portfolio = try await store.json("api/liabilities/remove",body:["id":id,"revision":portfolio["revision"].number]); dismiss() } catch { removalError = RequestFeedback.message(error) } }
            }
        }
        .refreshable { do { portfolio = try await store.json("api/liabilities") } catch { store.error = RequestFeedback.refresh(error) } }
    }
    private var planned: [Payment] {
        var ids = Set(portfolio["planned"].list.filter { $0["liabilityId"].text == id }.map { $0["id"].text })
        let linked = item["linkedBillId"].text
        if !linked.isEmpty {
            ids.insert(linked)
            for source in store.workspace["sources"].list where source["splitSourceBillId"].text == linked { ids.insert(source["id"].text) }
        }
        return (store.snapshot?.days ?? []).flatMap(\.items).filter { ids.contains($0.sourceId ?? "") }.sorted { ($0.date ?? "") < ($1.date ?? "") }
    }
    private var fixedRows: [JSONValue] { Array(item["amortization"]["rows"].list.filter { $0["date"].text >= Dates.today }.prefix(24)) }
}
struct LiabilityEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let item: JSONValue
    @Binding var portfolio: JSONValue
    @State private var name: String
    @State private var category: String
    @State private var balance: String
    @State private var apr: String
    @State private var payment: String
    @State private var charges: String
    @State private var date: Date
    @State private var firstDate: Date
    @State private var linkedBill: String
    @State private var includeInBonus: Bool
    @State private var archived: Bool
    init(item: JSONValue,portfolio: Binding<JSONValue>) {
        self.item = item; _portfolio = portfolio
        _name = State(initialValue:item["name"].text); _category = State(initialValue:item["category"].text.isEmpty ? "Other liability" : item["category"].text)
        _balance = State(initialValue:item["balance"].text); _apr = State(initialValue:item["apr"].text); _payment = State(initialValue:item["payment"].text)
        _charges = State(initialValue:item["monthlyCharge"] == .null ? "0" : item["monthlyCharge"].text)
        _date = State(initialValue:Dates.date(item["balanceAsOf"].text)); _firstDate = State(initialValue:Dates.date(item["firstDate"].text))
        _includeInBonus = State(initialValue: bonusEnabled(item))
        _linkedBill = State(initialValue:item["linkedBillId"].text); _archived = State(initialValue:item["archived"].flag)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    TextField("Name",text:$name).sparedayEntryField()
                    TextField("Category",text:$category).sparedayEntryField()
                    MoneyField(title:"Recorded balance ($)",value:$balance)
                    DatePicker("Balance as of",selection:$date,in:...Date(),displayedComponents:.date)
                    MoneyField(title:"APR (%) · enter 0 if interest-free",value:$apr)
                    MoneyField(title:"New charges each month ($)",value:$charges)
                    Toggle("Include in Bonus Sandbox", isOn:$includeInBonus)
                    Text("Turning this off keeps scheduled payments in cash flow and excludes this debt from bonus allocations.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Archived",isOn:$archived)
                }
                Section("Schedule") {
                    MoneyField(title:"Fixed monthly payment ($, optional)",value:$payment)
                    if (Double(payment) ?? 0) > 0 { DatePicker("First fixed payment",selection:$firstDate,displayedComponents:.date) }
                    Picker("Linked bill",selection:$linkedBill) {
                        Text("Not linked").tag("")
                        ForEach(portfolio["bills"].list.indices,id:\.self) { i in let bill = portfolio["bills"].list[i]; Text(bill["name"].text).tag(bill["id"].text) }
                    }
                    Text("Creating or editing an account does not add payments. Link an existing bill or preview a separate payment plan before saving it to Calendar.").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle(item == .null ? "Add liability" : "Edit liability").billsTitleStyle()
            .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .saveCancelEditor(disabled:name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) {
                var value = item.any as? [String:Any] ?? [:]
                value["includeInBonus"] = includeInBonus
                value["name"] = name; value["category"] = category; value["balance"] = balance; value["apr"] = apr; value["payment"] = payment; value["monthlyCharge"] = charges
                value["balanceAsOf"] = Dates.iso(date); value["firstDate"] = Dates.iso(firstDate); value["linkedBillId"] = linkedBill; value["archived"] = archived
                portfolio = try await store.json("api/liabilities",body:["revision":portfolio["revision"].number,"item":value]); dismiss()
            }
        }
    }
}
struct LiabilityPaymentView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    let item: JSONValue
    let revision: Int
    @Binding var portfolio: JSONValue
    @State private var mode = "calendar"
    @State private var strategy = "early"
    @State private var start = Date()
    @State private var end = Dates.date("2027-12-31")
    @State private var months = 3
    @State private var buffer = "950"
    @State private var result: JSONValue = .null
    @State private var reviewed: [String:Any] = [:]
    @State private var message: String?
    private var signature: String { let parts: [String] = [mode,strategy,Dates.iso(start),Dates.iso(end),String(months),buffer]; return parts.joined(separator:"|") }
    private var input: [String:Any] { ["itemId":item["id"].text,"revision":revision,"mode":mode,"strategy":strategy,"start":Dates.iso(start),"end":Dates.iso(end),"months":months,"buffer":Double(buffer) ?? -1] }
    var body: some View {
        Form {
            Section(item["name"].text) {
                if item["payment"].number > 0 {
                    Picker("Plan",selection:$mode) { Text("Use calendar capacity").tag("calendar"); Text("Configured fixed payments").tag("fixed") }
                }
                if mode == "calendar" {
                    DatePicker("Start",selection:$start,displayedComponents:.date)
                    DatePicker("Through",selection:$end,displayedComponents:.date)
                    Picker("Approach",selection:$strategy) { Text("Pay earlier").tag("early"); Text("Spread payments").tag("spread") }
                } else { Stepper("Payments: \(months)",value:$months,in:1...24) }
                MoneyField(title:"Protected cash buffer ($)",value:$buffer)
                AsyncAction(title:"Preview payments",disabled:store.snapshot?.viewOnly != false) {
                    let version = signature, payload = input
                    let answer = try await store.json("api/liabilities/preview",body:payload)
                    if version == signature { reviewed = payload; result = answer; message = nil }
                }
                Text("Payments are planned against the shared calendar. No money is sent.").font(.footnote).foregroundStyle(.secondary)
            }
            if result != .null {
                Section("Calendar impact") {
                    if result["earmarked"].number > 0 { MetricLine(label:"Bill-pay earmarks protected",value:result["earmarked"].number) }
                    if result["lowest"] != .null { MetricLine(label:"Lowest cash before",value:result["beforeLowest"].number); MetricLine(label:"Lowest cash after",value:result["lowest"].number) }
                    MetricLine(label:"Payments added",value:result["total"].number)
                    if result["remainingRecorded"] != .null { MetricLine(label:"Unallocated recorded balance",value:result["remainingRecorded"].number) }
                    ForEach(result["payments"].list.indices,id:\.self) { i in let p = result["payments"].list[i]; MetricLine(label:Dates.label(p["date"].text),value:p["amount"].number) }
                    if !result["safe"].flag { Text("This plan falls below your cash buffer.").foregroundStyle(Theme.coral) }
                    AsyncAction(title:"Add payments to Calendar",disabled:!result["safe"].flag || result["payments"].list.isEmpty || store.snapshot?.viewOnly != false) {
                        var payload = reviewed; payload["fingerprint"] = result["fingerprint"].text
                        let answer = try await store.json("api/liabilities/payments",body:payload)
                        await store.refresh(); result = .null; message = "Added \(Int(answer["saved"].number)) planned payments."
                        do { portfolio = try await store.json("api/liabilities") } catch { message = "Payments were added. Pull to refresh the account to see its latest schedule." }
                    }
                }
            }
            if let message { Text(message).foregroundStyle(theme.accent) }
        }.navigationTitle("Plan liability payments").billsTitleStyle()
        .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
        .onChange(of:signature) { result = .null; message = nil }
    }
}

private func bonusEnabled(_ item: JSONValue) -> Bool {
    if item["includeInBonus"] != .null { return item["includeInBonus"].flag }
    return !item["fixedPaymentPlan"].flag && item["category"].text.lowercased() != "fixed payment plan"
}

private struct MoveCardToPlan: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let card: JSONValue
    let revision: Double
    let saved: (JSONValue) -> Void
    @State private var data: JSONValue = .null
    @State private var target = "choose"
    @State private var error: String?
    @State private var confirm = false
    @State private var saving = false
    private var items: [JSONValue] {
        data["items"].list.filter { !$0["archived"].flag && $0["originCardId"].text.isEmpty }
    }
    private var destination: String {
        items.first { $0["id"].text == target }?["name"].text ?? "a new liability"
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Credit card") { Text(card["name"].text).font(.headline) }
                if data != .null {
                    Section("Destination") {
                        Picker("Liability", selection:$target) {
                            Text("Choose a liability").tag("choose")
                            ForEach(items.indices, id: \.self) { i in
                                let item = items[i]
                                Text(item["name"].text + " · " + item["balance"].number.dollars).tag(item["id"].text)
                            }
                            Text("Create new liability").tag("")
                        }
                        Text("Choose the plan you already entered to keep its terms and combine balance history. Calendar payments stay unchanged.").font(.footnote)
                        Text("This plan will be excluded from Bonus Sandbox. You can change that in Edit liability.").font(.footnote)
                    }
                    Button("Move to payment plan") { confirm = true }.disabled(target == "choose")
                } else if error == nil { ProgressView("Loading liabilities") }
                if let error {
                    Text(error).foregroundStyle(Theme.coral)
                    Button("Reload liabilities") { Task { await load() } }
                }
            }.formStyle(.grouped).navigationTitle("Move to payment plan").billsTitleStyle()
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
            .disabled(saving).interactiveDismissDisabled(saving)
            .task { await load() }
            .alert("Move \(card["name"].text) to \(destination)?", isPresented:$confirm) {
                Button("Cancel",role:.cancel) {}
                Button("Move") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            let updated = try await store.json("api/credit-cards/move-plan", body:[
                                "revision":revision,"liabilityRevision":data["revision"].number,
                                "id":card["id"].text,"target":target])
                            saved(updated)
                        } catch { self.error = RequestFeedback.message(error) }
                    }
                }
            } message: { Text("The account will move out of Credit cards. This change cannot be undone in the app.") }
        }
    }
    @MainActor private func load() async {
        do {
            data = try await store.json("api/liabilities")
            target = "choose"
            error = nil
        } catch { self.error = RequestFeedback.refresh(error) }
    }
}
