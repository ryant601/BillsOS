import SwiftUI
import Charts

struct ReportCategory: Identifiable { let name: String; let amount: Double; var id: String { name } }
struct ForecastReportsView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var deliveryRefresh = 0
    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    if store.signedIn && !store.demo && store.snapshot?.viewOnly == false {
                        NavigationLink { MonthlySpendingHistory() } label: {
                            Panel {
                                HStack {
                                    Label("Monthly spending trends",systemImage:"chart.xyaxis.line")
                                    Spacer()
                                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                }
                            }
                        }.buttonStyle(.plain)
                        NavigationLink { BiweeklySpendingReport() } label: {
                            Panel {
                                HStack {
                                    Label("Biweekly spending comparison",systemImage:"chart.bar.xaxis")
                                    Spacer()
                                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                }
                            }
                        }.buttonStyle(.plain)
                        DeliveryIncomeCard(refreshID:deliveryRefresh)
                        RetirementReportCard(refreshID: deliveryRefresh)
                    }
                    NavigationLink { HouseholdForecastReport() } label: {
                        Panel {
                            HStack {
                                Label("Household cash-flow forecast",systemImage:"calendar")
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                            }
                        }
                    }.buttonStyle(.plain)
                }.padding(20)
            }.refreshable { deliveryRefresh += 1 }
        }.navigationTitle("Reports")
    }
}

