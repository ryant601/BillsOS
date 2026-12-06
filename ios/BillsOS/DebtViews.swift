import SwiftUI

struct DebtPlannerView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    let bonus: Bool
    @AppStorage("bonus-gross") private var gross = ""
    @AppStorage("bonus-net") private var net = ""
    @AppStorage("bonus-reno") private var reno = "0"
    @AppStorage("bonus-reserve") private var reserve = "0"
    @AppStorage("bonus-cushion") private var cushion = "0"
    @AppStorage("bonus-rate") private var withholding = "35"
    @AppStorage("bonus-mode") private var netMode = "actual"
    @AppStorage("bonus-date") private var payout = "2027-03-10"
    @AppStorage("bonus-lmcc") private var lmcc = true
    @AppStorage("bonus-allocations") private var savedAllocations = "{}"
    @AppStorage("bonus-floor") private var savedFloor = "950"
    @AppStorage("bonus-local-edited") private var localEdited = 0.0
    @AppStorage("bonus-scheduled") private var scheduled = false
    @State private var extra = "0"
    @State private var lump = "0"
    @State private var months = 3
    @State private var start = Date()
    @State private var floor = "950"
    @State private var cards: JSONValue = .null
    @State private var result: JSONValue = .null
    @State private var reviewed: [String:Any] = [:]
    @State private var allocations: [String:String] = [:]
    @State private var planId = UUID().uuidString
    @State private var selected: SourceSelection?
    @State private var message: String?
    @State private var comparisonName = ""
    private var date: Binding<Date> { Binding(get:{Dates.date(payout)},set:{payout = Dates.iso($0)}) }
    private var takeHome: Double {
        if netMode != "estimate" { return Double(net) ?? 0.0 }
        let grossAmount: Double = Double(gross) ?? 0.0
        let rate: Double = Double(withholding) ?? 0.0
        let factor: Double = 1.0 - rate / 100.0
        let cents: Double = (grossAmount * factor * 100.0).rounded()
        return cents / 100.0
    }
    private var debtBudget: Double {
        let renovation: Double = Double(reno) ?? 0.0
        let savings: Double = Double(reserve) ?? 0.0
        let buffer: Double = Double(cushion) ?? 0.0
        return takeHome - renovation - savings - buffer
    }
    private var signature: String {
        let amounts: [String] = [gross,net,reno,reserve,cushion,withholding]
        let timing: [String] = [netMode,payout,floor,Dates.iso(start)]
        let regular: [String] = [extra,lump,String(months)]
        let flags = "\(lmcc)|\(scheduled)"
        let keys = allocations.keys.sorted()
        let custom = keys.map { key in key+"="+(allocations[key] ?? "") }.joined(separator:";")
        var parts: [String] = amounts
        parts.append(contentsOf:timing)
        parts.append(contentsOf:regular)
        parts.append(flags)
        parts.append(custom)
        return parts.joined(separator:"|")
    }
    private var input: [String:Any] {
        var value: [String:Any] = ["planId":planId,"start":bonus ? payout : Dates.iso(start),"buffer":Double(floor) ?? -1,"months":months,"extra":Double(extra) ?? -1,"lump":Double(lump) ?? -1,"bonus":0,"includeLmcc":bonus && lmcc,"alreadyScheduled":bonus && scheduled]
        if bonus {
            value["sandbox"] = ["gross":gross,"net":net,"netMode":netMode,"withholding":withholding,"reno":reno,"reserve":reserve,"cushion":cushion]
            value["allocations"] = allocations
            value["payoutDateVersion"] = "2027-03-10"
            value["updatedAt"] = ISO8601DateFormatter().string(from:Date())
        }
        return value
    }
    var body: some View {
        Form {
            if bonus { bonusFields } else { regularFields }
            Section {
                MoneyField(title:"Protected cash floor ($)",value:$floor)
                AsyncAction(title:"Compare scenarios",disabled:store.demo || store.snapshot?.viewOnly != false) {
                    let version = signature
                    planId = UUID().uuidString
                    let payload = input
                    if bonus { try await saveDraft(payload) }
                    let answer = try await store.json("api/credit-cards/debt-scenarios",body:payload)
                    if signature == version { reviewed = payload; result = answer; message = nil }
                }
                if bonus { AsyncAction(title:"Save bonus inputs",disabled:store.demo || store.snapshot?.viewOnly != false) { try await saveDraft(input); message = "Bonus inputs saved across devices." } }
                if let message { Text(message).font(.footnote).foregroundStyle(theme.accent) }
            }
            if result != .null {
                Section("Keep a named comparison") {
                    TextField("Name, e.g. March cash-flow relief",text:$comparisonName)
                    Text("Use Keep comparison under a scenario to revisit it later without changing the calendar.").font(.footnote)
                }
                comparison
            }
            Section("Recorded card balances") {
                Text("Tap a card to update its confirmed balance, balance date, or APR before comparing.").font(.footnote)
                ForEach(cards["cards"].list.indices,id:\.self) { i in
                    let card = cards["cards"].list[i]
                    Button { selected = SourceSelection(value:card) } label: {
                        HStack { Text(card["name"].text); Spacer(); Text(card["balance"] == .null ? "Add balance" : card["balance"].number.dollars) }
                    }.disabled(store.demo || store.snapshot?.viewOnly != false)
                }
            }
        }.navigationTitle(bonus ? "Bonus Sandbox" : "Debt planning")
        .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
        .onChange(of:signature) { result = .null; message = nil; if bonus { localEdited = Date().timeIntervalSince1970; savedFloor = floor; if let data = try? JSONEncoder().encode(allocations) { savedAllocations = String(data:data,encoding:.utf8) ?? "{}" } } }
        .task {
            let previousLocalEdit = localEdited
            if bonus { floor = savedFloor; if let data = savedAllocations.data(using:.utf8), let values = try? JSONDecoder().decode([String:String].self,from:data) { allocations = values } }
            do { cards = try await store.json("api/credit-cards")
            let draft = cards["bonusDraft"]
            if bonus, let edited = Dates.timestamp(draft["updatedAt"].text), edited.timeIntervalSince1970 > previousLocalEdit {
                let b = draft["sandbox"]
                gross = b["gross"].text; net = b["net"].text; reno = b["reno"].text; reserve = b["reserve"].text; cushion = b["cushion"].text; withholding = b["withholding"].text; netMode = b["netMode"].text
                payout = draft["start"].text.isEmpty ? "2027-03-10" : draft["start"].text
                floor = draft["buffer"].text; lmcc = draft["includeLmcc"].flag; scheduled = draft["alreadyScheduled"].flag
                if case .object(let values) = draft["allocations"] { allocations = values.mapValues(\.text) }
                localEdited = edited.timeIntervalSince1970
            }
        } catch { message = error.localizedDescription } }
        .sheet(item:$selected) { selection in CardBalanceEditor(card:selection.value,revision:Int(cards["revision"].number)) { updated in cards = updated; result = .null } }
    }
    private var bonusFields: some View {
        Group {
            Section("Bonus & earmarks") {
                DatePicker("Payout date",selection:date,displayedComponents:.date)
                MoneyField(title:"Gross bonus ($)",value:$gross)
                Picker("Take-home amount",selection:$netMode) { Text("Actual net").tag("actual"); Text("Estimate deductions").tag("estimate") }
                if netMode == "estimate" { MoneyField(title:"All-in deduction estimate (%)",value:$withholding) }
                else { MoneyField(title:"Net bonus ($)",value:$net) }
                MoneyField(title:"Home renovations ($)",value:$reno)
                MoneyField(title:"Savings reserve ($)",value:$reserve)
                MoneyField(title:"Keep in bill-pay cushion ($)",value:$cushion)
                MetricLine(label:"Take-home",value:takeHome)
                MetricLine(label:"Available for debt",value:debtBudget).foregroundStyle(debtBudget < 0 ? Theme.coral : Theme.positive)
                Toggle("Consider 2027 LMCC dues",isOn:$lmcc)
                Toggle("Funding already on calendar",isOn:$scheduled)
                Text("Home renovations and savings stay outside the bill-pay forecast. Only the debt budget and any bill-pay cushion enter it. Balances are estimated on your payout date.").font(.footnote).foregroundStyle(.secondary)
            }
            DisclosureGroup("Custom allocation (optional)") {
                ForEach(cards["cards"].list.indices,id:\.self) { i in
                    let card = cards["cards"].list[i], id = card["id"].text
                    MoneyField(title:card["name"].text+" ($)",value:Binding(get:{allocations[id] ?? ""},set:{allocations[id] = $0}))
                }
            }
        }
    }
    private var regularFields: some View {
        Section("Additional debt payments") {
            MoneyField(title:"Extra each month ($)",value:$extra)
            MoneyField(title:"One-time extra ($)",value:$lump)
            DatePicker("First payment",selection:$start,displayedComponents:.date)
            Stepper("Months: \(months)",value:$months,in:1...24)
        }
    }
    private var comparison: some View {
        Group {
            Section("Coverage") {
                MetricLine(label:"Bill-pay earmarks protected",value:result["earmarked"].number)
                MetricLine(label:"Effective cash floor",value:result["buffer"].number)
                Text("\(Int(result["modeled"].number)) accounts · through \(result["through"].text)")
                ForEach(["excluded","unlinked","omitted"],id:\.self) { key in
                    if !result[key].list.isEmpty { Text("\(key.capitalized): \(result[key].list.map(\.text).joined(separator:", "))").font(.footnote).foregroundStyle(Theme.coral) }
                }
                Text("Estimates assume fixed APRs and no new charges. Potential monthly relief requires confirmed payoff and removal of future payments; saving a scenario does not stop recurring bills. LMCC relief ends in December 2027.").font(.footnote).foregroundStyle(.secondary)
                if result["lmccAssumed"].flag { Text("LMCC uses an assumed $3,000 January balance and $250 monthly payments. Assumed installments are preview-only.").font(.footnote) }
            }
            ForEach(result["scenarios"].list.indices,id:\.self) { i in
                let plan = result["scenarios"].list[i]
                Section {
                    AsyncAction(title:"Keep comparison · "+plan["strategy"].text.capitalized,disabled:comparisonName.trimmingCharacters(in:.whitespaces).isEmpty) {
                        try await store.plan("scenario",values:["name":comparisonName,"input":reviewed,"strategy":plan["strategy"].text,"fingerprint":result["fingerprint"].text])
                        message = "Comparison kept in Your plan → Scenarios. Calendar unchanged."
                    }
                }
                DebtScenarioCard(plan:plan,baseline:result["scenarios"].list.first ?? .null,through:result["through"].text) {
                    _ = try await store.json("api/credit-cards/debt-scenarios/save",body:["input":reviewed,"planId":planId,"strategy":plan["strategy"].text,"fingerprint":result["fingerprint"].text])
                    await store.refresh(); result = .null; message = "Debt plan added to your shared calendar. No money has been sent."
                }
            }
        }
    }
    private func saveDraft(_ value: [String:Any]) async throws {
        let latest = try await store.json("api/credit-cards")
        _ = try await store.json("api/credit-cards/bonus-draft",body:["revision":latest["revision"].number,"input":value])
        cards = try await store.json("api/credit-cards")
    }
}
struct DebtScenarioCard: View {
    let plan: JSONValue
    let baseline: JSONValue
    let through: String
    let save: () async throws -> Void
    private var title: String { ["baseline":"Current plan","avalanche":"Reduce interest","snowball":"Clear smaller balances","relief":"Free up monthly cash","lmcc":"Clear LMCC dues first","custom":"Your allocation"][plan["strategy"].text] ?? "Scenario" }
    var body: some View {
        Section(title) {
            MetricLine(label:"Debt payments added",value:plan["deployed"].number)
            MetricLine(label:"Potential monthly outflow freed",value:plan["monthlyRelief"].number).foregroundStyle(Theme.positive)
            MetricLine(label:"Estimated interest saved",value:baseline["interest"].number-plan["interest"].number)
            MetricLine(label:"Remaining debt at forecast end",value:plan["remaining"].number)
            MetricLine(label:"Lowest projected cash",value:plan["lowest"].number)
            Text("Low on \(Dates.label(plan["lowestDate"].text)) · \(plan["safe"].flag ? "Meets cash floor" : "Below cash floor")").font(.footnote).foregroundStyle(plan["safe"].flag ? Theme.positive : Theme.coral)
            if plan["temporaryRelief"].number > 0 { Text("Includes \(plan["temporaryRelief"].number.dollars)/month in temporary LMCC relief.").font(.footnote) }
            DisclosureGroup("Estimated balances on deployment date") {
                ForEach(plan["atDeployment"].list.indices,id:\.self) { i in
                    let a = plan["atDeployment"].list[i]
                    MetricLine(label:a["name"].text,value:a["balance"].number).font(.footnote)
                }
            }
            DisclosureGroup("Where the money goes") {
                ForEach(plan["payments"].list.indices,id:\.self) { i in
                    let p = plan["payments"].list[i]
                    Text("\(p["name"].text) · \(p["amount"].number.dollars) · \(Dates.label(p["date"].text))").font(.footnote)
                }
                ForEach(plan["accounts"].list.indices,id:\.self) { i in
                    let a = plan["accounts"].list[i]
                    Text("\(a["name"].text): \(a["remaining"].number.dollars) remaining\(a["paidOn"].text.isEmpty ? "" : " · payoff "+a["paidOn"].text)").font(.footnote)
                }
            }
            DisclosureGroup("Monthly impact") {
                ForEach(plan["monthly"].list.indices,id:\.self) { i in
                    let m = plan["monthly"].list[i]
                    VStack(alignment:.leading) {
                        Text(Dates.monthLabel(m["month"].text)).bold()
                        Text("Debt: \(m["debt"].number.dollars) · potential bill relief: \(m["possibleRelief"].number.dollars)")
                        Text("Cash with bills retained: \(m["ending"].number.dollars)")
                    }.font(.footnote)
                }
            }
            if plan["strategy"].text != "baseline" {
                AsyncAction(title:"Add this plan to calendar",disabled:!plan["safe"].flag || plan["payments"].list.isEmpty,action:save)
            }
        }
    }
}
struct CardBalanceEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let card: JSONValue
    let revision: Int
    let saved: (JSONValue) -> Void
    @State private var balance: String
    @State private var apr: String
    @State private var payment: String
    @State private var limit: String
    @State private var date: Date
    init(card: JSONValue,revision: Int,saved: @escaping (JSONValue)->Void) {
        self.card = card; self.revision = revision; self.saved = saved
        _balance = State(initialValue:card["balance"].text); _apr = State(initialValue:card["apr"].text)
        _payment = State(initialValue:card["payment"].text); _limit = State(initialValue:card["limit"].text)
        _date = State(initialValue:Dates.date(card["balanceAsOf"].text))
    }
    var body: some View {
        NavigationStack {
            Form {
                Text(card["name"].text).font(.headline)
                MoneyField(title:"Confirmed balance ($)",value:$balance)
                MoneyField(title:"APR (%)",value:$apr)
                MoneyField(title:"Monthly payment ($, optional)",value:$payment)
                MoneyField(title:"Credit limit ($, optional)",value:$limit)
                Text("Payment and limit values update the tracker. Change scheduled bill amounts in Manage.").font(.footnote).foregroundStyle(.secondary)
                DatePicker("Balance as of",selection:$date,in:...Date(),displayedComponents:.date)
                AsyncAction(title:"Save confirmed balance") {
                    var value = card.any as? [String:Any] ?? [:]
                    value["balance"] = Double(balance) ?? -1; value["apr"] = Double(apr) ?? -1; value["balanceAsOf"] = Dates.iso(date)
                    if payment.isEmpty { value["payment"] = NSNull() } else { value["payment"] = Double(payment) ?? -1.0 }
                    if limit.isEmpty { value["limit"] = NSNull() } else { value["limit"] = Double(limit) ?? -1.0 }
                    let answer = try await store.json("api/credit-cards",body:["revision":revision,"card":value]); saved(answer); dismiss()
                }
            }.navigationTitle("Card details").environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
