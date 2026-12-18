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
                    Text("••••\(source["mask"].text) · \(status) · \(stamp)").font(.caption).foregroundStyle(.secondary)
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
            let terms = ["merchant","description","mask","platform","hint","date"].map { row[$0].text }.joined(separator:" ")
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
            Label((pending ? "Pending" : "Posted") + " · " + row["date"].text + " · ••••" + row["mask"].text,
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