private struct HouseholdForecastReport: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @State private var report: JSONValue = .null
    @State private var from = ""
    @State private var through = ""
    @State private var loading = false
    @State private var error: String?
    private var months: [JSONValue] { report["months"].list }
    private var selected: [JSONValue] { months.filter { $0["key"].text >= from && $0["key"].text <= through } }
    private var endings: [JSONValue] { report["endings"].list.filter { $0["endMonth"].text >= from && $0["endMonth"].text <= through } }
    private func total(_ key: String) -> Double { Double(selected.reduce(Int64(0)) { $0+Int64(($1[key].number*100).rounded()) })/100 }
    private var categories: [ReportCategory] {
        var values: [String:Int64] = [:]
        for month in selected {
            for row in month["rows"].list where row["kind"].text == "expense" {
                values[row["category"].text,default:0] += Int64(row["cents"].number.rounded())
            }
        }
        return values.map { ReportCategory(name:$0.key,amount:Double($0.value)/100) }.sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
    }
    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text("Based on your saved plan.").font(.subheadline).foregroundStyle(.secondary)
                    if loading { ProgressView("Loading forecast reports…") }
                    if let error { Text(error).foregroundStyle(Theme.coral); Button("Try again") { Task { await load() } } }
                    if !months.isEmpty {
                        rangePicker
                        if !selected.isEmpty {
                            totals
                            ForecastReportCharts(months:selected)
                            categoryPanel
                            monthlyPanel
                            if !endings.isEmpty { endingPanel }
                        }
                    } else if !loading && error == nil { Text(store.demo ? "Sign in to see reports for your saved plan." : "No forecast months available.") }
                }.padding(20)
            }.refreshable { await load() }
        }.navigationTitle("Household forecast").task { await load() }.onChange(of:phase) { _, next in if next == .active { Task { await load() } } }
    }
    private var rangePicker: some View {
        Panel {
            Picker("From",selection:$from) { ForEach(months.indices,id:\.self) { i in Text(Dates.monthLabel(months[i]["key"].text)).tag(months[i]["key"].text) } }
            Picker("Through",selection:$through) { ForEach(months.indices,id:\.self) { i in Text(Dates.monthLabel(months[i]["key"].text)).tag(months[i]["key"].text) } }
            HStack {
                Button("This month") { chooseRange(1) }
                Spacer()
                Button("Next 12") { chooseRange(12) }
                Spacer()
                Button("All") { from = months.first?["key"].text ?? ""; through = months.last?["key"].text ?? "" }
            }.font(.footnote)
        }.onChange(of:from) { if from > through { through = from } }
        .onChange(of:through) { if through < from { from = through } }
    }
    private var totals: some View {
        Panel {
            Label("Selected forecast",systemImage:"chart.bar.xaxis").font(.headline)
            MetricLine(label:"Income",value:total("income"))
            MetricLine(label:"Bills & expenses",value:total("expenses"))
            if total("transferIn") != 0 { MetricLine(label:"Transfers in",value:total("transferIn")) }
            MetricLine(label:"Transfers out",value:total("transferOut"))
            MetricLine(label:"Net cash flow",value:total("net"))
            if total("adjustments") != 0 { MetricLine(label:"Balance adjustments",value:total("adjustments")) }
            if let last = selected.last { MetricLine(label:"Final projected cash",value:last["ending"].number) }
            Text("Transfers and balance corrections are separated from bills and expenses. Paid checkmarks do not change the forecast.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var categoryPanel: some View {
        Panel {
            Label("Where the plan goes",systemImage:"square.grid.2x2").font(.headline)
            if categories.isEmpty { Text("No bills or expenses in this range.").foregroundStyle(.secondary) }
            ForEach(categories.prefix(8)) { category in MetricLine(label:category.name,value:category.amount) }
            Text("Scheduled bills and expenses by category. Account transfers are excluded.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var monthlyPanel: some View {
        Panel {
            Label("Month by month",systemImage:"calendar").font(.headline)
            ForEach(selected.indices,id:\.self) { i in
                let month = selected[i]
                DisclosureGroup(Dates.monthLabel(month["key"].text)) {
                    VStack(alignment:.leading,spacing:10) {
                        MetricLine(label:"Starting cash",value:month["starting"].number)
                        MetricLine(label:"Income",value:month["income"].number)
                        MetricLine(label:"Bills & expenses",value:month["expenses"].number)
                        MetricLine(label:"Transfers out",value:month["transferOut"].number)
                        MetricLine(label:"Ending cash",value:month["ending"].number)
                        MetricLine(label:"Lowest cash",value:month["low"].number).foregroundStyle(month["low"].number < 0 ? Theme.coral : Theme.positive)
                        Text("Low on \(Dates.label(month["lowDate"].text))").font(.caption).foregroundStyle(.secondary)
                        NavigationLink { ReportMonthItemsView(month:month) } label: { Label("View scheduled items",systemImage:"list.bullet") }
                    }.padding(.vertical,8)
                }
            }
        }
    }
    private var endingPanel: some View {
        Panel {
            Label("Payments scheduled to end",systemImage:"checkmark.seal").font(.headline)
            ForEach(endings.indices,id:\.self) { i in
                let item = endings[i]
                VStack(alignment:.leading) { MetricLine(label:item["name"].text,value:item["amount"].number); Text("Last configured month: "+Dates.monthLabel(item["endMonth"].text)).font(.caption).foregroundStyle(.secondary) }
            }
            Text("These are configured schedule end dates, not confirmed debt payoffs.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func chooseRange(_ count: Int) {
        let current = String(Dates.today.prefix(7))
        let future = months.filter { $0["key"].text >= current }
        let chosen = Array((future.isEmpty ? months : future).prefix(count))
        from = chosen.first?["key"].text ?? ""; through = chosen.last?["key"].text ?? ""
    }
    private func load() async {
        guard !store.demo, !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        do { report = try await store.json("api/mobile/reports"); if !months.contains(where:{$0["key"].text == from}) || !months.contains(where:{$0["key"].text == through}) { chooseRange(1) } }
        catch { self.error = RequestFeedback.refresh(error) }
    }
}
struct ForecastReportCharts: View {
    @Environment(\.theme) private var theme
    let months: [JSONValue]
    var body: some View {
        Panel {
            Label("Monthly cash flow",systemImage:"chart.bar").font(.headline)
            Chart {
                ForEach(months.indices,id:\.self) { i in
                    let month = months[i], date = Dates.date(month["key"].text+"-01")
                    BarMark(x:.value("Month",date,unit:.month),y:.value("Income",month["income"].number)).foregroundStyle(Theme.positive).position(by:.value("Series","Income"))
                    BarMark(x:.value("Month",date,unit:.month),y:.value("Outflow",month["outflow"].number)).foregroundStyle(Theme.coral).position(by:.value("Series","Outflow"))
                }
            }.frame(height:180)
            HStack { Text("Income").foregroundStyle(Theme.positive); Text("Outflow incl. transfers").foregroundStyle(Theme.coral) }.font(.caption)
            Divider()
            Text("Projected cash").font(.headline)
            Chart {
                ForEach(months.indices,id:\.self) { i in
                    let month = months[i], date = Dates.date(month["key"].text+"-01")
                    LineMark(x:.value("Month",date),y:.value("Month-end cash",month["ending"].number)).foregroundStyle(theme.accent)
                    PointMark(x:.value("Month",date),y:.value("Month-end cash",month["ending"].number)).foregroundStyle(theme.accent)
                    PointMark(x:.value("Month",date),y:.value("Lowest cash",month["low"].number)).foregroundStyle(Theme.coral)
                }
            }.frame(height:160)
            HStack { Text("Month end").foregroundStyle(theme.accent); Text("Lowest day").foregroundStyle(Theme.coral) }.font(.caption)
        }
    }
}
struct ReportMonthItemsView: View {
    let month: JSONValue
    var body: some View {
        List {
            Text("Scheduled forecast items, including transfers and balance adjustments. This is not a bank transaction history.").font(.footnote).foregroundStyle(.secondary)
            ForEach(month["rows"].list.indices,id:\.self) { i in
                let row = month["rows"].list[i]
                VStack(alignment:.leading,spacing:6) {
                    MetricLine(label:row["name"].text,value:row["amount"].number)
                    Text(Dates.label(row["date"].text)+" · "+row["category"].text).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle(Dates.monthLabel(month["key"].text)).billsTitleStyle()
    }
}

private struct DeliveryIncomeCard: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    let refreshID: Int
    @State private var data: JSONValue = .null
    @State private var period = "month"
    @State private var draftMonth = ""
    @State private var draftAmount = ""
    @State private var priorTarget = 0
    @State private var editingGoal = false
    @State private var removingGoal = false
    @State private var goalError: String?
    @State private var chosen = ""
    @State private var showing = false
    @State private var filter = "review"
    @State private var search = ""
    @State private var saving = false
    @State private var error: String?
    @State private var generation = 0

    private var owner: Bool { store.signedIn && !store.demo && store.snapshot?.viewOnly == false }
    private var current: String {
        if period == "all" { return "all" }
        return period == "week" ? WeekWindow().start : String(Dates.today.prefix(7))
    }
    private var key: String { chosen.isEmpty ? current : chosen }
    private var periods: [String] {
        var keys = Set(data["deposits"].list.map { $0[period].text })
        if period == "month" { keys.formUnion(data["goals"].list.map { $0["month"].text }) }
        keys.insert(current)
        return keys.sorted(by:>)
    }
    private var selected: [JSONValue] {
        data["deposits"].list.filter { period == "all" || $0[period].text == key }
    }
    private var summary: JSONValue { data["totals"].list.first { $0["key"].text == key } ?? .null }
    private var platforms: [String] { data["platforms"].list.map { $0.text } }
    private var breakdown: [String] {
        let amounts = summary["byPlatform"]
        return (platforms + ["Unassigned"]).filter { amounts[$0].number > 0 }
            .sorted { amounts[$0].number > amounts[$1].number }
    }
    private var accountBreakdown: some View {
        let sources = data["sources"].list.filter { !$0["name"].text.isEmpty && $0["status"].text != "unavailable" }
        return Group {
            if !sources.isEmpty {
                Text("By account").font(.headline)
                ForEach(sources.indices,id:\.self) { index in
                    let source = sources[index]
                    let mask = source["mask"].text
                    if source["status"].text == "ambiguous" {
                        Text("Multiple connections for ••••\(mask). Excluded from totals.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        MetricLine(label:source["name"].text + " ••••" + mask,
                                   value:summary["byAccount"][mask].number / 100)
                    }
                }
            }
        }
    }
    private func needsReview(_ row: JSONValue) -> Bool {
        row["state"].text == "review" || (row["state"].text == "confirmed" && row["platform"].text.isEmpty)
    }
    private func label(_ value: String) -> String {
        if value == "all" { return "All imported dates" }
        if period == "month" { return Dates.monthLabel(value) }
        return "Week of " + SpendingFunding.postedDate(value)
    }

    var body: some View {
        Panel {
            Label("Delivery income",systemImage:"car.fill").font(.sparedayHeading(.title3))
            if data != .null {
                range
                SparedayValueRow {
                    Text((summary["cents"].number/100).dollars)
                        .font(.system(size:32,weight:.bold,design:.rounded)).monospacedDigit().foregroundStyle(theme.accent)
                } value: {
                    Text("\(Int(summary["count"].number)) confirmed").font(.subheadline).foregroundStyle(.secondary)
                }
                let pending = summary["pendingCents"].number
                if pending > 0 {
                    let posted = summary["cents"].number - pending
                    Label("\((posted/100).dollars) posted · \((pending/100).dollars) pending",systemImage:"clock")
                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                if period == "month" { monthlyGoal }
                if !breakdown.isEmpty { accountBreakdown }
                if !breakdown.isEmpty { Text("By platform").font(.headline) }
                ForEach(breakdown,id:\.self) { name in
                    let cents = summary["byPlatform"][name].number
                    VStack(spacing:5) {
                        MetricLine(label:name,value:cents/100)
                        ProgressView(value:cents,total:max(1,summary["cents"].number)).tint(theme.accent)
                            .accessibilityHidden(true)
                    }
                }
                let count = selected.filter { needsReview($0) }.count
                Button {
                    filter = count > 0 ? "review" : "confirmed"
                    search = ""
                    showing = true
                } label: {
                    Label(count > 0 ? "Review deposits (\(count))" : "View deposits",systemImage:"tray.full")
                }.buttonStyle(.borderedProminent)
                Text("Totals and goals include confirmed payouts, even while pending. Pending amounts can change.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(data["sources"].list.indices,id:\.self) { index in
                    let source = data["sources"].list[index]
                    let status = source["status"].text.replacingOccurrences(of:"_",with:" ")
                    let stamp = Dates.timestamp(source["syncedAt"].text)?.formatted(date:.abbreviated,time:.shortened) ?? "No sync yet"
                    Text("\(source["name"].text) ••••\(source["mask"].text) · \(status) · \(stamp)").font(.caption).foregroundStyle(.secondary)
                }
            } else if error == nil { ProgressView("Loading deposits…") }
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.coral)
                Button("Retry") { Task { await load() } }
            }
        }
        .task(id:"\(refreshID)-\(store.depositRevision)-\(store.bankLinkRevision)") { await load() }
        .onChange(of:phase) { _, next in if next == .active { Task { await load() } } }
        .onChange(of:store.spendingSyncInProgress) { _, syncing in
            if !syncing { Task { await load() } }
        }
        .sheet(isPresented:$editingGoal) { goalEditor }
        .sheet(isPresented:$showing) { log.billsSheetSize() }
    }

    private var goal: JSONValue {
        data["goals"].list.first { $0["month"].text == key } ?? .null
    }

    private var monthlyGoal: some View {
        let target = goal["targetCents"].number
        let earned = goal["earnedCents"].number
        let remaining = goal["remainingCents"].number
        let surplus = goal["surplusCents"].number
        return VStack(alignment:.leading,spacing:10) {
            SparedayValueRow {
                Label("Monthly goal",systemImage:"target").font(.headline)
            } value: {
                Button(target > 0 ? "Edit goal" : "Set goal") {
                    draftMonth = key
                    priorTarget = Int(target)
                    draftAmount = target > 0 ? String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),target/100) : ""
                    goalError = nil
                    editingGoal = true
                }.buttonStyle(.borderless).disabled(saving)
            }
            if target > 0 {
                SparedayValueRow {
                    Text("\((earned/100).dollars) of \((target/100).dollars)").monospacedDigit()
                } value: {
                    Text("\(Int((earned / target * 100).rounded(.down)))%")
                        .font(.headline).monospacedDigit().foregroundStyle(theme.accent)
                }
                ProgressView(value:min(earned,target),total:target)
                    .tint(theme.accent).accessibilityLabel("Monthly delivery goal")
                if remaining > 0 {
                    Text("\((remaining/100).dollars) to go").font(.subheadline.weight(.medium))
                } else {
                    Label(surplus > 0 ? "\((surplus/100).dollars) above goal" : "Goal reached",
                          systemImage:"checkmark.circle.fill").font(.subheadline.bold()).foregroundStyle(Theme.positive)
                }
            } else {
                Text("Set a target for \(Dates.monthLabel(key)) to track confirmed deposits.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(theme.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:SparedayLayout.highlightRadius))
    }

    private var draftCents: Int? {
        let amount = draftAmount.trimmingCharacters(in:.whitespacesAndNewlines)
        guard amount.range(of:#"^\$?(?:[0-9]{1,8}|[0-9]{1,3}(?:,[0-9]{3}){1,2})(?:\.[0-9]{1,2})?$"#,options:.regularExpression) != nil else { return nil }
        let digits = amount.replacingOccurrences(of:"$",with:"").replacingOccurrences(of:",",with:"")
        let parts = digits.split(separator:".")
        guard let dollars = Int(parts[0]), dollars <= 99999999 else { return nil }
        let cents = parts.count == 2 ? Int((String(parts[1])+"0").prefix(2)) ?? 0 : 0
        let result = dollars*100 + cents
        return result > 0 ? result : nil
    }

    private var goalEditor: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Goal in dollars",text:$draftAmount)
                        .billsKeyboard(.decimalPad).sparedayEntryField()
                    if !draftAmount.isEmpty && draftCents == nil {
                        Text("Enter a positive dollar amount with up to two decimal places.").font(.footnote).foregroundStyle(Theme.coral)
                    }
                } header: {
                    Text(Dates.monthLabel(draftMonth))
                } footer: {
                    Text("This target applies only to this month. It won’t change your bills or projected balance.")
                }
                if let goalError { Text(goalError).foregroundStyle(Theme.coral) }
                if priorTarget > 0 {
                    Button("Remove goal",role:.destructive) { removingGoal = true }
                        .confirmationDialog("Remove this month’s goal?",isPresented:$removingGoal,titleVisibility:.visible) {
                            Button("Remove goal",role:.destructive) { Task { await saveGoal(nil) } }
                        }
                }
            }.disabled(saving)
            .navigationTitle("Delivery income goal")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { editingGoal = false }.disabled(saving) }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Save") {
                        if let cents = draftCents { Task { await saveGoal(cents) } }
                    }.disabled(saving || draftCents == nil)
                }
            }
        }.interactiveDismissDisabled(saving)
        #if os(macOS)
        .frame(minWidth:400,idealWidth:460,minHeight:280,idealHeight:340)
        #else
        .presentationDetents([.medium,.large])
        #endif
    }

    @MainActor private func saveGoal(_ cents:Int?) async {
        guard owner, !saving else { return }
        saving = true
        generation += 1
        defer { saving = false }
        var body:[String:Any] = ["month":draftMonth,"targetCents":NSNull(),"previousCents":NSNull()]
        if let cents { body["targetCents"] = cents }
        if priorTarget > 0 { body["previousCents"] = priorTarget }
        do {
            let fresh = try await store.json("api/bank/delivery-goal",body:body)
            guard owner else { return }
            data = fresh
            error = nil
            editingGoal = false
        } catch {
            goalError = RequestFeedback.message(error)
            if let fresh = try? await store.json("api/bank/delivery"), owner {
                data = fresh
                let latest = fresh["goals"].list.first { $0["month"].text == draftMonth }
                let saved = Int(latest?["targetCents"].number ?? 0)
                if saved != priorTarget {
                    priorTarget = saved
                    goalError = saved > 0 ? "The saved goal is now \((Double(saved)/100).dollars). Review before saving again." : "This goal was removed on another device."
                }
            }
        }
    }

    private var range: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("Delivery period",selection:$period) {
                Text("Week").tag("week")
                Text("Month").tag("month")
                Text("All time").tag("all")
            }.pickerStyle(.segmented).labelsHidden()
                .onChange(of:period) { _, _ in chosen = "" }
            if period != "all" {
                Menu {
                    ForEach(periods,id:\.self) { date in
                        Button(label(date)) { chosen = date == current ? "" : date }
                    }
                } label: {
                    Label(label(key),systemImage:"calendar")
                }
            }
        }
    }

    private var matches: [JSONValue] {
        let filtered = selected.filter { row in
            let matchesFilter = filter == "review" ? needsReview(row) : row["state"].text == filter
            let terms = ["merchant","description","mask","accountName","platform","hint","date"].map { row[$0].text }.joined(separator:" ")
            return matchesFilter && (search.isEmpty || terms.localizedCaseInsensitiveContains(search))
        }
        guard filter == "review" else { return filtered }
        return filtered.filter { !$0["hint"].text.isEmpty } + filtered.filter { $0["hint"].text.isEmpty }
    }
    private var log: some View {
        let rows = matches
        return NavigationStack {
            List {
                Section {
                    range
                    Picker("Show",selection:$filter) {
                        Text("Review").tag("review")
                        Text("Confirmed").tag("confirmed")
                        Text("Skipped").tag("excluded")
                    }.pickerStyle(.segmented).labelsHidden()
                    Text(filter == "excluded" ? "Auto-filtered and manually excluded deposits. Choose a platform to include a payout." : "Choose a platform to count a deposit. Check Skipped for missing payouts.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let error { Text(error).foregroundStyle(Theme.coral) }
                    if saving { ProgressView("Saving…") }
                }
                if rows.isEmpty { Text("No matching deposits.").foregroundStyle(.secondary) }
                ForEach(rows,id:\.deliveryRowID) { row in
                    depositRow(row)
                }
            }
            .navigationTitle("Delivery deposits")
            .searchable(text:$search,prompt:"Merchant, platform or account")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { showing = false }.disabled(saving) } }
        }.interactiveDismissDisabled(saving)
    }

    private func depositRow(_ row:JSONValue) -> some View {
        let state = row["state"].text
        let platform = row["platform"].text
        let hint = row["hint"].text
        let title = !platform.isEmpty ? platform : state == "excluded" ? "Excluded" : state == "confirmed" ? "Assign platform" : "Classify"
        return VStack(alignment:.leading,spacing:6) {
            SparedayValueRow {
                Text(row["merchant"].text).font(.body.weight(.medium))
            } value: {
                Text("+" + (row["cents"].number/100).dollars).monospacedDigit().foregroundStyle(Theme.positive)
            }
            if !row["description"].text.isEmpty && row["description"].text != row["merchant"].text {
                Text(row["description"].text).font(.caption).foregroundStyle(.secondary)
            }
            let pending = row["pending"].flag
            Label((pending ? "Pending" : "Posted") + " · " + row["date"].text + " · " + row["accountName"].text + " ••••" + row["mask"].text,
                  systemImage: pending ? "clock" : "checkmark.circle")
                .font(.caption).foregroundStyle(pending ? theme.accent : Color.secondary)
            if state == "excluded" {
                Text(row["skipReason"].text.isEmpty ? "Manually excluded" : row["skipReason"].text)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !hint.isEmpty && platform.isEmpty && state != "excluded" {
                Text("Suggested · " + hint).font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                ForEach(platforms,id:\.self) { name in
                    Button(name) { Task { await classify(row,name) } }
                }
                Divider()
                if state != "review" { Button("Return to review") { Task { await classify(row,"review") } } }
                if state != "excluded" { Button("Not delivery income") { Task { await classify(row,"excluded") } } }
            } label: { Label(title,systemImage:"tag") }.disabled(saving)
        }.padding(.vertical,5)
    }

    @MainActor private func load() async {
        guard owner, !saving else { return }
        generation += 1
        let ticket = generation
        do {
            let fresh = try await store.json("api/bank/delivery")
            guard owner, ticket == generation else { return }
            data = fresh
            error = nil
        } catch {
            if ticket == generation && !Task.isCancelled { self.error = RequestFeedback.refresh(error) }
        }
    }

    @MainActor private func classify(_ row:JSONValue,_ choice:String) async {
        guard owner, !saving else { return }
        generation += 1
        saving = true
        defer { saving = false }
        do {
            let fresh = try await store.json("api/bank/delivery",body:[
                "id":row["id"].text,"choice":choice,"revision":data["revision"].number
            ])
            guard owner else { return }
            data = fresh
            error = nil
            store.bankLinkRevision += 1
        } catch {
            if let fresh = try? await store.json("api/bank/delivery"), owner { data = fresh }
            self.error = RequestFeedback.message(error)
        }
    }
}

