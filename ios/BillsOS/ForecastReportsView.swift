import SwiftUI
import Charts

struct ReportCategory: Identifiable { let name: String; let amount: Double; var id: String { name } }
struct ForecastReportsView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @State private var deliveryRefresh = 0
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
                    if store.signedIn && !store.demo && store.snapshot?.viewOnly == false {
                        DeliveryIncomeCard(refreshID:deliveryRefresh)
                    }
                    Text("Cash-flow forecast").font(.sparedayHeading(.title2))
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
            }.refreshable { deliveryRefresh += 1; await load() }
        }.navigationTitle("Reports").task { await load() }.onChange(of:phase) { _, next in if next == .active { Task { await load() } } }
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
        catch { self.error = error.localizedDescription }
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
    @State private var period = "week"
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
                    filter = count > 0 ? "review" : "all"
                    search = ""
                    showing = true
                } label: {
                    Label(count > 0 ? "Review deposits (\(count))" : "View deposits",systemImage:"tray.full")
                }.buttonStyle(.borderedProminent)
                Text("Posted deposits of any amount. Only confirmed delivery income counts toward the total.")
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
        .sheet(isPresented:$showing) { log.billsSheetSize() }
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
        selected.filter { row in
            let matchesFilter = filter == "all" || (filter == "review" ? needsReview(row) : row["state"].text == filter)
            let terms = ["merchant","description","mask","platform","hint","date"].map { row[$0].text }.joined(separator:" ")
            return matchesFilter && (search.isEmpty || terms.localizedCaseInsensitiveContains(search))
        }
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
                        Text("All").tag("all")
                    }.pickerStyle(.segmented).labelsHidden()
                    Text("Choose a platform to mark a deposit as Delivery income. Use All to revisit excluded deposits.")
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
            Text("\(row["date"].text) · ••••\(row["mask"].text)").font(.caption).foregroundStyle(.secondary)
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
            if ticket == generation && !Task.isCancelled { self.error = error.localizedDescription }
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
            self.error = error.localizedDescription
        }
    }
}

private extension JSONValue {
    var deliveryRowID: String { self["id"].text }
}