private extension JSONValue {
    var deliveryRowID: String { self["id"].text }
}

private struct BiweeklySpendingReport: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @State private var current: JSONValue = .null
    @State private var data: JSONValue = .null
    @State private var loading = false
    @State private var failure: String?
    @State private var retryPeriod: JSONValue = .null
    @State private var version = 0

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    if loading { ProgressView("Loading spending periods…") }
                    if let failure {
                        Text(failure).foregroundStyle(Theme.coral)
                        Button("Try again") { Task { await load(retryPeriod) } }
                    }
                    if !data["selectedAccountId"].text.isEmpty {
                        SpendingPeriodPicker(currentPeriod:current,data:data) { period in
                            Task { await load(period) }
                        }.disabled(loading)
                        SpendingComparisonCard(comparison:data["periodComparison"])
                            .id(data["selectedAccountId"].text + data["start"].text + data["end"].text)
                    } else if !loading && failure == nil {
                        ContentUnavailableView("No spending account",systemImage:"building.columns",
                            description:Text("Choose an account in Spending to compare purchases."))
                    }
                }.frame(maxWidth:800).padding(20).frame(maxWidth:.infinity)
            }.refreshable { await load() }
        }
        .navigationTitle("Spending comparison").billsTitleStyle()
        .task { await load() }
        .onChange(of:phase) { _, next in if next == .active { Task { await load() } } }
        .onChange(of:store.spendingSyncInProgress) { _, syncing in if !syncing { Task { await load() } } }
    }

    @MainActor private func load(_ selection: JSONValue? = nil) async {
        version += 1
        let request = version
        let period = selection ?? (data["period"].text == "custom" ? data : .null)
        loading = true
        failure = nil
        defer { if request == version { loading = false } }
        do {
            let (live,result) = try await store.spendingPeriod(period,previousAccount:data["selectedAccountId"],compare:true)
            guard request == version else { return }
            current = live
            data = result
        } catch {
            if request == version && !Task.isCancelled { retryPeriod = period; failure = RequestFeedback.refresh(error) }
        }
    }
}

private struct SpendingComparisonCard: View {
    @Environment(\.theme) private var theme
    let comparison: JSONValue
    @State private var showFull = false
    @State private var expanded = false

    private var canMatch: Bool { comparison["matched"] != .null }
    private var report: JSONValue { comparison[canMatch && !showFull ? "matched" : "full"] }
    private var selected: JSONValue { report["selected"] }
    private var previous: JSONValue { report["previous"] }
    private var changes: [JSONValue] { report["categories"].list.filter { $0["delta"].number != 0 } }

    private var headline: String {
        let baseline = previous["cents"].number
        let delta = selected["cents"].number - baseline
        guard delta != 0 else { return "Same spending" }
        let amount = (abs(delta)/100).dollars
        let direction = delta > 0 ? "more" : "less"
        guard baseline > 0 else { return "\(amount) more" }
        let percent = (abs(delta)/baseline).formatted(.percent.precision(.fractionLength(0...1)))
        return "\(amount) \(direction) (\(percent))"
    }

    var body: some View {
        Panel {
            Text("Biweekly comparison").font(.sparedayHeading(.title3))
            if comparison["full"] == .null {
                Text("A comparison will appear when the bank has synced enough history for the previous period.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                if canMatch {
                    Picker("Compare posted purchases",selection:$showFull) {
                        Text("Same days").tag(false)
                        Text("Full totals").tag(true)
                    }.pickerStyle(.segmented)
                }
                VStack(alignment:.leading,spacing:4) {
                    Text(headline).font(.title2.bold()).monospacedDigit()
                    Text(basis).font(.subheadline).foregroundStyle(.secondary)
                }
                periodBar(selected,title:"Selected",color:theme.accent)
                periodBar(previous,title:"Previous",color:.secondary)
                if !changes.isEmpty {
                    Divider()
                    Text("Category changes").font(.headline)
                    ForEach(0..<(expanded ? changes.count : min(3,changes.count)),id:\.self) { index in
                        changeRow(changes[index])
                    }
                    if changes.count > 3 {
                        Button(expanded ? "Show fewer" : "See all category changes") { expanded.toggle() }
                            .font(.footnote.bold())
                    }
                }
                Text("Posted purchases only. Excludes pending charges, refunds and transfers. Subcategories roll up to their parent.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var basis: String {
        let days = Int(selected["days"].number)
        let prior = Int(previous["days"].number)
        if days != prior { return "Selected \(days) days vs. previous \(prior) days" }
        return days == 1 ? "First day of each period" : "First \(days) days of each period"
    }

    private func periodBar(_ period: JSONValue,title: String,color: Color) -> some View {
        let cents = period["cents"].number
        let peak = max(1,max(selected["cents"].number,previous["cents"].number))
        let perDay = cents / 100 / max(1,period["days"].number)
        let count = Int(period["count"].number)
        return VStack(alignment:.leading,spacing:6) {
            SparedayValueRow {
                Text(title).font(.subheadline.weight(.medium))
            } value: {
                Text((cents/100).dollars).font(.headline).monospacedDigit()
            }
            GeometryReader { box in
                Capsule().fill(color.opacity(0.13))
                    .overlay(alignment:.leading) {
                        Capsule().fill(color).frame(width:box.size.width * CGFloat(cents / peak))
                    }
            }.frame(height:8).accessibilityHidden(true)
            Text(SpendingFunding.rangeLabel(period["start"].text,period["end"].text))
                .font(.subheadline)
            Text(perDay.dollars + " per day · " + String(count) + (count == 1 ? " purchase" : " purchases"))
                .font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children:.combine)
    }

    private func changeRow(_ row: JSONValue) -> some View {
        let delta = row["delta"].number
        return SparedayValueRow {
            VStack(alignment:.leading,spacing:3) {
                Text(row["name"].text).font(.subheadline.weight(.medium))
                Text((row["previous"].number/100).dollars + " → " + (row["selected"].number/100).dollars)
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        } value: {
            Text((delta > 0 ? "+" : "−") + (abs(delta)/100).dollars)
                .font(.subheadline.bold()).monospacedDigit()
                .foregroundStyle(delta < 0 ? Theme.positive : Color.primary)
        }.accessibilityElement(children:.combine)
    }
}

private struct RetirementTrend: View {
    @Environment(\.theme) private var theme
    let points: [JSONValue]
    private func amount(_ row: JSONValue) -> Double { row["cents"].number / 100 }
    var body: some View {
        if let start = points.first, let end = points.last, points.count > 1 {
            let delta = amount(end) - amount(start)
            let percent = amount(start) > 0 ? (delta / amount(start)).formatted(.percent.precision(.fractionLength(1))) : ""
            VStack(alignment: .leading, spacing: 8) {
                Text("\(delta > 0 ? "+" : "")\(delta.dollars)  \(percent)")
                    .font(.headline).monospacedDigit().foregroundStyle(delta < 0 ? Theme.coral : theme.accent)
                Text("\(start["date"].text) – \(end["date"].text)").font(.caption).foregroundStyle(.secondary)
                Chart(points.indices, id: \.self) { i in
                    let day = Dates.date(points[i]["date"].text)
                    LineMark(x: .value("Date", day), y: .value("Balance", amount(points[i])))
                        .foregroundStyle(theme.accent)
                    PointMark(x: .value("Date", day), y: .value("Balance", amount(points[i])))
                        .foregroundStyle(theme.accent)
                }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 156)
            }
        } else {
            EmptyView()
        }
    }
}

private struct RetirementReportCard: View {
    @EnvironmentObject private var store: BillsStore
    let refreshID: Int
    @State private var data: JSONValue = .null
    @State private var selection = ""
    @State private var error: String?
    private var accounts: [JSONValue] { data["accounts"].list }
    private var selected: JSONValue? { accounts.first { $0["id"].text == selection } }
    @State private var period = "YTD"
    private var history: [JSONValue] { selected?["points"].list ?? data["combined"].list }
    private var boundary: String { data["periods"][period].text }
    private var points: [JSONValue] {
        history.filter { $0["date"].text >= boundary }
    }
    private var total: Double { accounts.reduce(0.0) { $0 + ($1["points"].list.last?["cents"].number ?? 0) } / 100 }

    var body: some View {
        Panel {
            Label("Investment growth", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
            if let error {
                Text(error).foregroundStyle(Theme.coral)
                Button("Retry") { Task { await load() } }
            } else if data == .null {
                ProgressView("Loading investments")
            } else if accounts.isEmpty {
                Text("Link a retirement plan or enter a statement balance to start tracking growth.")
            } else {
                Picker("Account", selection: $selection) {
                    Text("All plans").tag("")
                    ForEach(accounts.indices, id: \.self) { i in
                        Text(accounts[i]["provider"].text + " · " + accounts[i]["name"].text).tag(accounts[i]["id"].text)
                    }
                }.pickerStyle(.menu)
                if selected == nil {
                    Text(total.dollars).font(.title.bold()).monospacedDigit()
                    Text(accounts.count == 1 ? "Latest balance" : "Latest balances · \(accounts.count) plans").font(.subheadline).foregroundStyle(.secondary)
                    ForEach(accounts.indices, id: \.self) { i in
                        let plan = accounts[i]
                        if let point = plan["points"].list.last {
                            Text("\(plan["provider"].text) · \(plan["name"].text) · \(point["date"].text) · \((point["cents"].number / 100).dollars)").font(.caption)
                        }
                    }
                } else if let last = points.last {
                    Text((last["cents"].number / 100).dollars).font(.title.bold()).monospacedDigit()
                    Text(last["date"].text).font(.caption)
                }
                if selected == nil && accounts.count > 1 {
                    Text("Combined change uses dates with a balance for every plan.").font(.footnote).foregroundStyle(.secondary)
                }
                Picker("Growth period", selection: $period) {
                    Text("1M").tag("1M").accessibilityLabel("One month")
                    Text("6M").tag("6M").accessibilityLabel("Six months")
                    Text("YTD").tag("YTD").accessibilityLabel("Year to date")
                    Text("All").tag("All").accessibilityLabel("All history")
                }.pickerStyle(.segmented)
                if points.count < 2 {
                    Text("Waiting for balance history").font(.headline)
                    Text("Linked balances are recorded automatically. Change appears after two observations in this period.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    if let first = points.first, period != "All", first["date"].text > boundary {
                        Text("Partial period · Change since first available balance").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    RetirementTrend(points: points)
                }
                Text("Balance change includes contributions, withdrawals and market movement. Linked dates show when balances were retrieved.").font(.footnote).foregroundStyle(.secondary)
                if data["connections"].list.contains(where: { !$0["warning"].text.isEmpty }) {
                    Text("Some balances could not be refreshed. Review your connections.").foregroundStyle(Theme.coral)
                }
            }
            NavigationLink("View investments") { RetirementView() }
        }.task(id: refreshID) { await load() }
    }
    @MainActor private func load() async {
        do {
            data = try await store.json("api/retirement", body: ["action":"refresh"])
            if selected == nil { selection = "" }
            error = nil
        } catch { self.error = RequestFeedback.refresh(error) }
    }
}

private struct BalanceDraft: Identifiable {
    let id = UUID()
    let plan: JSONValue
    let point: JSONValue
    let revision: Double
}

struct RetirementView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @State private var data: JSONValue = .null
    @State private var draft: BalanceDraft?
    @State private var busy = false
    @State private var error: String?
    @State private var disconnect: JSONValue?
    @State private var provider: String?
    private var accounts: [JSONValue] { data["accounts"].list }
    private var connections: [JSONValue] { data["connections"].list }
    private var pending: Bool { !data["pending"].text.isEmpty }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if busy { ProgressView("Updating investments") }
                    if let error {
                        Text(error).foregroundStyle(Theme.coral)
                        Button("Retry refresh") { refresh() }
                    }
                    if data != .null {
                        if !accounts.isEmpty {
                            Panel {
                                Text("Household retirement").font(.headline)
                                let total = accounts.reduce(0.0) { $0 + ($1["points"].list.last?["cents"].number ?? 0) }
                                Text((total / 100).dollars).font(.largeTitle.bold()).monospacedDigit()
                                Text("Latest balance from each plan · Excluded from spendable cash").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        linkPanel
                        ForEach(accounts.indices, id: \.self) { index in
                            planCard(accounts[index])
                        }
                    }
                }.frame(maxWidth: 760).padding(20).disabled(busy)
            }.refreshable { await run("refresh", ["force":true]) }
        }.navigationTitle("Investments")
        .toolbar {
            ToolbarItem(placement: .billsTrailing) {
                Button("Refresh", systemImage:"arrow.clockwise") { refresh() }.disabled(busy)
            }
        }
        .task { await run("refresh") }
        .onChange(of: phase) { _, next in
            if next == .active && pending { Task { await run("finish") } }
        }
        .sheet(item: $draft) { item in
            StatementEditor(item: item, providers: data["providers"].list.map { $0.text }) { values in
                data = try await store.json("api/retirement", body: values)
                error = nil
            }.billsSheetSize()
        }
        .alert("Share linked balances?", isPresented: Binding(get: { provider != nil }, set: { if !$0 { provider = nil } }), presenting: provider) { name in
            Button("Continue to Plaid") { Task { await run("start", ["provider":name]) } }
            Button("Cancel", role:.cancel) {}
        } message: { name in
            Text("Search for \(name) and select only retirement accounts. All authorized USD investment balances will be visible to your household. Avoid linking a plan already listed. Return here after linking.")
        }
        .alert("Disconnect this provider?", isPresented: Binding(get: { disconnect != nil }, set: { if !$0 { disconnect = nil } }), presenting: disconnect) { connection in
            Button("Disconnect", role:.destructive) { Task { await run("disconnect", ["id":connection["id"].text]) } }
            Button("Cancel", role:.cancel) {}
        } message: { connection in
            Text("Stop updates from \(connection["provider"].text)? Saved balances will remain as manual entries.")
        }
    }

    private var linkPanel: some View {
        Panel {
            Text("Retirement plans").font(.headline)
            Text("Shared with both household members. Linked balances update automatically each day and can refresh on sign-in or when you open Investments or Reports.").font(.footnote).foregroundStyle(.secondary)
            ForEach(connections.indices, id: \.self) { i in
                let link = connections[i]
                Label(link["provider"].text, systemImage:"link").font(.headline)
                if !link["warning"].text.isEmpty { Text(link["warning"].text).foregroundStyle(Theme.coral) }
                if link["mine"].flag {
                    Button("Disconnect", role:.destructive) { disconnect = link }
                } else { Text("Linked by your household member").font(.caption) }
            }
            if pending {
                Text("Return from Plaid to finish linking \(data["pending"].text).")
                Button("Finish linking") { Task { await run("finish") } }.buttonStyle(.borderedProminent)
                Button("Cancel linking") { Task { await run("cancel") } }
            } else if data["available"].flag {
                ForEach(["Fidelity NetBenefits","TIAA"], id: \.self) { name in
                    if !connections.contains(where: { $0["mine"].flag && $0["provider"].text == name }) {
                        Button("Link " + name, systemImage:"link.badge.plus") { provider = name }.buttonStyle(.bordered)
                    }
                }
            } else { Text("Live linking is unavailable. You can enter a statement balance below.") }
            Button("Add a plan manually", systemImage:"plus.circle") { edit(.null) }
        }
    }

    private func planCard(_ plan: JSONValue) -> some View {
        let points = plan["points"].list
        return Panel {
            Text(plan["provider"].text).font(.subheadline).foregroundStyle(.secondary)
            Text(plan["name"].text).font(.headline)
            if let last = points.last {
                Text((last["cents"].number / 100).dollars).font(.title2.bold()).monospacedDigit()
                Text((plan["linked"].flag ? "Retrieved " : "Statement ") + last["date"].text).font(.caption)
            }
            if !plan["linked"].flag { Button("Record balance") { edit(plan) } }
            DisclosureGroup("Balance history") {
                ForEach(Array(points.indices.reversed()), id: \.self) { i in
                    let point = points[i]
                    let label = point["date"].text + " · " + (point["cents"].number / 100).dollars
                    if plan["linked"].flag { Text(label) }
                    else { Button(label) { edit(plan, point) } }
                }
            }
        }
    }
    private func edit(_ plan: JSONValue, _ point: JSONValue = .null) {
        draft = BalanceDraft(plan: plan, point: point, revision: data["revision"].number)
    }
    private func refresh() { Task { await run("refresh", ["force":true]) } }
    @MainActor private func run(_ action: String, _ extra: [String:Any] = [:]) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var body = extra
        body["action"] = action
        body["revision"] = data["revision"].number
        do {
            let result = try await store.json("api/retirement", body: body)
            if action == "start" {
                data = try await store.json("api/retirement")
                guard let url = BankLinkValidation.hostedURL(result["url"].text), await PlatformBrowser.open(url) else {
                    throw APIError.message("Could not open Plaid. Cancel linking and try again.")
                }
            } else { data = result }
            error = nil
        } catch { self.error = RequestFeedback.refresh(error) }
    }
}

private struct StatementEditor: View {
    @Environment(\.dismiss) private var dismiss
    let item: BalanceDraft
    let providers: [String]
    let save: ([String:Any]) async throws -> Void
    @State private var provider = "Fidelity NetBenefits"
    @State private var name = ""
    @State private var day = Date()
    @State private var amount = ""
    @State private var confirming = false
    @State private var removing = false
    @State private var error: String?
    private var creating: Bool { item.plan == .null }
    private var editing: Bool { item.point != .null }
    private var date: String { editing ? item.point["date"].text : Dates.iso(day) }
    private var duplicate: Bool { !editing && item.plan["points"].list.contains { $0["date"].text == date } }

    var body: some View {
        NavigationStack {
            Form {
                if creating {
                    Picker("Provider", selection: $provider) {
                        ForEach(providers, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Plan name", text: $name).sparedayEntryField()
                } else { Text(item.plan["name"].text).font(.headline) }
                if editing { Text(date) }
                else { DatePicker("Statement date", selection: $day, in: ...Date(), displayedComponents: .date) }
                Section("Balance in USD") {
                    MoneyField(title:"0.00",value:$amount)
                    Text("Shared with your household. Enter a balance only, without account numbers.").font(.footnote)
                    if duplicate { Text("This date already has a balance. Tap it in Balance history to edit it.").foregroundStyle(Theme.coral) }
                }
                if editing {
                    Button("Remove balance", role:.destructive) { confirming = true }
                    if let error { Text(error).foregroundStyle(Theme.coral) }
                }
            }.formStyle(.grouped).environment(\.timeZone, Dates.timeZone)
            .navigationTitle(creating ? "Add retirement plan" : "Statement balance")
            .onAppear {
                if editing { amount = String(format:"%.2f", locale:Locale(identifier:"en_US_POSIX"), item.point["cents"].number / 100) }
            }
            .alert("Remove this balance?", isPresented:$confirming) {
                Button("Remove",role:.destructive) {
                    removing = true
                    Task {
                        defer { removing = false }
                        do { try await submit("remove") }
                        catch { self.error = RequestFeedback.message(error) }
                    }
                }
                Button("Cancel",role:.cancel) {}
            } message: {
                Text(item.plan["points"].list.count == 1 ? "This is the only balance. The plan will also be removed for both household members." : "Remove the entry for \(date) for both household members?")
            }
            .saveCancelEditor(disabled: duplicate || amount.isEmpty || (creating && name.isEmpty)) {
                try await submit(creating ? "create" : "save")
            }.disabled(removing).interactiveDismissDisabled(removing)
        }
    }
    @MainActor private func submit(_ action: String) async throws {
        try await save(["id":item.plan["id"].text,"action":action,"provider":provider,"name":name,
                        "balance":amount.trimmingCharacters(in:.whitespacesAndNewlines),"date":date,"revision":item.revision])
        dismiss()
    }
}


private struct MonthlySpendingHistory: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.theme) private var theme
    @State private var months: [JSONValue] = []
    @State private var category = ""
    @State private var loading = true
    @State private var failure: String?

    private var names: [String] {
        let groups = months.flatMap { $0["categories"].list }
        return Set(groups.map { $0["name"].text }).sorted()
    }

    private func groups(_ month: JSONValue) -> [JSONValue] {
        month["categories"].list.filter { category.isEmpty || $0["name"].text == category }
    }

    private func total(_ month: JSONValue) -> Double {
        groups(month).reduce(0.0) { $0 + $1["cents"].number } / 100
    }

    private func change(_ index: Int) -> String? {
        guard index+1 < months.count else { return nil }
        let month = months[index], prior = months[index+1]
        guard !month["partial"].flag, !prior["partial"].flag else { return nil }
        let a = Dates.date(month["month"].text+"-01")
        let b = Dates.date(prior["month"].text+"-01")
        guard Calendar.current.dateComponents([.month],from:b,to:a).month == 1 else { return nil }
        let diff = total(month)-total(prior)
        return (diff > 0 ? "+" : (diff < 0 ? "−" : "")) + abs(diff).dollars
    }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:16) {
                    if loading { ProgressView("Loading spending…") }
                    else if let failure {
                        Text(failure)
                        Button("Retry") { Task { await load() } }
                    } else if months.isEmpty {
                        Text("No posted spending history available.")
                    } else {
                        overview
                        ForEach(months.indices,id:\.self) { i in
                            monthCard(i)
                        }
                    }
                }.padding(20)
            }.refreshable { await load() }
        }
        .navigationTitle("Monthly spending")
        .task { await load() }
    }

    private var overview: some View {
        Panel {
            VStack(alignment:.leading,spacing:12) {
                Picker("Category",selection:$category) {
                    Text("All categories").tag("")
                    ForEach(names,id:\.self) { name in Text(name).tag(name) }
                }.pickerStyle(.menu)
                let amounts = months.map { total($0) }
                let lower = min(0.0, amounts.min() ?? 0)
                let upper = max(0.0, amounts.max() ?? 0)
                ForEach(months.indices,id:\.self) { i in
                    spendingBar(i, amount:amounts[i], domain:lower...(upper > lower ? upper : 1))
                }
                Text("Up to 12 months of posted activity. Credits offset outflows in the same category. Hidden items and deposit-only categories are excluded.")
                Text("Lighter bars show partial or unverified months. Changes compare consecutive complete months.")
            }.font(.subheadline)
        }
    }

    private func spendingBar(_ index: Int, amount: Double, domain: ClosedRange<Double>) -> some View {
        let month = months[index]
        let title = Dates.monthLabel(month["month"].text)
        let partial = month["partial"].flag
        let delta = change(index)
        let comparison = delta.map { $0 + " MoM" } ?? (partial ? "Partial" : "MoM —")
        let value = Text(amount.dollars).bold().monospacedDigit()
        let detail = Text(comparison).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        return VStack(alignment:.leading,spacing:4) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:8) {
                    Text(title).fixedSize()
                    Spacer(minLength:0)
                    value.fixedSize()
                    detail.fixedSize()
                }
                VStack(alignment:.leading,spacing:4) {
                    Text(title)
                    value
                    detail
                }
            }
            Chart {
                BarMark(x:.value("Net spending",amount),y:.value("Month",title),height:.fixed(10))
                    .foregroundStyle(theme.accent.opacity(partial ? 0.5 : 1))
                    .cornerRadius(3)
                RuleMark(x:.value("Zero",0.0)).foregroundStyle(.secondary)
            }
            .chartXScale(domain:domain)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height:14)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(Text(title + ", " + amount.dollars))
        .accessibilityValue(Text(delta.map { $0 + " versus prior month" } ?? (partial ? "Partial or unverified month" : "No comparable prior month")))
    }

    private func monthCard(_ index: Int) -> some View {
        let month = months[index]
        let entries = groups(month)
        return Panel {
            VStack(alignment:.leading,spacing:12) {
                LabeledContent(Dates.monthLabel(month["month"].text),value:total(month).dollars)
                    .font(.headline)
                if month["partial"].flag {
                    Text("Partial or unverified month").font(.caption).foregroundStyle(.secondary)
                } else if let delta = change(index) {
                    Text(delta + " vs prior month").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(entries.indices,id:\.self) { i in
                    let group = entries[i]
                    let rows = group["rows"].list
                    Divider()
                    DisclosureGroup {
                        ForEach(rows.indices,id:\.self) { j in
                            let row = rows[j]
                            VStack(alignment:.leading,spacing:4) {
                                LabeledContent(row["merchant"].text,value:(row["cents"].number/100).dollars)
                                Text(row["date"].text+" · "+row["label"].text)
                                    .font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical,6)
                        }
                    } label: {
                        LabeledContent(group["name"].text,value:(group["cents"].number/100).dollars)
                    }
                }
            }
        }
    }

    @MainActor private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result = try await store.json("api/bank/overview?period=cycle&history=monthly")
            months = result["monthlyHistory"].list
            if !names.contains(category) { category = "" }
            failure = nil
        } catch { failure = RequestFeedback.message(error) }
    }
}
