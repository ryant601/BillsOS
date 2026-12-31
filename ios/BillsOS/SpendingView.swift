import SwiftUI
import Charts

struct SpendingDrill: Identifiable {
    let id = UUID()
    let title: String
    var filter = "all"
    var category = ""
    var merchant = ""
}
private func spendingQuery(period: String,start: String,end: String,filter: String = "all",category: String = "",merchant: String = "",search: String = "",account: String = "") -> String {
    var parts = URLComponents()
    parts.queryItems = ["period":period,"start":start,"end":end,"filter":filter,"category":category,"merchant":merchant,"search":search,"accountId":account].filter { !$0.value.isEmpty }.map { URLQueryItem(name:$0.key,value:$0.value) }
    return "?"+(parts.percentEncodedQuery ?? "")
}
private enum SpendingStyle {
    static let colors: [Color] = [Theme.positive,Theme.coral,.cyan,.purple,.yellow,.blue,.pink,.teal]
    static func color(_ index: Int) -> Color { colors[index % colors.count] }
    private static let symbols: [String: String] = [
        "fuel": "fuelpump",
        "groceries": "basket",
        "dining": "fork.knife",
        "fast food": "takeoutbag.and.cup.and.straw",
        "coffee": "cup.and.saucer",
        "shopping": "bag",
        "misc": "shippingbox",
        "household": "sofa",
        "home": "house",
        "personal care": "comb",
        "transportation": "car",
        "entertainment": "film",
        "travel": "airplane",
        "health": "cross.case",
        "gifts": "gift",
        "kids & activities": "figure.run",
        "bills & utilities": "bolt",
        "uncategorized": "questionmark.circle",
        "income": "banknote",
        "delivery income": "truck.box",
        "food & drink": "carrot",
        "services": "briefcase",
        "bank fees": "building.columns",
        "loan payments": "creditcard",
        "transfer in": "arrow.down.left",
        "transfer out": "arrow.up.right",
        "general merchandise": "cart",
        "government and non profit": "building.2",
        "subscriptions": "repeat",
        "repairs": "wrench.and.screwdriver",
        "fees": "receipt",
        "gas": "fuelpump",
        "medical": "cross.case",
        "transfer": "arrow.left.arrow.right",
        "subscription": "repeat",
        "repair": "wrench.and.screwdriver",
        "restaurants": "fork.knife",
        "groceries & household": "basket",
        "pharmacy": "pills",
        "pets": "pawprint",
        "clothing": "tshirt",
        "parking": "parkingsign.circle",
        "insurance": "shield",
        "internet": "wifi",
        "phone": "phone",
        "streaming": "play.tv",
        "school": "graduationcap",
        "sports": "sportscourt",
        "hockey": "sportscourt.fill",
        "gas stations": "fuelpump",
        "refunds": "arrow.uturn.backward",
        "paycheck": "dollarsign.circle",
        "credit card payments": "creditcard",
        "mortgage": "house.fill",
        "utilities": "bolt",
        "auto repairs": "wrench.adjustable",
        "home repairs": "hammer",
        "car payments": "car.side",
    ]

    static func icon(_ label: String) -> String {
        // Catalog labels are “Parent › Child”. Prefer the most specific match.
        for part in label.components(separatedBy: "›").reversed() {
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let symbol = symbols[name] { return symbol }
        }
        return "tag"
    }
}
private struct BalanceStatus: View {
    let account: JSONValue
    let connection: JSONValue
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            if connection["status"].text == "reconnect_required" {
                Label("Reconnect required",systemImage:"exclamationmark.circle").foregroundStyle(.red)
            } else if !account["balanceError"].text.isEmpty {
                Label(account["balanceError"].text,systemImage:"clock").foregroundStyle(.orange)
            }
            if let date = Dates.timestamp(account["verifiedAt"].text) {
                Label("Plaid checked \(date.formatted(date:.abbreviated,time:.shortened))",systemImage:"clock")
            } else if let date = Dates.timestamp(account["retrievedAt"].text) {
                Label("Cached balance retrieved \(date.formatted(date:.abbreviated,time:.shortened))",systemImage:"clock")
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

@MainActor private func openBankLink(_ store: BillsStore, id: String?) async throws -> Bool {
    var body = ["launchMode":"external_browser","returnPlatform":PlatformBrowser.returnPlatform]
    if let id { body["connectionId"] = id }
    let link = try await store.json("api/bank/link/start",body:body)
    guard link["launchMode"].text == "external_browser",
          let url = BankLinkValidation.hostedURL(link["url"].text) else {
        throw APIError.message("The bank link could not be verified.")
    }
    return await PlatformBrowser.open(url)
}

private struct SpendingCategory: Identifiable {
    let id: String
    let name: String
    let parent: String
    init(_ row: JSONValue) {
        id = row["key"].text
        name = row["name"].text
        parent = row["parent"].text
    }
}

private struct SpendingGroup: Identifiable {
    let id: String
    let name: String
    let label: String
    var outflow = 0.0
    var inflow = 0.0
    var net: Double { outflow - inflow }
    var children: [SpendingGroup] = []

    static func parents(in data: JSONValue) -> [SpendingGroup] {
        let tree = data["categoryTree"].list.map(SpendingCategory.init)
        let catalog = Dictionary(tree.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let branches = Set(tree.map { $0.parent.lowercased() }.filter { !$0.isEmpty })
        var groups: [String: SpendingGroup] = [:]
        // Roll up the full posted summaries, never the paginated activity list.
        for row in data["netCategories"].list {
            let key = row["categoryKey"].text.isEmpty ? row["name"].text : row["categoryKey"].text
            let item = catalog[key.lowercased()]
            let parent = catalog[item?.parent.lowercased() ?? ""]
            let root = parent ?? item
            let rootKey = root?.id ?? key
            let index = rootKey.lowercased()
            let name = root?.name ?? row["name"].text
            var group = groups[index] ?? SpendingGroup(id:rootKey, name:name, label:name)
            let outflow = row["outflowCents"].number
            let inflow = row["inflowCents"].number
            group.outflow += outflow
            group.inflow += inflow
            if branches.contains(index) {
                let child = parent == nil ? "Directly in " + name : (item?.name ?? key)
                group.children.append(SpendingGroup(id:key, name:child, label:categoryLabel(key,in:data),
                                                    outflow:outflow, inflow:inflow))
            }
            groups[index] = group
        }
        return groups.values.sorted {
            $0.net == $1.net ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : $0.net > $1.net
        }
    }
}

private func categoryLabel(_ key: String, in data: JSONValue) -> String {
    data["categoryTree"].list.first {
        $0["key"].text.caseInsensitiveCompare(key) == .orderedSame
    }?["label"].text ?? key
}

private struct MerchantRuleEditor: View {
    @Binding var catalog: JSONValue
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let rule: JSONValue
    @State private var category = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var removing = false

    var body: some View {
        Form {
            Section {
                Text(rule["merchant"].text).font(.headline)
                Text(ruleDescription(rule,in:catalog)).foregroundStyle(.secondary)
            }
            Section {
                Picker("Always use",selection:$category) {
                    Text("Choose a category").tag("")
                    ForEach(catalog["categoryTree"].list.indices,id:\.self) { i in
                        let item = catalog["categoryTree"].list[i]
                        if isRuleCategory(item["key"].text) {
                            Text(item["label"].text).tag(item["key"].text)
                        }
                    }
                }
                Button("Save merchant rule") { Task { await update("always") } }
                    .disabled(category.isEmpty)
            } footer: {
                Text("Applies to all future purchases from this merchant for your household, regardless of amount. Previous purchases stay as they are.")
            }
            Section {
                if ["off","always"].contains(rule["mode"].text) {
                    Button("Resume learning from past choices") { Task { await update("learn") } }
                }
                if rule["mode"].text != "off" {
                    Button("Remove rule",role:.destructive) { removing = true }
                        .alert("Stop learning for this merchant?",isPresented:$removing) {
                            Button("Remove rule",role:.destructive) { Task { await update("off") } }
                            Button("Cancel",role:.cancel) {}
                        } message: {
                            Text("All rules and suggestions for this merchant will stop. You can resume learning later.")
                        }
                }
            }
            if saving { ProgressView("Saving rule…") }
            if let failure { Text(failure).foregroundStyle(.red) }
        }.formStyle(.grouped).disabled(saving)
        .navigationTitle("Merchant rule").billsTitleStyle()
        .onAppear { category = rule["mode"].text == "off" ? "" : rule["category"].text }
    }

    @MainActor private func update(_ mode: String) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let result = try await store.json("api/bank/merchant-rule",body:[
                "revision":catalog["revision"].number,"key":rule["key"].text,"mode":mode,"category":category
            ])
            dismiss()
            catalog = result
        } catch { failure = RequestFeedback.message(error) }
    }
}

private func isRuleCategory(_ key: String) -> Bool {
    !["","uncategorized","other","unknown","income","delivery income","transfer","transfer in","transfer out"].contains(key.lowercased())
}

private func ruleDescription(_ rule: JSONValue,in data: JSONValue) -> String {
    let label = categoryLabel(rule["category"].text,in:data)
    let scope = rule["scope"].text
    let prefix = scope.isEmpty ? "" : scope + " · "
    switch rule["mode"].text {
    case "off": return "Learning off"
    case "always": return "Always · " + label
    default:
        let action = rule["mode"].text == "learned" ? "Automatic" : "Suggested"
        let count = Int(rule["count"].number)
        let total = Int(rule["total"].number)
        return "\(prefix)\(action) · \(label) · \(count) of \(total) choices"
    }
}

private struct MerchantRulesView: View {
    @Binding var catalog: JSONValue
    var body: some View {
        List {
            Section {
                Text("Three or more matching choices with no exceptions automate new purchases. Two matching choices or a two-thirds majority can suggest a category.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            let rules = catalog["merchantRules"].list
            if rules.isEmpty {
                Text("No rules yet. Choose a category on a purchase to start learning.").foregroundStyle(.secondary)
            }
            ForEach(rules.indices,id:\.self) { index in
                let rule = rules[index]
                NavigationLink {
                    MerchantRuleEditor(catalog:$catalog,rule:rule)
                } label: {
                    VStack(alignment:.leading,spacing:4) {
                        Text(rule["merchant"].text).font(.headline)
                        Text(ruleDescription(rule,in:catalog)).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(minHeight:44)
                }
            }
        }.navigationTitle("Learned rules").billsTitleStyle()
    }
}

private struct SpendingCategoryManager: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    @State var catalog: JSONValue
    @State private var destination = ""
    @State private var confirmingRemoval = false
    @State private var editing = false
    @State private var key = ""
    @State private var name = ""
    @State private var parent = ""
    @State private var saving = false
    @State private var error: String?

    private var items: [SpendingCategory] { catalog["categoryTree"].list.map(SpendingCategory.init) }
    private var roots: [SpendingCategory] { items.filter { $0.parent.isEmpty } }
    private var hasChildren: Bool { !key.isEmpty && items.contains { $0.parent == key } }

    var body: some View {
        NavigationStack {
            Group {
                if editing {
                    Form {
                        Section {
                            TextField("Category name",text:$name).sparedayEntryField()
                            if hasChildren {
                                Text("Move the subcategories first to make this a subcategory.").foregroundStyle(.secondary)
                            } else {
                                Picker("Parent",selection:$parent) {
                                    Text("None (top level)").tag("")
                                    ForEach(roots.filter { $0.id != key }) { root in
                                        Text(root.name).tag(root.id)
                                    }
                                }
                            }
                        } footer: {
                            Text("Changes apply to your household’s past and future spending.")
                        }
                        if !key.isEmpty && !["Income","Delivery income","Uncategorized"].contains(key) {
                            removalSection
                        }
                        if let error { Text(error).foregroundStyle(.red) }
                        if saving { ProgressView("Saving category…") }
                    }.formStyle(.grouped).disabled(saving)
                } else {
                    List {
                        if catalog["merchantRules"] != .null {
                            NavigationLink {
                                MerchantRulesView(catalog:$catalog)
                            } label: {
                                Label("Learned rules",systemImage:"wand.and.stars")
                            }
                        }
                        Button { edit(nil) } label: { Label("Add category",systemImage:"plus.circle") }
                        ForEach(roots) { root in
                            Section {
                                row(root)
                                ForEach(items.filter { $0.parent == root.id }) { child in
                                    row(child).padding(.leading,24)
                                }
                                Button { edit(nil,under:root.id) } label: {
                                    Label("Add subcategory",systemImage:"plus")
                                }.padding(.leading,24).accessibilityLabel("Add subcategory under " + root.name)
                            }
                        }
                    }
                }
            }
            .navigationTitle(editing ? (key.isEmpty ? "New category" : "Edit category") : "Categories")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(editing ? "Cancel" : "Done") {
                        if editing { editing = false } else { dismiss() }
                    }.disabled(saving)
                }
                if editing {
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Save") { Task { await save() } }
                            .disabled(saving || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }.interactiveDismissDisabled(editing)
    }

    private var destinations: [SpendingCategory] {
        items.filter { $0.id != key && !["Income","Delivery income"].contains($0.id) }
    }

    private var removalSection: some View {
        Section("Remove category") {
            if hasChildren {
                Text("Move or remove the subcategories first.").foregroundStyle(.secondary)
            } else {
                Picker("Move transactions to",selection:$destination) {
                    Text("Choose a category").tag("")
                    ForEach(destinations) { item in
                        Text(categoryLabel(item.id,in:catalog)).tag(item.id)
                    }
                }
                Text("Past and future transactions will use the selected category. Choose Uncategorized to review them later.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Remove category…",role:.destructive) { confirmingRemoval = true }
                    .disabled(saving || destination.isEmpty)
                    .alert("Remove “\(categoryLabel(key,in:catalog))”?",isPresented:$confirmingRemoval) {
                        Button("Remove category",role:.destructive) { Task { await remove() } }
                        Button("Cancel",role:.cancel) {}
                    } message: {
                        Text("Your household’s transactions will move to “\(categoryLabel(destination,in:catalog))”. This cannot be undone.")
                    }
            }
        }
    }

    @MainActor private func remove() async {
        guard !saving, !destination.isEmpty else { return }
        saving = true
        defer { saving = false }
        do {
            catalog = try await store.json("api/bank/category/remove",body:[
                "revision":catalog["revision"].number,"key":key,"destination":destination
            ])
            editing = false
        } catch { self.error = RequestFeedback.message(error) }
    }

    private func row(_ item: SpendingCategory) -> some View {
        Button { edit(item) } label: {
            HStack {
                Label(item.name,systemImage:SpendingStyle.icon(categoryLabel(item.id,in:catalog)))
                    .font(item.parent.isEmpty ? .headline : .body)
                Spacer()
                Image(systemName:"pencil").foregroundStyle(.secondary)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Edit " + categoryLabel(item.id,in:catalog))
    }

    private func edit(_ item: SpendingCategory?,under root: String = "") {
        key = item?.id ?? ""
        name = item?.name ?? ""
        parent = item?.parent ?? root
        let matches = destinations.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        destination = matches.count == 1 ? matches[0].id : ""
        error = nil
        editing = true
    }

    @MainActor private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            catalog = try await store.json("api/bank/category",body:[
                "revision":catalog["revision"].number,"key":key,"name":name,"parent":parent
            ])
            editing = false
        } catch { self.error = RequestFeedback.message(error) }
    }
}

extension BillsStore {
    func spendingPeriod(_ requested: JSONValue,previousAccount: JSONValue,compare: Bool) async throws -> (JSONValue,JSONValue) {
        let options = compare ? "&compare=cycles" : ""
        let live = try await json("api/bank/overview?period=cycle" + options)
        guard requested != .null, live["selectedAccountId"] == previousAccount,
              let window = live["archive"].list.first(where: {
                  $0["start"] == requested["start"] && $0["end"] == requested["end"]
              }) else { return (live,live) }
        try Task.checkCancellation()
        let query = spendingQuery(period:"custom",start:window["start"].text,end:window["end"].text,
                                  account:live["selectedAccountId"].text)
        let archive = try await json("api/bank/overview" + query + options)
        return (live,archive)
    }
}

struct SpendingPeriodPicker: View {
    @Environment(\.theme) private var theme
    let currentPeriod: JSONValue
    let data: JSONValue
    let select: (JSONValue) -> Void
    private var archived: Bool { data["period"].text == "custom" }
    var body: some View {
        let periods = currentPeriod["archive"].list
        let range = SpendingFunding.rangeLabel(data["start"].text,data["end"].text)
        return Menu {
            Button {
                select(.null)
            } label: {
                let dates = SpendingFunding.rangeLabel(currentPeriod["start"].text,currentPeriod["end"].text)
                Label("Current · " + dates,systemImage:archived ? "calendar" : "checkmark")
            }
            if !periods.isEmpty {
                Section("Archived periods") {
                    ForEach(periods.indices,id:\.self) { index in
                        let period = periods[index]
                        let selected = archived && period["start"] == data["start"] && period["end"] == data["end"]
                        Button {
                            select(period)
                        } label: {
                            Label(SpendingFunding.rangeLabel(period["start"].text,period["end"].text),
                                  systemImage:selected ? "checkmark" : "archivebox")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing:12) {
                Image(systemName:archived ? "archivebox" : "calendar")
                    .foregroundStyle(theme.accent).frame(width:36,height:36)
                    .background(theme.accent.opacity(0.1),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:4) {
                    Text(archived ? "Archived period" : "Current period · " + data["periodLabel"].text)
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(range).font(.headline).foregroundStyle(.primary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                if !periods.isEmpty { Image(systemName:"chevron.down").font(.subheadline.bold()).foregroundStyle(theme.accent) }
            }.multilineTextAlignment(.leading).padding(16).background(theme.panel,in:RoundedRectangle(cornerRadius:20))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(periods.isEmpty)
        .accessibilityLabel("Spending period")
        .accessibilityValue((archived ? "Archived, " : "Current, ") + range)
        .accessibilityHint(periods.isEmpty ? "No earlier periods available" : "Choose a current or archived spending period")
    }

}

struct SpendingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("spending-cushion") private var cushion = 0.0
    @State private var data: JSONValue = .null
    @State private var busy = false
    @State private var loading = false
    @State private var requestVersion = 0
    @State private var error: String?
    @State private var message: String?
    @State private var bankSettings = false
    @State private var showGuide = false
    @State private var reviewing = false
    @State private var managingCategories = false
    @State private var showCategories = false
    @State private var spendingParent: String?
    #if os(macOS)
    @State private var hoveredSlice: String?
    #else
    @State private var spendingAngle: Double?
    #endif
    @State private var selected: SourceSelection?
    @State private var disconnect: SourceSelection?
    #if os(macOS)
    @Environment(MacSpendingActivity.self) private var activity
    @Environment(\.openWindow) private var openWindow
    private let dashboardSpacing: CGFloat = 20
    private let scrollBottomPadding: CGFloat = 0
    private let dailyChartTitleFont: Font = .title3.bold()
    #else
    @State private var drill: SpendingDrill?
    private let dashboardSpacing: CGFloat = 18
    private let scrollBottomPadding: CGFloat = 20
    private let dailyChartTitleFont: Font = .headline
    #endif
    private var owner: Bool { store.snapshot?.viewOnly == false && !store.demo }
    private var account: JSONValue { data["accounts"].list.first { $0["id"] == data["selectedAccountId"] } ?? .null }
    private var connection: JSONValue { data["connections"].list.first { $0["id"] == account["connectionId"] } ?? .null }
    @State private var currentPeriod: JSONValue = .null
    private var archived: Bool { data["period"].text == "custom" }

    private func nextFunding(at now: Date) -> SpendingFunding? {
        SpendingFunding.next(in: store.snapshot?.days ?? [], after: Dates.iso(now))
    }
    private func hasFreshBalance(at now: Date) -> Bool {
        guard account["authorized"].flag, connection["status"].text != "reconnect_required", account["balanceError"].text.isEmpty, let date = Dates.timestamp(account["verifiedAt"].text) else { return false }
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < 2 * 3600
    }
    private func dollars(_ value: JSONValue) -> Double { value.number/100 }
    var body: some View {
        ZStack {
            AppBackground()
            GeometryReader { viewport in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:dashboardSpacing) {
                        if !owner { welcome }
                        if let error { notice(error,icon:"exclamationmark.circle",color:Theme.coral) }
                        if let message { notice(message,icon:"info.circle",color:theme.accent) }
                        if loading || store.spendingSyncInProgress { ProgressView("Updating spending…").frame(maxWidth:.infinity) }
                        if owner && data != .null {
                            if account != .null {
                                if !archived && data["requiredReviews"] != .null {
                                    Button { reviewing = true } label: {
                                        Panel {
                                            HStack {
                                                Label("Review transactions",systemImage:"checklist")
                                                Spacer()
                                                Text(data["requiredReviews"].number == 0 ? "0 to review" : "\(Int(data["requiredReviews"].number)) left")
                                                    .foregroundStyle(theme.accent)
                                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                            }
                                        }
                                    }.buttonStyle(.plain)
                                }
                                SpendingPeriodPicker(currentPeriod:currentPeriod,data:data) { period in
                                    Task { await reload(period:period) }
                                }.disabled(loading || busy || store.spendingSyncInProgress)
                                #if os(macOS)
                                macDashboard(width: viewport.size.width - 40)
                                #else
                                if !archived { balanceCard }
                                summaryCard
                                if data["transactionCount"].number > 0 {
                                    if !data["netCategories"].list.isEmpty || data["hiddenCategoryCount"].number > 0 { categoriesCard }
                                    if !data["insights"]["daily"].list.isEmpty { dailyCard }
                                    if !data["merchants"].list.isEmpty { merchantsCard }
                                    recentCard
                                } else { emptyActivity }
                                #endif
                            } else { welcome }
                        }
                    }.padding(20).padding(.bottom,scrollBottomPadding)
                }
            }
        }
        .navigationTitle("Spending")
        .toolbar { ToolbarItemGroup(placement:.billsTrailing) {
            if owner && !data["categoryTree"].list.isEmpty {
                Button { managingCategories = true } label: { Label("Manage categories",systemImage:"tag") }
            }
            Button { Task { await sync() } } label: { Label("Sync bank activity",systemImage:"arrow.clockwise") }.disabled(busy || store.spendingSyncInProgress || !owner || connection == .null || !account["authorized"].flag || !data["configured"].flag)
            Button { bankSettings = true } label: { Label("Accounts and spending settings",systemImage:"building.columns") }
        } }
        .refreshable { await sync() }
        .task(id:owner) { await resumeConnection() }
        .onChange(of:store.bankLinkRevision) { _, _ in
            if !busy { Task { await reload() } }
        }
        .onChange(of:phase) { _, next in if next == .active { Task { await resumeConnection() } } }
        .onChange(of:store.spendingSyncInProgress) { _, syncing in
            if !syncing { Task { await resumeConnection() } }
        }
        .sheet(isPresented:$reviewing,onDismiss:{ Task { await reload() } }) {
            SpendingReview(data:data).billsSheetSize()
        }
        .sheet(isPresented:$managingCategories,onDismiss:{ Task { await reload() } }) {
            SpendingCategoryManager(catalog:data).billsSheetSize()
        }
        .sheet(isPresented:$bankSettings) { settingsSheet.billsSheetSize() }
        .sheet(isPresented:$showGuide) { guideSheet.billsSheetSize() }
        .sheet(item:$selected) { SpendingTransactionEditor(value:$0.value,data:data,start:data["start"].text,end:data["end"].text) { _ in await reload() }.billsSheetSize() }
        #if os(macOS)
        .onChange(of:activity.editRevision) { _, _ in Task { await reload() } }
        #else
        .sheet(item:$drill,onDismiss:{ Task { await reload() } }) { request in
            SpendingActivityView(request:request,accountId:account["id"].text,start:data["start"].text,end:data["end"].text)
        }
        #endif
    }
    #if os(macOS)
    private func macDashboard(width: CGFloat) -> some View {
        let column = GridItem(.flexible(minimum: 0), spacing: dashboardSpacing, alignment: .topLeading)
        let hasActivity = data["transactionCount"].number > 0
        let hasCategories = !data["netCategories"].list.isEmpty || data["hiddenCategoryCount"].number > 0
        let hasMerchants = !data["merchants"].list.isEmpty

        return VStack(alignment: .leading, spacing: dashboardSpacing) {

            if archived { summaryCard }
            LazyVGrid(columns: width >= 820 ? [column, column] : [column], alignment: .leading, spacing: dashboardSpacing) {
                if !archived {
                    balanceCard
                    summaryCard
                }
                if hasActivity && (hasCategories || hasMerchants) {
                    VStack(alignment: .leading, spacing: dashboardSpacing) {
                        if hasCategories { categoriesCard }
                        if hasMerchants { merchantsCard }
                    }
                    macActivityColumn
                }
            }

            if !hasActivity {
                emptyActivity
            } else if !hasCategories && !hasMerchants {
                macActivityColumn
            }
        }
    }

    private var macActivityColumn: some View {
        VStack(alignment: .leading, spacing: dashboardSpacing) {
            if !data["insights"]["daily"].list.isEmpty { dailyCard }
            recentCard
        }
    }
    #endif

    private func showActivity(_ drill: SpendingDrill) {
        #if os(macOS)
        activity.request = .init(drill:drill,accountId:account["id"].text,start:data["start"].text,end:data["end"].text)
        openWindow(id:MacSpendingActivity.windowID)
        #else
        self.drill = drill
        #endif
    }
    private func notice(_ text: String,icon: String,color: Color) -> some View {
        Label(text,systemImage:icon).font(.footnote).foregroundStyle(color).padding(16).frame(maxWidth:.infinity,alignment:.leading).background(theme.panel,in:RoundedRectangle(cornerRadius:18))
    }
    private var welcome: some View {
        Panel {
            Image(systemName:"cart.fill").font(.system(size:36)).foregroundStyle(theme.accent)
            Text("Everyday money, in focus.").font(.sparedayHeading(.title))
            Text(owner ? "See your spending between transfers, the places you visit, and what’s available for the days ahead." : "Sign in with the owner account to see your connected spending account.").foregroundStyle(.secondary)
            if owner { Button("Choose or connect an account",systemImage:"building.columns") { bankSettings = true }.buttonStyle(.borderedProminent) }
        }
    }
    private var balanceCard: some View {
        TimelineView(.everyMinute) { _ in
            balanceCard(at: Date())
        }
    }
    private func balanceCard(at now: Date) -> some View {
        let fresh = hasFreshBalance(at: now)
        let nextFunding = nextFunding(at: now)
        let availableCents = account["availableCents"]
        let guide = nextFunding?.dailyGuide(availableCents: availableCents == .null ? nil : availableCents.number,
                                           reserve: cushion, now: now, fresh: fresh && account["authorized"].flag)
        return Panel {
            HStack {
                Label(account["institution"].text,systemImage:"building.columns.fill").font(.subheadline.weight(.semibold))
                Spacer()
                Text("•••• "+account["mask"].text).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            VStack(alignment:.leading,spacing:4) {
                Text(account["authorized"].flag ? "Available in your spending account" : "Saved balance · disconnected").font(.subheadline).foregroundStyle(.secondary)
                if account["availableCents"] != .null {
                    Text(dollars(account["availableCents"]).dollars)
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .monospacedDigit().foregroundStyle(theme.accent).minimumScaleFactor(0.7)
                } else { Text("Balance unavailable").font(.title2.bold()) }
                BalanceStatus(account:account,connection:connection)
                if account["authorized"].flag {
                    if connection["status"].text == "reconnect_required" {
                        if store.sharedMember {
                            Text("Your partner manages this bank connection.").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Button("Reconnect bank",systemImage:"link") { Task { await connect(connection["id"].text) } }
                                .disabled(busy || store.spendingSyncInProgress)
                        }
                    } else {
                        Button("Refresh balance",systemImage:"arrow.clockwise") {
                            Task { await perform {
                                _ = try await store.json("api/bank/balance",body:["connectionId":connection["id"].text])
                                store.bankLinkRevision += 1
                                await reload()
                            } }
                        }.disabled(busy || store.spendingSyncInProgress)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            lastTransferCard
            if !connection["lastError"].text.isEmpty { Text(connection["lastError"].text).font(.footnote).foregroundStyle(Theme.coral) }
            if connection["updateStatus"].text == "NOT_READY" { Text("Your initial history is still arriving. Sync again shortly.").font(.footnote).foregroundStyle(.secondary) }
            Divider()
            if let funding = nextFunding {
                Button {
                    NotificationRoute.shared.open(["destination":"calendar","date":funding.date])
                } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Label("Next planned funding",systemImage:"arrow.down.left.circle").font(.caption).foregroundStyle(.secondary)
                            Text(Dates.label(funding.date)).font(.subheadline.bold())
                        }
                        Spacer()
                        Text(funding.amount.dollars).font(.subheadline.bold()).monospacedDigit()
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else { Label("No upcoming spending transfer on the calendar",systemImage:"calendar").font(.footnote).foregroundStyle(.secondary) }
            if let guide {
                Button { showGuide = true } label: {
                    HStack(alignment: .top, spacing: SparedayLayout.gap) {
                        VStack(alignment: .leading, spacing: SparedayLayout.compact) {
                            SparedayValueRow {
                                Text(guide.isAfternoon ? "Rest of today" : "Daily guide until funding")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            } value: {
                                Text(guide.isAfternoon ? guide.today.dollars : guide.today.dollars + " / day")
                                    .font(.title3.bold()).monospacedDigit().foregroundStyle(theme.accent)
                            }
                            if guide.isAfternoon, let fullDay = guide.fullDay {
                                SparedayValueRow {
                                    Text("Per full day until funding").foregroundStyle(.secondary)
                                } value: {
                                    Text(fullDay.dollars).monospacedDigit()
                                }.font(.subheadline)
                            }
                        }
                        Image(systemName: "info.circle").foregroundStyle(theme.accent).accessibilityHidden(true)
                    }
                    .padding(SparedayLayout.gap)
                    .frame(minHeight: 44)
                    .background(theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: SparedayLayout.highlightRadius))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityHint("Shows how the spending guide is calculated")
            } else if account["authorized"].flag && !fresh { Text("Refresh your balance to update the daily guide.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private var lastTransferCard: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label(data["latestFunding"]["count"].number > 1 ? "Last funding day" : "Last funding transfer",systemImage:"arrow.down.circle.fill").font(.subheadline.bold()).foregroundStyle(theme.accent)
                Spacer()
                if data["latestFunding"] != .null { Text("Posted").font(.caption2.bold()).padding(.horizontal,8).padding(.vertical,4).background(theme.accent.opacity(0.14),in:Capsule()) }
            }
            if data["latestFunding"] != .null {
                Text(SpendingFunding.postedDate(data["latestFunding"]["date"].text)).font(.title3.bold()).fixedSize(horizontal:false,vertical:true)
                HStack(alignment:.firstTextBaseline) {
                    Text(dollars(data["latestFunding"]["count"].number > 1 ? data["latestFunding"]["totalCents"] : data["latestFunding"]["amountCents"]).dollars).font(.title2.bold()).monospacedDigit()
                    Spacer()
                    Text(SpendingFunding.age(of:data["latestFunding"]["date"].text,today:data["today"].text.isEmpty ? Dates.today : data["today"].text)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                }
                Text(data["latestFunding"]["count"].number > 1 ? "\(Int(data["latestFunding"]["count"].number)) transfers received on this date" : data["latestFunding"]["merchant"].text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text("Funding transfers · excludes matched reimbursements").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("No posted funding transfer in the imported history.").font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
        .background(theme.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:18))
        .overlay(RoundedRectangle(cornerRadius:18).stroke(theme.accent.opacity(0.25)))
        .accessibilityElement(children:.combine)
    }
    private var summaryCard: some View {
        Panel {
            HStack(alignment:.firstTextBaseline) {
                Text("Period summary").font(.title3.bold())
                Spacer()
                Button { showActivity(SpendingDrill(title:"All activity")) } label: { Label("Activity",systemImage:"arrow.up.right") }.font(.caption.bold())
            }
            Button { showActivity(SpendingDrill(title:"Purchases",filter:"purchases")) } label: {
                VStack(alignment:.leading,spacing:4) {
                    Text("Posted purchases").font(.subheadline).foregroundStyle(.secondary)
                    HStack { Text(dollars(data["totals"]["postedSpendingCents"]).dollars).font(.system(size:34,weight:.bold,design:.rounded)).minimumScaleFactor(0.6).lineLimit(1); Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing:12) {
                smallMetric("Pending purchases",value:dollars(data["totals"]["pendingSpendingCents"]),icon:"clock",filter:"pending")
                smallMetric("Credits & refunds",value:dollars(data["totals"]["creditsCents"]),icon:"arrow.uturn.backward",filter:"credits")
            }
            smallMetric("Income",value:dollars(data["totals"]["incomeCents"]),icon:"banknote",filter:"income")
            ForEach(data["incomeCategories"].list.indices,id:\.self) { index in
                let entry = data["incomeCategories"].list[index]
                Button {
                    showActivity(SpendingDrill(title:categoryLabel(entry["name"].text,in:data),filter:"income",category:entry["categoryKey"].text.isEmpty ? entry["name"].text : entry["categoryKey"].text))
                } label: {
                    HStack {
                        Text(categoryLabel(entry["name"].text,in:data))
                        Spacer()
                        Text(dollars(entry["amountCents"]).dollars).monospacedDigit()
                        Image(systemName:"chevron.right").font(.caption)
                    }.font(.subheadline)
                }.buttonStyle(.plain)
            }
            if data["requiredReviews"] == .null && data["insights"]["reviewCount"].number > 0 {
                Button { showActivity(SpendingDrill(title:"Needs a category",filter:"review")) } label: { Label("\(Int(data["insights"]["reviewCount"].number)) items need a category",systemImage:"tag.circle").font(.footnote) }
            }
        }
    }
    private func smallMetric(_ title: String,value: Double,icon: String,filter: String) -> some View {
        Button { showActivity(SpendingDrill(title:title,filter:filter)) } label: {
            VStack(alignment:.leading,spacing:8) { Label(title,systemImage:icon).font(.caption).foregroundStyle(.secondary); Text(value.dollars).font(.headline).monospacedDigit() }.frame(maxWidth:.infinity,alignment:.leading).padding(12).background(theme.panel,in:RoundedRectangle(cornerRadius:14))
        }.buttonStyle(.plain)
    }
    private func openGroup(_ group: SpendingGroup) {
        if group.children.isEmpty {
            showActivity(SpendingDrill(title:group.label,filter:"posted",category:group.id))
        } else {
            spendingParent = group.id
        }
    }

    private var categoriesCard: some View {
        let parents = SpendingGroup.parents(in:data)
        let parent = parents.first { $0.id == spendingParent && !$0.children.isEmpty }
        let groups = parent?.children ?? parents
        let positive = groups.filter { $0.net > 0 }
        let total = positive.reduce(0.0) { $0 + $1.net }
        let limit = parent != nil || showCategories ? groups.count : 4
        return Panel {
            Text("Where it went").font(.sparedayHeading(.title3))
            if let parent {
                Button { spendingParent = nil } label: {
                    Label("All categories",systemImage:"chevron.left").frame(minHeight:44)
                }.font(.subheadline)
                SparedayValueRow {
                    Text(parent.name).font(.headline)
                } value: {
                    Text((parent.net < 0 ? "+" : "") + (abs(parent.net)/100).dollars)
                        .font(.headline).monospacedDigit()
                }
            } else {
                Text("Posted spending after credits and transfers. Select a slice or category for details.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if total > 0 {
                spendingDonut(positive)
            }
            ForEach(Array(groups.prefix(limit).enumerated()),id:\.element.id) { i,c in
                netCategoryRow(c,index:i,total:total)
            }
            if parent == nil {
                if groups.count > 4 {
                    Button(showCategories ? "Show fewer categories" : "See all categories") {
                        withAnimation(reduceMotion ? nil : .easeOut(duration:0.18)) { showCategories.toggle() }
                    }.font(.footnote)
                }
                let hidden = Int(data["hiddenCategoryCount"].number)
                if hidden > 0 {
                    Button {
                        showActivity(SpendingDrill(title:"Hidden from Where it went",filter:"hidden"))
                    } label: {
                        Label("View hidden transactions (\(hidden))",systemImage:"eye.slash")
                    }.font(.footnote)
                }
            }
        }
        .onChange(of:data["start"].text) { _,_ in spendingParent = nil }
        .onChange(of:data["end"].text) { _,_ in spendingParent = nil }
    }

    private func spendingDonut(_ groups: [SpendingGroup]) -> some View {
        Chart(Array(groups.enumerated()),id:\.element.id) { i,c in
            SectorMark(angle:.value("Net spending",c.net/100),innerRadius:.ratio(0.68),angularInset:2)
                .cornerRadius(4).foregroundStyle(SpendingStyle.color(i))
                .accessibilityLabel(Text(c.name))
                .accessibilityValue(Text((c.net/100).dollars))
        }
        .frame(height:170).chartLegend(.hidden)
        #if os(macOS)
        // macOS chart selection changes on hover. Only a click may navigate.
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                hoveredSlice = slice(at:point, in:plot, groups:groups)?.id
                            case .ended:
                                hoveredSlice = nil
                            }
                        }
                        .onTapGesture { point in
                            hoveredSlice = nil
                            if let group = slice(at:point, in:plot, groups:groups) {
                                openGroup(group)
                            }
                        }
                }
            }
        }
        .overlay {
            if let group = groups.first(where: { $0.id == hoveredSlice }) {
                VStack(spacing:2) {
                    Text(group.name).font(.caption).lineLimit(2)
                    Text((group.net/100).dollars).font(.callout.bold()).monospacedDigit()
                }
                .multilineTextAlignment(.center)
                .padding(8).frame(maxWidth:132)
                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:10))
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onDisappear { hoveredSlice = nil }
        #else
        .chartAngleSelection(value:$spendingAngle)
        .onChange(of:spendingAngle) { _, angle in
            guard let angle else { return }
            spendingAngle = nil
            var end = 0.0
            for group in groups {
                end += group.net/100
                if angle < end {
                    openGroup(group)
                    return
                }
            }
        }
        #endif
    }

    #if os(macOS)
    private func slice(at point: CGPoint, in plot: CGRect, groups: [SpendingGroup]) -> SpendingGroup? {
        let x = point.x - plot.midX
        let y = point.y - plot.midY
        let radius = min(plot.width, plot.height) / 2
        let distance = hypot(x,y)
        guard radius > 0, distance >= radius * 0.68, distance <= radius else { return nil }
        // SectorMark starts at twelve o'clock and advances clockwise.
        let turn = Double(atan2(x,-y)) / (2 * Double.pi)
        let fraction = turn < 0 ? turn + 1 : turn
        let target = fraction * groups.reduce(0.0) { $0 + $1.net }
        var end = 0.0
        for group in groups {
            end += group.net
            if target < end { return group }
        }
        return nil
    }
    #endif

    private func netCategoryRow(_ c:SpendingGroup,index:Int,total:Double) -> some View {
        let net = c.net
        let tint = net > 0 ? SpendingStyle.color(index) : Theme.positive
        let amount = (net < 0 ? "+" : "") + (abs(net)/100).dollars
        let share = net > 0 && total > 0 ? "\(Int((net/total*100).rounded()))% of net spending" : ""
        return Button { openGroup(c) } label: {
            HStack(spacing:10) {
                Image(systemName:SpendingStyle.icon(c.label)).frame(width:30,height:30)
                    .foregroundStyle(tint).background(tint.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
                SparedayValueRow {
                    VStack(alignment:.leading,spacing:3) {
                        Text(c.name).font(.subheadline.weight(.medium))
                        if c.inflow > 0 {
                            Text("\((c.outflow/100).dollars) out · \((c.inflow/100).dollars) in")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(share).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                } value: {
                    VStack(alignment:.trailing,spacing:2) {
                        Text(amount).font(.subheadline.bold()).monospacedDigit()
                        if net <= 0 { Text(net == 0 ? "Fully offset" : "Net credit").font(.caption2) }
                    }.foregroundStyle(net <= 0 ? Theme.positive : Color.primary)
                }
                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.frame(minHeight:44).multilineTextAlignment(.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityHint(c.children.isEmpty ? "View transactions" : "Show subcategories")
    }
    @State private var rhythmDay: RhythmDay?

    private var dailyCard: some View {
        Panel {
            HStack { Text("The rhythm of your spending").font(dailyChartTitleFont); Spacer(); Image(systemName:"chart.bar.xaxis").foregroundStyle(theme.accent) }
            Button {
                if let last = data["insights"]["daily"].list.last {
                    rhythmDay = RhythmDay(id:last["date"].text)
                }
            } label: {
                HStack {
                    Text("Posted purchases by day")
                    Spacer()
                    Text("View report")
                    Image(systemName:"chevron.right")
                }.font(.subheadline).frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(theme.accent)
            .accessibilityLabel("View daily spending report")
            Chart(data["insights"]["daily"].list.indices,id:\.self) { i in
                let point = data["insights"]["daily"].list[i]
                BarMark(x:.value("Day",Dates.date(point["date"].text),unit:.day),y:.value("Purchases",dollars(point["amountCents"]))).foregroundStyle(theme.accent.gradient).cornerRadius(3)
            }.frame(height:140).chartYAxis { AxisMarks(position:.leading) }.chartXAxis { AxisMarks(values:.automatic(desiredCount:4)) { _ in AxisValueLabel(format:.dateTime.month(.abbreviated).day()) } }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let plot = geometry[anchor]
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { point in
                                guard plot.contains(point),
                                      let date: Date = proxy.value(atX:point.x - plot.minX) else { return }
                                let days = data["insights"]["daily"].list
                                if let match = days.first(where: {
                                    Calendar.current.isDate(Dates.date($0["date"].text), inSameDayAs:date)
                                }) {
                                    rhythmDay = RhythmDay(id:match["date"].text)
                                }
                            }
                    }
                }
            }
        }
        .sheet(item:$rhythmDay) { selection in
            DailyPurchaseReport(data:data, accountID:account["id"].text, day:selection.id).billsSheetSize()
        }
    }
    private var merchantsCard: some View {
        Panel {
            Text("Your top places").font(.sparedayHeading(.title3))
            ForEach(Array(data["merchants"].list.prefix(3).enumerated()),id:\.offset) { i,m in
                Button { showActivity(SpendingDrill(title:m["name"].text,filter:"purchases",merchant:m["name"].text)) } label: {
                    HStack(spacing:12) {
                        Text(String(m["name"].text.prefix(1)).uppercased()).font(.headline).frame(width:38,height:38).background(SpendingStyle.color(i).opacity(0.14),in:Circle()).foregroundStyle(SpendingStyle.color(i))
                        VStack(alignment:.leading,spacing:3) { Text(m["name"].text).font(.subheadline.weight(.medium)); Text("\(Int(m["count"].number)) purchases").font(.caption).foregroundStyle(.secondary) }
                        Spacer(); Text(dollars(m["amountCents"]).dollars).font(.subheadline.bold()); Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
    private var recentCard: some View {
        Panel {
            HStack { Text(archived ? "Period activity" : "Latest activity").font(.sparedayHeading(.title3)); Spacer(); Button("See all") { showActivity(SpendingDrill(title:"All activity")) }.font(.footnote.bold()) }
            if !archived { ActivityCheck(data:data) }
            Text("Tap a transaction to change its category.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(data["transactions"].list.prefix(5).enumerated()),id:\.offset) { _,t in
                Button { selected = SourceSelection(value:t) } label: { SpendingTransactionRow(value:t) }.buttonStyle(.plain)
                    .accessibilityHint("Opens transaction details and category editing")
                    .contextMenu { Button("Change category",systemImage:"tag") { selected = SourceSelection(value:t) } }
            }
        }
    }
    private var emptyActivity: some View {
        Panel { Image(systemName:"sparkles").font(.title).foregroundStyle(theme.accent); Text("Room for a fresh view").font(.headline); Text(archived ? "No transactions in this period." : "No activity in this cycle yet. Sync to check for new transactions.").font(.subheadline).foregroundStyle(.secondary) }
    }
    private var settingsSheet: some View {
        NavigationStack {
            List {
                if let error { Section { Text(error).foregroundStyle(Theme.coral) } }
                if let message { Section { Text(message).foregroundStyle(theme.accent) } }
                if busy { ProgressView("Working…") }
                Section("Daily guide") {
                    Picker("Keep a cushion",selection:$cushion) { ForEach([0.0,100,250,500,1000],id:\.self) { Text($0.dollars).tag($0) } }
                    Text("This sets aside money in the daily guide and Today’s spending target. It does not move money, change your bank balance, or change the bills-calendar cushion.").font(.caption).foregroundStyle(.secondary)
                }
                connectionSection
                if !data["accounts"].list.isEmpty { accountSection }
            }.navigationTitle("Spending settings").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { bankSettings = false } } }
        }
        .confirmationDialog("Disconnect this bank? Syncing will stop. Saved spending history will remain.",isPresented:Binding(get:{disconnect != nil},set:{if !$0 { disconnect = nil }})) {
            Button("Disconnect bank",role:.destructive) { let id = disconnect?.value["id"].text ?? ""; Task { await perform { _ = try await store.json("api/bank/disconnect",body:["connectionId":id,"revision":data["revision"].number]); disconnect = nil; await reload() } } }
        }
    }
    private var guideSheet: some View {
        NavigationStack {
            List {
                Section("How the daily guide works") {
                    if account["availableCents"] != .null { MetricLine(label:"Last reported available",value:dollars(account["availableCents"])) }
                    MetricLine(label:"Your protected cushion",value:cushion)
                    Text("The guide spreads your available balance after your cushion across today and the full days before the next planned transfer. Starting at noon Eastern, the rest of today counts as half a day.")
                    Text("This is a simple spending guide, not a forecast or guarantee. It does not reserve future purchases, automatic charges, or transfers out. Planned funding may arrive late. Bank availability can lag activity.")
                    Text("Pending holds may already reduce the bank’s available balance, so they are not subtracted again.")
                    Text("Change your cushion in Accounts and spending settings.").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Your daily guide").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { showGuide = false } } }
        }
    }
    private var connectionSection: some View {
        Section {
            Label("Everyday spending",systemImage:"cart").font(.headline)
            Text(store.sharedMember ? "Your household shares bank activity. You can sync it here without adding a second login." : "Connect your everyday checking account to review purchases, categories, and merchants. Sign-in opens in your browser; return here afterward to finish. Bank activity stays separate from the bills calendar.").font(.footnote).foregroundStyle(.secondary)
            if data["environment"].text == "sandbox" && data["configured"].flag { Label("Plaid test environment · sample accounts only",systemImage:"testtube.2").font(.footnote) }
            if data["setupRequired"].flag {
                Text("Bank linking needs a one-time server setup before you can connect.").font(.subheadline)
                DisclosureGroup("Connection setup") {
                    Text("The Plaid account environment and server credentials need to be configured. Keep secret keys out of this app and chat.").font(.footnote)
                    ForEach(data["missing"].list.indices,id:\.self) { i in Text(data["missing"].list[i].text).font(.caption.monospaced()) }
                }
            }
            if !store.sharedMember {
                Button { Task { await connect() } } label: { Label(busy ? "Working…" : "Add bank account",systemImage:"building.columns.fill") }.disabled(!owner || busy || !data["configured"].flag)
            }
            ForEach(data["pendingLinks"].list.indices,id:\.self) { i in
                let link = data["pendingLinks"].list[i]
                Button("Check unfinished connection",systemImage:"arrow.clockwise") { Task { await finish(link["id"].text) } }.disabled(busy)
                Button("Dismiss unfinished connection") { Task { await perform { _ = try await store.json("api/bank/link/cancel",body:["sessionId":link["id"].text]); await reload() } } }.disabled(busy)
            }
            ForEach(data["connections"].list.indices,id:\.self) { i in
                let c = data["connections"].list[i]
                DisclosureGroup(c["institution"].text) {
                    let masks = data["accounts"].list.filter { $0["connectionId"] == c["id"] && $0["authorized"].flag }.map { "••••" + $0["mask"].text }
                    if !masks.isEmpty { Text(masks.joined(separator:" · ")).font(.caption.monospaced()) }
                    Text(c["status"].text.replacingOccurrences(of:"_",with:" ").capitalized).font(.footnote)
                    if let date = Dates.timestamp(c["lastSyncedAt"].text) { Text("Retrieved \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption) }
                    if c["updateStatus"].text == "NOT_READY" { Text("Initial transaction history is still being prepared. Sync again in a moment.").font(.caption) }
                    if !c["lastError"].text.isEmpty { Text(c["lastError"].text).foregroundStyle(Theme.coral) }
                    if c["status"].text != "disconnected" {
                        Button("Sync bank activity",systemImage:"arrow.clockwise") { Task { await perform { _ = try await store.json("api/bank/sync",body:["connectionId":c["id"].text]); await reload() } } }.disabled(busy || !data["configured"].flag)
                        if store.sharedMember {
                            Text("Your partner manages this bank connection.").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Button("Reconnect",systemImage:"link") { Task { await connect(c["id"].text) } }.disabled(busy || !data["configured"].flag)
                            Button("Disconnect bank",role:.destructive) { disconnect = SourceSelection(value:c) }.disabled(busy)
                        }
                    }
                }
            }
        }
    }
    private var accountSection: some View {
        Section("Spending account") {
            ForEach(data["accounts"].list.indices,id:\.self) { i in
                let a = data["accounts"].list[i]
                Button { Task { await perform { _ = try await store.json("api/bank/select",body:["accountId":a["id"].text,"revision":data["revision"].number]); await reload() } } } label: {
                    HStack { VStack(alignment:.leading) { Text(a["name"].text); Text("••••\(a["mask"].text) · \(a["institution"].text)").font(.caption).foregroundStyle(.secondary) }; Spacer(); if a["id"] == data["selectedAccountId"] { Image(systemName:"checkmark.circle.fill").foregroundStyle(theme.accent) } }
                }.disabled(busy || !a["authorized"].flag)
            }
            if account != .null {
                if let date = Dates.timestamp(account["retrievedAt"].text) { Text("Balances retrieved \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption) }
                if account["availableCents"] != .null { MetricLine(label:"Available · last retrieved",value:dollars(account["availableCents"])) }
                if account["currentCents"] != .null { MetricLine(label:"Current · last retrieved",value:dollars(account["currentCents"])) }
                Text("Balances are reported by the bank and can lag activity. Available balance may already include pending holds; pending spending below is shown separately.").font(.caption).foregroundStyle(.secondary)
            } else { Text("Choose the checking account you use for everyday spending.").font(.footnote) }
        }
    }
    @MainActor private func perform(_ action: () async throws -> Void) async {
        guard owner, !busy else { return }; busy = true; error = nil; message = nil; defer { busy = false }
        do { try await action() }
        catch {
            guard let failure = RequestFeedback.refresh(error) else { return }
            await reload()
            if !Task.isCancelled { self.error = failure }
        }
    }
    @MainActor private func reload(period: JSONValue? = nil) async {
        guard owner, !Task.isCancelled else { return }
        requestVersion += 1
        let version = requestVersion
        loading = true
        defer { if version == requestVersion { loading = false } }
        // nil refreshes the selection. JSON null explicitly returns to the live cycle.
        let requested = period ?? (archived ? data : .null)
        let previousAccount = data["selectedAccountId"]
        do {
            let (live,result) = try await store.spendingPeriod(requested,previousAccount:previousAccount,compare:false)
            guard version == requestVersion, !Task.isCancelled else { return }
            currentPeriod = live
            data = result
            error = nil
        }
        catch { if version == requestVersion, let failure = RequestFeedback.refresh(error) { self.error = failure } }
    }
    @MainActor private func sync() async {
        guard owner, !store.spendingSyncInProgress else { return }
        guard connection != .null, account["authorized"].flag else { await reload(); return }
        await perform {
            let id = connection["id"].text
            var balanceFailure: String?
            do { _ = try await store.json("api/bank/balance",body:["connectionId":id]) }
            catch {
                guard let failure = RequestFeedback.refresh(error) else { return }
                balanceFailure = failure
            }
            try Task.checkCancellation()
            defer { store.bankLinkRevision += 1 }
            await reload()
            try Task.checkCancellation()
            guard connection["status"].text != "reconnect_required" else {
                if let balanceFailure { error = balanceFailure }
                return
            }
            do { _ = try await store.json("api/bank/sync",body:["connectionId":id]) }
            catch { await reload(); throw error }
            await reload()
            if !Task.isCancelled, error == nil, let balanceFailure { error = balanceFailure }
        }
    }
    @MainActor private func resumeConnection() async {
        guard owner, !busy else { return }
        await reload()
        if !Task.isCancelled, !store.spendingSyncInProgress, let pending = data["pendingLinks"].list.first { await finish(pending["id"].text) }
    }
    @MainActor private func connect(_ id: String? = nil) async {
        guard owner, !busy else { return }; busy = true; error = nil; message = nil
        do {
            let opened = try await openBankLink(store,id:id)
            busy = false
            if opened { message = "Finish in your browser, then return to the Spending tab. We’ll verify your connection here." }
            else { error = "Could not open your browser. Check your unfinished connection or try again." }
            await reload()
        } catch { busy = false; self.error = RequestFeedback.refresh(error) }
    }
    @MainActor private func finish(_ id: String) async {
        await perform {
            for attempt in 0..<4 {
                let result = try await store.json("api/bank/link/finish",body:["sessionId":id])
                if result["state"].text == "connected" {
                    for bank in result["overview"]["connections"].list where bank["status"].text == "awaiting_sync" {
                        _ = try? await store.json("api/bank/balance",body:["connectionId":bank["id"].text,"automatic":true])
                    }
                    await reload()
                    store.bankLinkRevision += 1
                    if account["authorized"].flag && connection["status"].text != "reconnect_required" {
                        message = "Bank connected. Sync activity for the latest transactions."
                    } else {
                        message = "Review the accounts shared with Spareday in Accounts."
                        bankSettings = true
                    }
                    return
                }
                if result["state"].text == "no_supported_accounts" { store.bankLinkRevision += 1; await reload(); message = "No USD checking accounts were shared. Reconnect and select your everyday checking account."; bankSettings = true; return }
                if result["state"].text == "exited" { _ = try await store.json("api/bank/link/cancel",body:["sessionId":id]); message = "No bank account was connected."; await reload(); return }
                if attempt < 3 { try await Task.sleep(for:.seconds(1)) }
            }
            message = "Plaid is still finishing. Check your unfinished connection in Accounts shortly."; await reload()
        }
    }
}
private struct RhythmDay: Identifiable {
    let id: String
}

private struct DailyPurchaseReport: View {
    let data: JSONValue
    let accountID: String
    @State var day: String
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    @State private var detail: JSONValue = .null
    @State private var failure: String?

    private struct Group: Identifiable {
        let id: String
        let name: String
        let rows: [JSONValue]
        var cents: Double { rows.reduce(0) { $0 + $1["amountCents"].number } }
    }

    private var days: [JSONValue] { data["insights"]["daily"].list }
    private var groups: [Group] {
        let source = detail == .null ? data : detail
        let tree = source["categoryTree"].list.map(SpendingCategory.init)
        let catalog = Dictionary(tree.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let purchases = source["transactions"].list.filter {
            $0["date"].text == day && !$0["pending"].flag &&
            $0["kind"].text == "expense" && $0["amountCents"].number > 0
        }
        let grouped = Dictionary(grouping: purchases) { row -> String? in
            if row["hiddenFromCategories"].flag { return nil }
            let key = row["categoryKey"].text.lowercased()
            let parent = catalog[key]?.parent.lowercased() ?? ""
            return parent.isEmpty ? key : parent
        }
        return grouped.map { key, rows in
            guard let key else { return Group(id:"hidden", name:"Hidden purchases", rows:rows) }
            let fallback = rows.first?["category"].text ?? ""
            let name = catalog[key]?.name ?? (fallback.isEmpty ? "Uncategorized" : fallback)
            return Group(id:"category:" + key, name:name, rows:rows)
        }.sorted { $0.cents == $1.cents ? $0.name < $1.name : $0.cents > $1.cents }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Day", selection:$day) {
                    ForEach(days.indices, id:\.self) { i in
                        let date = days[i]["date"].text
                        Text(Dates.label(date)).tag(date)
                    }
                }.pickerStyle(.menu)
                let items = groups
                let total = days.first { $0["date"].text == day }?["amountCents"].number ?? 0
                LabeledContent("Posted purchases", value:(total / 100).dollars).font(.headline)
                if items.reduce(0, { $0 + $1.cents }) == total {
                    Section("Categories") {
                        ForEach(items) { group in
                            NavigationLink {
                                List {
                                    LabeledContent(Dates.label(day), value:(group.cents / 100).dollars).font(.headline)
                                    Section("Posted purchases") {
                                        ForEach(group.rows.indices, id:\.self) { i in
                                            SpendingTransactionRow(value:group.rows[i])
                                        }
                                    }
                                }.navigationTitle(group.name)
                            } label: {
                                HStack {
                                    Image(systemName:group.id == "hidden" ? "eye.slash" : SpendingStyle.icon(group.name))
                                        .foregroundStyle(Theme.positive).frame(width:28)
                                    VStack(alignment:.leading) {
                                        Text(group.name)
                                        Text(group.rows.count == 1 ? "1 purchase" : "\(group.rows.count) purchases")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text((group.cents / 100).dollars).monospacedDigit()
                                }
                            }
                        }
                    }
                } else if let failure {
                    Text(failure)
                } else if detail["start"].text == day {
                    Text("The full breakdown isn’t available. Refresh Spending and try again.")
                } else {
                    ProgressView("Loading purchases…")
                }
            }
            .navigationTitle("Daily spending")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
            .task(id:day) { await loadMissingPurchases() }
        }
    }

    // The overview caps activity at 500 rows, but totals cover the full period.
    @MainActor private func loadMissingPurchases() async {
        detail = .null
        failure = nil
        let selected = day
        let expected = days.first { $0["date"].text == selected }?["amountCents"].number ?? 0
        guard groups.reduce(0, { $0 + $1.cents }) != expected else { return }
        do {
            let query = spendingQuery(period:"custom", start:selected, end:selected, filter:"purchases", account:accountID)
            let result = try await store.json("api/bank/overview" + query)
            guard !Task.isCancelled, day == selected else { return }
            detail = result
        } catch {
            guard !Task.isCancelled, day == selected else { return }
            failure = "Couldn’t load all purchases. Reopen the report to try again."
        }
    }
}

private struct SpendingTransactionRow: View {
    let value: JSONValue
    var showsActivityStatus = false

    var body: some View {
        let amount = value["amountCents"].number
        let sign = amount < 0 ? "+" : showsActivityStatus ? "−" : ""
        let label = value["categoryLabel"].text.isEmpty ? value["category"].text : value["categoryLabel"].text
        let status = value["pending"].flag ? " · Pending" : showsActivityStatus ? " · Posted" : ""
        HStack(alignment: .top, spacing: SparedayLayout.gap) {
            Image(systemName:value["kind"].text == "transfer" ? "arrow.left.arrow.right" : SpendingStyle.icon(label)).font(.subheadline).foregroundStyle(Theme.positive).frame(width:34,height:34).background(Theme.positive.opacity(0.1),in:Circle())
                .accessibilityHidden(true)
            SparedayValueRow {
                VStack(alignment: .leading, spacing: SparedayLayout.tight) {
                    Text(value["merchant"].text).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    Text(Dates.label(value["date"].text)+" · "+label+status).font(.caption).foregroundStyle(.secondary)
                    if !value["suggestedLabel"].text.isEmpty {
                        Label("Suggested · " + value["suggestedLabel"].text,systemImage:"wand.and.stars")
                            .font(.caption).foregroundStyle(.tint)
                    }
                    if value["hiddenFromCategories"].flag {
                        Label("Hidden from Where it went",systemImage:"eye.slash").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } value: {
                Text(sign+(abs(amount)/100).dollars).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(amount < 0 ? Theme.positive : .primary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
    }
}
#if os(macOS)
@Observable final class MacSpendingActivity {
    static let windowID = "spending-activity"

    struct Request {
        let drill: SpendingDrill
        let accountId: String
        let start: String
        let end: String
    }

    var request: Request?
    var editRevision = 0
}

struct MacSpendingActivityWindow: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismissWindow) private var dismissWindow
    let activity: MacSpendingActivity

    private var visibleRequest: MacSpendingActivity.Request? {
        guard store.signedIn, !store.demo, store.snapshot?.viewOnly == false else { return nil }
        return activity.request
    }

    var body: some View {
        Group {
            if let request = visibleRequest {
                SpendingActivityView(request:request.drill,accountId:request.accountId,start:request.start,end:request.end) {
                    activity.editRevision += 1
                }
                .id(request.drill.id)
            } else {
                Color.clear
            }
        }
        .frame(minWidth:420,minHeight:360)
        .onChange(of:visibleRequest?.drill.id,initial:true) { _, id in
            if id == nil { dismissWindow(id:MacSpendingActivity.windowID) }
        }
        .onDisappear { activity.request = nil }
    }
}
#endif

private struct SpendingActivityView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let request: SpendingDrill
    let accountId: String
    let start: String
    let end: String
    var onSave: () -> Void = {}
    @State private var data: JSONValue = .null
    @State private var search = ""
    @State private var filter = "all"
    @State private var loading = false
    @State private var error: String?
    @State private var selected: SourceSelection?
    @State private var selectedRow: String?
    @State private var generation = 0
    private var taskKey: String { search+"|"+filter }
    private var rows: [JSONValue] { data["transactions"].list }
    var body: some View {
        NavigationStack {
            #if os(macOS)
            GeometryReader { area in
                let compact = area.size.width < 860
                let row = rows.first { $0["id"].text == selectedRow }
                HSplitView {
                    if !compact || row == nil {
                        macActivityList
                            .frame(minWidth: compact ? 0 : 450, maxWidth: .infinity)
                    }
                    if let row {
                        VStack(alignment: .leading, spacing: 0) {
                            if compact {
                                Button("Back to activity", systemImage: "chevron.left") { selectedRow = nil }
                                    .buttonStyle(.borderless)
                                    .padding(12)
                            }
                            SpendingTransactionEditor(value:row,data:data,start:start,end:end,inline:true) { _ in
                                onSave()
                                await load()
                            }
                            .id(row["id"].text)
                        }
                        .frame(minWidth: compact ? 0 : 360, idealWidth: 390,
                               maxWidth: compact ? .infinity : 510, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(AppBackground())
            .navigationTitle(request.title)
            .task(id:taskKey) { await load() }
            #else
            List {
                Section {
                    Text(SpendingFunding.rangeLabel(start,end)).font(.caption).foregroundStyle(.secondary)
                    if request.filter == "all" && request.category.isEmpty && request.merchant.isEmpty {
                        activityFilter
                    }
                    Text("\(Int(data["matchingTransactionCount"].number)) matching items").font(.caption).foregroundStyle(.secondary)
                    Text("Tap a transaction or swipe left to change its category.").font(.caption).foregroundStyle(.secondary)
                    if data["matchingTransactionCount"].number > 500 { Text("Showing the latest 500 matches. Narrow the search or date range to see others.").font(.caption) }
                }
                if loading { ProgressView() }
                if let error { Text(error).foregroundStyle(Theme.coral) }
                if !loading && rows.isEmpty { ContentUnavailableView("No matching activity",systemImage:"magnifyingglass",description:Text("Try another search or period.")) }
                ForEach(rows.indices,id:\.self) { i in
                    Button { selected = SourceSelection(value:rows[i]) } label: { SpendingTransactionRow(value:rows[i],showsActivityStatus:request.filter == "posted") }.buttonStyle(.plain)
                        .accessibilityHint("Opens transaction details and category editing")
                        .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                            Button("Change category",systemImage:"tag") { selected = SourceSelection(value:rows[i]) }.tint(.teal)
                        }
                }
            }
            .navigationTitle(request.title).billsTitleStyle()
            .searchable(text:$search,prompt:"Search this activity")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
            .task(id:taskKey) { await load() }
            .sheet(item:$selected) { SpendingTransactionEditor(value:$0.value,data:data,start:start,end:end) { _ in await load() } }
            #endif
        }
    }
    #if os(macOS)
    private var macActivityList: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search this activity", text: $search)
                        .sparedayEntryField()
                    if !search.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack { activityRange; Spacer(); activityControls }
                    VStack(alignment: .leading, spacing: 6) { activityRange; activityControls }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .padding(12)
            if let error {
                Text(error).foregroundStyle(Theme.coral).padding([.horizontal,.bottom],12)
            }
            activityLedger
            if data["matchingTransactionCount"].number > 500 {
                Text("Showing the latest 500 matches. Narrow the search or dates for more.")
                    .font(.caption).padding(12)
            }
        }
    }

    private var activityRange: some View {
        Text(SpendingFunding.rangeLabel(start,end))
    }

    private var activityControls: some View {
        HStack {
            if loading { ProgressView().controlSize(.small).accessibilityLabel("Loading transactions") }
            Text("\(Int(data["matchingTransactionCount"].number)) items")
            if request.filter == "all" && request.category.isEmpty && request.merchant.isEmpty {
                activityFilter
            }
        }
    }

    private var activityLedger: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(rows.map { ActivityTransaction(value: $0) }) { transaction in
                    Button {
                        selectedRow = transaction.id
                    } label: {
                        HStack(spacing: 10) {
                            SpendingTransactionRow(value: transaction.value, showsActivityStatus: true)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(MacLedgerRowStyle(selected: selectedRow == transaction.id))
                    .accessibilityHint("Opens transaction details and category editing")
                }
            }.padding(.horizontal, 12).padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if !loading, error == nil, data != .null, rows.isEmpty {
                ContentUnavailableView("No matching activity", systemImage: "magnifyingglass",
                                       description: Text("Try a different search or filter."))
            }
        }
    }

    private struct ActivityTransaction: Identifiable {
        let value: JSONValue
        var id: String { value["id"].text }
    }
    #endif

    private var activityFilter: some View {
        Picker("Activity",selection:$filter) {
            Text("All").tag("all")
            Text("Purchases").tag("purchases")
            Text("Pending").tag("pending")
            Text("Income").tag("income")
            Text("Transfers").tag("transfers")
            Text("Credits & refunds").tag("credits")
            Text("Hidden from Where it went").tag("hidden")
        }.pickerStyle(.menu)
    }
    @MainActor private func load() async {
        generation += 1; let version = generation; loading = true
        defer { if version == generation { loading = false } }
        do {
            try await Task.sleep(for:.milliseconds(180)); try Task.checkCancellation()
            let result = try await store.json("api/bank/overview"+spendingQuery(period:"custom",start:start,end:end,filter:request.filter == "all" ? filter : request.filter,category:request.category,merchant:request.merchant,search:search,account:accountId))
            guard version == generation, !Task.isCancelled else { return }; data = result; error = nil
        } catch is CancellationError { }
        catch { if version == generation, let failure = RequestFeedback.refresh(error) { self.error = failure } }
    }
}
struct SpendingTransactionEditor: View {
    private enum CategoryChoice: Hashable {
        case automatic
        case named(String)
        case custom
    }

    private struct Draft: Equatable {
        var choice: CategoryChoice
        var customName = ""
        var always = false
        var kind: String
        var hiddenFromCategories: Bool

        init(value: JSONValue) {
            let category = value["categoryKey"].text.isEmpty ? value["category"].text : value["categoryKey"].text
            choice = value["categoryIsManual"] == .bool(false) || category.isEmpty ? .automatic : .named(category)
            kind = value["kind"].text
            hiddenFromCategories = value["hiddenFromCategories"].flag
        }

        var category: String {
            switch choice {
            case .automatic: return ""
            case .named(let name): return name
            case .custom: return customName.trimmingCharacters(in:.whitespacesAndNewlines)
            }
        }

        var valid: Bool { choice != .custom || (!category.isEmpty && category.count <= 80) }
    }

    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let value: JSONValue
    let data: JSONValue
    let start: String
    let end: String
    let onSave: (JSONValue) async -> Void
    let inline: Bool
    @State private var draft: Draft

    @State private var choosingCategory = false
    @State private var categoryQuery = ""

    private var savedDraft: Draft { Draft(value:value) }
    private var amount: Double { value["amountCents"].number }
    private var categories: [String] {
        let tree = data["categoryTree"].list
        if !tree.isEmpty {
            return tree.map { $0["key"].text }.filter { amount < 0 || !["Income","Delivery income"].contains($0) }
        }
        var names: Set<String> = ["Fuel","Groceries","Dining","Coffee","Shopping","Household","Home","Personal care","Transportation","Entertainment","Travel","Health","Gifts","Kids & activities","Bills & utilities","Uncategorized"]
        if amount < 0 { names.formUnion(["Income","Delivery income"]) }
        names.formUnion(data["categories"].list.map { $0["name"].text })
        names.formUnion(data["categoryChoices"].list.map(\.text))
        names.insert(value["category"].text)
        names.remove("")
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
    private var matchingCategories: [String] {
        categories.filter { query.isEmpty || categoryLabel($0,in:data).localizedCaseInsensitiveContains(query) }
    }
    private var canCreateCategory: Bool {
        !query.isEmpty && !data["categoryTree"].list.contains(where: {
            $0["name"].text.localizedCaseInsensitiveCompare(query) == .orderedSame
        }) && !data["retiredCategoryKeys"].list.contains(where: {
            $0.text.caseInsensitiveCompare(query) == .orderedSame
        }) && !categories.contains {
            $0.localizedCaseInsensitiveCompare(query) == .orderedSame ||
            categoryLabel($0,in:data).localizedCaseInsensitiveCompare(query) == .orderedSame
        }
    }
    private var automaticLabel: String {
        let current = value["categoryLabel"].text.isEmpty ? categoryLabel(value["category"].text,in:data) : value["categoryLabel"].text
        return savedDraft.choice == .automatic && !current.isEmpty ? "Automatic (\(current))" : "Automatic"
    }

    init(value: JSONValue,data: JSONValue,start: String,end: String,inline: Bool = false,onSave: @escaping (JSONValue) async -> Void) {
        self.inline = inline
        self.value = value
        self.data = data
        self.start = start
        self.end = end
        self.onSave = onSave
        _draft = State(initialValue:Draft(value:value))
    }

    var body: some View {
        if inline {
            editorForm.formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .saveCancelEditor(disabled:!draft.valid || draft == savedDraft,inline:true,cancel:{ draft = savedDraft },save:save)
        } else {
            NavigationStack {
                editorForm
                    .navigationTitle("Edit transaction")
                    .billsTitleStyle()
                    .saveCancelEditor(disabled:!draft.valid || draft == savedDraft,save:save)
            }
            .billsSheetSize()
        }
    }

    private var editorForm: some View {
        Form {
            Section {
                VStack(alignment:.leading,spacing:6) {
                    Text(value["merchant"].text).font(.headline)
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            postedDate
                            Spacer(minLength: 8)
                            transactionAmount
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            postedDate
                            transactionAmount
                        }
                    }.font(.subheadline)
                    if value["pending"].flag { Label("Pending",systemImage:"clock").font(.caption) }
                    let description = value["description"].text
                    if !description.isEmpty && description.caseInsensitiveCompare(value["merchant"].text) != .orderedSame {
                        Text(description).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: SparedayLayout.tight) {
                    Text("Category").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
                    Button {
                        categoryQuery = ""
                        choosingCategory = true
                    } label: {
                        HStack(spacing: SparedayLayout.compact) {
                            Text(draft.choice == .automatic ? automaticLabel : categoryLabel(draft.category,in:data))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Category: \(draft.choice == .automatic ? automaticLabel : categoryLabel(draft.category,in:data))")
                    .accessibilityHint("Opens the category picker")
                    .popover(isPresented:$choosingCategory) {
                        categoryPicker
                            .frame(idealWidth:360,idealHeight:460)
                        #if os(macOS)
                        .sparedayPopoverSurface()
                        #endif
                    }
                }
                merchantLearning
                Picker("Count as",selection:$draft.kind) {
                    if amount >= 0 { Text("Spending").tag("expense") }
                    Text("Transfer").tag("transfer")
                    if amount < 0 { Text("Income").tag("income") }
                    if amount <= 0 { Text("Credit / refund").tag("credit") }
                }.pickerStyle(.menu)
            }
            Section {
                Toggle("Hide from Where it went",isOn:$draft.hiddenFromCategories)
            } footer: {
                Text("Only this transaction is excluded from the category breakdown. It stays in activity and spending totals.")
            }
        }
        .onChange(of:draft.kind) { _, kind in if kind != "expense" { draft.always = false } }
        .onChange(of:savedDraft) { previous, current in
            // Refresh the form after saving, without replacing an unrelated draft mid-edit.
            if draft == previous || (draft.category == current.category && draft.kind == current.kind && draft.hiddenFromCategories == current.hiddenFromCategories) { draft = current }
        }
    }

    private var canAlways: Bool {
        guard value["canSetRule"].flag, draft.kind == "expense", case .named(let key) = draft.choice else { return false }
        return isRuleCategory(key)
    }

    @ViewBuilder private var merchantLearning: some View {
        if value["canSetRule"].flag && draft.kind == "expense" {
            if draft.choice == .automatic {
                let suggestion = value["suggestedCategory"].text
                if !suggestion.isEmpty {
                    Button {
                        choose(.named(suggestion))
                    } label: {
                        Label("Use " + categoryLabel(suggestion,in:data),systemImage:"wand.and.stars")
                    }
                    Text("Suggested from \(Int(value["suggestionCount"].number)) past choices for this merchant.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if !value["categorySource"].text.isEmpty {
                    Text(value["categorySource"].text == "always" ? "Applied your household’s merchant rule." : "Learned from past purchases.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if canAlways {
                Toggle("Always use this category for " + value["merchant"].text,isOn:$draft.always)
                if draft.always {
                    Text("Replaces any existing rule for this merchant on future household purchases.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var postedDate: some View {
        Text(SpendingFunding.postedDate(value["date"].text))
            .foregroundStyle(.secondary)
    }

    private var transactionAmount: some View {
        Text((amount < 0 ? "+" : "−")+(abs(amount)/100).dollars)
            .fontWeight(.semibold).monospacedDigit()
            .foregroundStyle(amount < 0 ? Theme.positive : .primary)
    }

    private var query: String { categoryQuery.trimmingCharacters(in:.whitespacesAndNewlines) }

    private var categoryPicker: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section { categoryOption(automaticLabel, choice:.automatic) }
                    Section { categoryRoots }
                } else {
                    ForEach(matchingCategories,id:\.self) { key in
                        categoryOption(categoryLabel(key,in:data),choice:.named(key))
                    }
                    if canCreateCategory {
                        Button {
                            draft.customName = query
                            choose(.custom)
                        } label: {
                            Label("Create “\(query)”",systemImage:"plus.circle")
                        }.disabled(query.count > 80)
                        if query.count > 80 { Text("Use 80 characters or fewer.").font(.caption) }
                    } else if matchingCategories.isEmpty {
                        Text("No matching categories").foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text:$categoryQuery,prompt:"Find or create a category")
            .navigationTitle("Choose a category").billsTitleStyle()
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("Done") { choosingCategory = false }
                }
            }
        }
    }

    @ViewBuilder private var categoryRoots: some View {
        let tree = data["categoryTree"].list.map(SpendingCategory.init)
        let allowed = Set(categories)
        let children = Dictionary(grouping:tree.filter { !$0.parent.isEmpty && allowed.contains($0.id) },by: \.parent)
        if tree.isEmpty {
            ForEach(categories,id:\.self) { key in
                categoryOption(key,choice:.named(key))
            }
        } else {
            ForEach(tree.filter { $0.parent.isEmpty }) { root in
                if let options = children[root.id] {
                    categoryBranch(root,options:options,selectable:allowed.contains(root.id))
                } else if allowed.contains(root.id) {
                    categoryOption(root.name,choice:.named(root.id))
                }
            }
        }
    }

    private func categoryBranch(_ root: SpendingCategory, options: [SpendingCategory], selectable: Bool) -> some View {
        let selected = options.first { draft.choice == .named($0.id) }
        return NavigationLink {
            List {
                if selectable {
                    Section { categoryOption("Use \(root.name)",choice:.named(root.id)) }
                }
                Section("Subcategories") {
                    ForEach(options) { child in
                        categoryOption(child.name,choice:.named(child.id))
                    }
                }
            }.navigationTitle(root.name).billsTitleStyle()
        } label: {
            HStack {
                Image(systemName:SpendingStyle.icon(root.name))
                    .foregroundStyle(.tint).frame(width:24).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    Text(root.name).foregroundStyle(.primary)
                    if let selected {
                        Text(selected.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected != nil || draft.choice == .named(root.id) {
                    Image(systemName:"checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                }
            }.frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityHint("Shows subcategories")
    }

    private func categoryOption(_ name: String, choice: CategoryChoice) -> some View {
        let icon: String
        if case .named(let key) = choice {
            icon = SpendingStyle.icon(categoryLabel(key,in:data))
        } else {
            icon = "wand.and.stars"
        }
        return Button { choose(choice) } label: {
            HStack {
                Image(systemName:icon)
                    .foregroundStyle(.tint).frame(width:24).accessibilityHidden(true)
                Text(name).foregroundStyle(.primary).multilineTextAlignment(.leading)
                Spacer(minLength: SparedayLayout.compact)
                if draft.choice == choice {
                    Image(systemName:"checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                }
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(draft.choice == choice ? .isSelected : [])
    }

    private func choose(_ choice: CategoryChoice) {
        draft.always = false
        draft.choice = choice
        categorizeIncome()
        choosingCategory = false
    }

    private func categorizeIncome() {
        if amount < 0 && ["income","delivery income"].contains(draft.category.lowercased()) {
            draft.kind = "income"
        }
    }

    @MainActor private func save() async throws {
        var body: [String:Any] = [
            "id":value["id"].text,"revision":data["revision"].number,
            "accountId":data["selectedAccountId"].text,"start":start,"end":end,
            "hiddenFromCategories":draft.hiddenFromCategories
        ]
        if draft.always && canAlways { body["alwaysCategorize"] = true }
        if draft.always || draft.choice != savedDraft.choice || draft.category != savedDraft.category || draft.kind != savedDraft.kind {
            body["category"] = draft.category
            body["kind"] = draft.kind
        }
        let next = try await store.json("api/bank/transaction",body:body)
        draft.always = false
        await onSave(next)
        if !inline { dismiss() }
    }
}

private struct TodayReviewLabel: View {
    let icon: String
    let title: String
    let detail: String
    var actionable = true

    var body: some View {
        HStack(spacing:12) {
            Image(systemName:icon).foregroundStyle(.tint).frame(width:24)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength:4)
            if actionable { Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary) }
        }.frame(minHeight:44).contentShape(Rectangle())
        .accessibilityElement(children:.combine)
    }
}

private struct ActivityCheck: View {
    let data: JSONValue
    var body: some View {
        let account = data["accounts"].list.first { $0["id"] == data["selectedAccountId"] }
        let connection = data["connections"].list.first { $0["id"].text == account?["connectionId"].text }
        let stamp = Dates.timestamp(connection?["lastSyncedAt"].text ?? "")
        let connected = connection?["status"].text == "connected"
        return TimelineView(.periodic(from:.now,by:60)) { context in
            let stale = !connected || stamp.map { context.date.timeIntervalSince($0) >= 900 } ?? true
            VStack(alignment:.leading,spacing:3) {
                if let stamp {
                    Text("Last activity check · " + stamp.formatted(date:.abbreviated,time:.shortened))
                }
                if stale {
                    Label("Activity may be out of date",systemImage:"clock.badge.exclamationmark")
                        .foregroundStyle(Theme.coral)
                } else if data["transactions"].list.first?["date"].text != Dates.today {
                    Text("No activity received for today yet.")
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TodayReviews: View {
    @EnvironmentObject private var store: BillsStore
    let data: JSONValue
    let syncActivity: () -> Void
    let retry: () -> Void
    @State private var labeling = false

    private var linked: Bool {
        data["accounts"].list.contains { $0["authorized"].flag && $0["id"] == data["selectedAccountId"] && $0["mask"].text != "6189" }
    }
    private var count: Int { Int(data["requiredReviews"].number) }

    var body: some View {
        Panel {
            Text("To review").font(.headline)
            if data == .null {
                Button("Retry loading reviews",action:retry)
            } else {
                if linked && data["requiredReviews"] != .null && count > 0 {
                    Button { labeling = true } label: {
                        TodayReviewLabel(icon:"tag",title:"Review spending labels",
                                         detail:count == 1 ? "1 transaction left" : "\(count) transactions left")
                    }.buttonStyle(.plain)
                } else {
                    let ready = linked && data["requiredReviews"] != .null
                    TodayReviewLabel(icon:ready ? "checkmark.circle.fill" : "tag",title:"Spending labels",
                                     detail:ready ? "No reviews in synced activity" : "Check your account in Spending",actionable:false)
                }
                if linked {
                    HStack {
                        ActivityCheck(data:data)
                        Spacer()
                        Button(action:syncActivity) {
                            Image(systemName:"arrow.clockwise").frame(width:44,height:44)
                        }.accessibilityLabel("Refresh spending activity").disabled(store.spendingSyncInProgress)
                    }
                }
                Divider()
                MorningBalanceFlag(data:data,busy:false,onToday:true,onClose:retry)
            }
        }
        .sheet(isPresented:$labeling,onDismiss:retry) {
            SpendingReview(data:data).billsSheetSize()
        }
    }
}

struct MorningBalanceFlag: View {
    @EnvironmentObject private var store: BillsStore
    let data: JSONValue
    let busy: Bool
    var onToday = false
    var onClose: (() -> Void)? = nil
    @State private var dismissed = ""
    @State private var processing = false
    @State private var failure: String?

    private struct Proposal: Equatable, Identifiable {
        var id: String { checked }
        var live = false
        var paid: JSONValue = .null
        var unseen: Int { Int(paid["unseenToday"].number) }
        let accountID: String
        let checked: String
        let date: String
        let expected: Int
        let target: Int
        let ending: Double
        var delta: Double { Double(target - expected) / 100 }
        var time: String {
            guard let stamp = Dates.timestamp(checked) else { return "" }
            let formatter = DateFormatter()
            formatter.timeZone = Dates.timeZone
            formatter.dateFormat = "h:mm a"
            return formatter.string(from:stamp) + " ET"
        }
    }

    private func proposal(_ source: JSONValue, live: Bool = false) -> Proposal? {
        let accounts = source["accounts"].list.filter { $0["authorized"].flag && $0["mask"].text == "6189" }
        guard store.signedIn, !store.demo, store.snapshot?.viewOnly == false,
              accounts.count == 1, let account = accounts.first,
              account["manualCents"] == .null, account["balanceError"].text.isEmpty,
              let connection = source["connections"].list.first(where: { $0["id"] == account["connectionId"] }),
              ["connected","awaiting_sync"].contains(connection["status"].text) else { return nil }
        let check = account["openingCheck"]
        let date = Dates.today
        if live {
            guard let day = store.snapshot?.days.first(where:{ $0.date == date }),
                  let at = Dates.timestamp(account["verifiedAt"].text), Dates.iso(at) == date,
                  abs(at.timeIntervalSinceNow) < 300, account["availableCents"] != .null else { return nil }
            let cleared = day.items.filter { $0.completed || $0.isReconciliation }
            let expected = cleared.reduce(Int((day.beginning * 100).rounded())) { $0 + Int(($1.amount * 100).rounded()) }
            let check = source["paidCheck"]
            guard check != .null, Int(check["revision"].number) == store.snapshot?.revision else { return nil }
            return Proposal(live:true,paid:check,accountID:account["id"].text,checked:account["verifiedAt"].text,
                            date:date,expected:expected,target:Int(account["availableCents"].number),ending:day.ending)
        }
        guard check["day"].text == date, check["connectionId"] == account["connectionId"],
              !check["rejected"].flag, check["checked"].text != dismissed,
              let stamp = Dates.timestamp(check["checked"].text), Dates.iso(stamp) == date,
              check["cents"] != .null, abs(check["cents"].number) <= 100_000_000,
              let day = store.snapshot?.days.first(where: { $0.date == date }) else { return nil }
        let expected = Int((day.beginning * 100).rounded())
        let target = Int(check["cents"].number)
        guard day.openingReviewed != true, target != expected else { return nil }
        return Proposal(accountID:account["id"].text, checked:check["checked"].text,
                        date:date, expected:expected, target:target, ending:day.ending)
    }

    @State private var matching = false
    @State private var queue: JSONValue = .null
    @State private var matchError: String?

    @MainActor private func loadMatches(_ account: String, row: JSONValue? = nil, item: Any = NSNull(), action: String? = nil) async throws {
        var body: [String:Any] = ["accountId":account]
        if let row {
            body["transactionID"] = row["id"].text
            body["itemID"] = item
            if action == "resize", let id = item as? String,
               let bill = row["alternatives"].list.first(where: { $0["id"].text == id }) {
                body["plannedCents"] = Int(bill["cents"].number)
                body["actualCents"] = Int(row["cents"].number)
            }
            if let action { body["action"] = action }
            body["revision"] = Int(queue["revision"].number)
            body["calendarRevision"] = Int(queue["calendarRevision"].number)
        }
        queue = try await store.json("api/bank/bill-matches",body:body)
        if action != nil || row == nil { await store.refresh() }
        matchError = nil
    }

    private func choose(_ row: JSONValue, item: Any = NSNull(), action: String? = nil) {
        guard !processing else { return }
        processing = true
        Task { @MainActor in
            defer { processing = false }
            do { try await loadMatches(matchAccount,row:row,item:item,action:action) }
            catch { matchError = RequestFeedback.message(error) }
        }
    }

    @State private var matchAccount = ""

    private struct AmountMatch {
        let row: JSONValue
        let bill: JSONValue
    }
    @State private var amountMatch: AmountMatch?

    private func amountSummary(_ selection: AmountMatch) -> String {
        let planned = abs(Int(selection.bill["cents"].number))
        let actual = abs(Int(selection.row["cents"].number))
        let difference = money(abs(actual - planned)) + (actual > planned ? " higher" : " lower")
        let title = selection.bill["name"].text + " · " + Dates.label(selection.bill["date"].text)
        let bank = selection.row["name"].text + " · " + Dates.label(selection.row["date"].text)
        return title + " was scheduled for " + money(planned) + ". " + bank + " posted for " + money(actual) + " (" + difference + "). Only this payment will change. Unmatching later keeps the updated amount."
    }

    @ViewBuilder private func differentAmounts(_ row: JSONValue) -> some View {
        let bills = row["alternatives"].list
        if !bills.isEmpty {
            DisclosureGroup("Match a different amount") {
                ForEach(bills.indices,id:\.self) { index in
                    let bill = bills[index]
                    Button {
                        amountMatch = AmountMatch(row:row,bill:bill)
                    } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(bill["name"].text)
                            Text(Dates.label(bill["date"].text) + " · " + money(abs(Int(bill["cents"].number))))
                                .font(.subheadline).monospacedDigit()
                        }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    }
                }
            }
        }
    }

    private func transactionRow(_ row: JSONValue) -> some View {
        let match = row["match"]
        let choices = row["choices"].list
        return VStack(alignment:.leading,spacing:6) {
            Text(row["name"].text).font(.headline)
            Text(Dates.label(row["date"].text) + " · " + money(Int(row["cents"].number))).monospacedDigit()
            if match != .null || row["skipped"].flag {
                if match != .null {
                    Text(match["name"].text + " · " + Dates.label(match["date"].text)).foregroundStyle(.secondary)
                }
                Button(match == .null ? "Restore" : "Unmatch") { choose(row,item:"") }
            } else {
                if choices.isEmpty {
                    Text("No exact amount within 7 days.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(choices.indices,id:\.self) { index in
                        let option = choices[index]
                        Button("Match " + option["name"].text + " · " + Dates.label(option["date"].text)) {
                            choose(row,item:option["id"].text)
                        }.frame(minHeight:44)
                    }
                }
                differentAmounts(row)
                Button(row["cents"].number < 0 ? "Include in Other charges" : row["platform"].text.isEmpty ? "Include in Other income" : "Include in Delivery income") { proposed = row }.frame(minHeight:44)
                Button("Ignore") { choose(row) }.frame(minHeight:44)
            }
        }.buttonStyle(.borderless)
    }

    @State private var impact = false
    @State private var proposed: JSONValue?
    private var forecastHeader: some View {
        let added = queue["added"].list
        let delivery = added.filter { $0["name"].text.hasPrefix("Delivery income ·") }.reduce(0) { $0 + Int($1["cents"].number) }
        return VStack(alignment:.leading,spacing:10) {
            Picker("View",selection:$impact) {
                Text("Transactions").tag(false)
                Text("Calendar impact").tag(true)
            }.pickerStyle(.segmented)
            if let today = queue["forecast"].list.first {
                VStack(alignment:.leading,spacing:8) {
                    Text("Projected ending balance · " + Dates.label(today["date"].text)).font(.subheadline)
                    Text(money(Int(today["ending"].number))).font(.largeTitle.bold()).monospacedDigit()
                    LabeledContent("Delivery income · 7 days",value:"+" + money(delivery))
                    Divider()
                    LabeledContent("Before adjustments",value:money(Int(today["before"].number)))
                }.padding(16).foregroundStyle(.white).background(Color(red:0.02,green:0.32,blue:0.27),in:RoundedRectangle(cornerRadius:20))
            }
        }
    }

    @ViewBuilder private var adjustmentSections: some View {
        let added = queue["added"].list
        let pending = queue["pending"].list
        if !added.isEmpty {
            Section("Added to calendar · Last 7 days") {
                ForEach(added.indices,id:\.self) { index in
                    let row = added[index]
                    VStack(alignment:.leading,spacing:4) {
                        Text(row["name"].text).font(.headline)
                        LabeledContent(Dates.label(row["date"].text),value:money(Int(row["cents"].number)))
                        Button("Undo") { choose(row,action:"undo") }.buttonStyle(.borderless).frame(minHeight:44)
                    }
                }
            }
        }
        if impact {
            let days = queue["forecast"].list
            Section("Upcoming ending balances") {
                ForEach(days.indices,id:\.self) { index in
                    let day = days[index]
                    VStack(alignment:.leading) {
                        LabeledContent(Dates.label(day["date"].text),value:money(Int(day["ending"].number)))
                        Text("Previously " + money(Int(day["before"].number))).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } else if !pending.isEmpty {
            DisclosureGroup("Pending deposits (\(pending.count))") {
                ForEach(pending.indices,id:\.self) { index in
                    let row = pending[index]
                    LabeledContent(row["name"].text,value:money(Int(row["cents"].number)))
                }
                Text("Waiting to post. No change to your forecast.").font(.footnote)
            }
        }
    }

    private var matchSheet: some View {
        let rows = queue["rows"].list
        let open = rows.filter { $0["match"] == .null && !$0["skipped"].flag }
        let done = rows.filter { $0["match"] != .null || $0["skipped"].flag }
        return NavigationStack {
            List {
                forecastHeader
                if !impact {
                Section("Needs review (\(open.count)) · Bills ••••6189") {
                    if open.isEmpty {
                        Label("All caught up",systemImage:"checkmark.circle")
                    }
                    ForEach(open.indices,id:\.self) { index in transactionRow(open[index]) }
                }
                }
                adjustmentSections
                if !impact && !done.isEmpty {
                    DisclosureGroup("Matched and ignored (\(done.count))") {
                        ForEach(done.indices,id:\.self) { index in transactionRow(done[index]) }
                    }
                }
            }
            .disabled(processing)
            .navigationTitle("Match transactions")
            .confirmationDialog("Update this calendar payment?",isPresented:Binding(get:{ amountMatch != nil },set:{ if !$0 { amountMatch = nil } }),titleVisibility:.visible,presenting:amountMatch) { selection in
                Button("Match and update calendar") {
                    choose(selection.row,item:selection.bill["id"].text,action:"resize")
                }
                Button("Cancel",role:.cancel) {}
            } message: { selection in
                Text(amountSummary(selection))
            }
            .confirmationDialog("Add a one-time calendar adjustment?",isPresented:Binding(get:{ proposed != nil },set:{ if !$0 { proposed = nil } }),presenting:proposed) { row in
                Button("Add " + money(Int(row["cents"].number))) { choose(row,action:"add") }
                Button("Cancel",role:.cancel) {}
            } message: { row in
                Text(row["name"].text + " · " + Dates.label(row["date"].text) + ". Only add this if it isn’t already in the forecast.")
            }
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("Done") { matching = false }.disabled(processing)
                }
            }
            .interactiveDismissDisabled(processing)
            .alert("Couldn’t save match",isPresented:Binding(get:{ matchError != nil },set:{ if !$0 { matchError = nil } })) {
                Button("Close and refresh") { matching = false }
            } message: { Text(matchError ?? "") }
        }
    }

    @MainActor private func reviewBalance() async {
        guard !unavailable else { return }
        processing = true
        defer { processing = false }
        do {
            let matches = data["accounts"].list.filter { $0["authorized"].flag && $0["mask"].text == "6189" }
            guard matches.count == 1, let account = matches.first, account["manualCents"] == .null else {
                failure = "Connect a single bills account and remove temporary balances first."
                return
            }
            let id = account["id"].text
            let date = Dates.today
            await store.refresh()
            _ = try await store.json("api/bank/sync-on-login",body:["role":"bills","manual":true])
            if let stamp = Dates.timestamp(account["verifiedAt"].text), Dates.iso(stamp) == date, abs(stamp.timeIntervalSinceNow) < 60 {
                // Reuse the verified reading during the bank's one-minute cooldown.
            } else {
                _ = try await store.json("api/bank/balance",body:["connectionId":account["connectionId"].text])
            }
            let query = spendingQuery(period:"custom",start:date,end:date,account:id) + "&checkPaid=1"
            let fresh = try await store.json("api/bank/overview"+query)
            guard let p = proposal(fresh,live:true), p.accountID == id, fresh["selectedAccountId"].text == id else {
                failure = "No recent verified available balance. Refresh the bills account and try again."
                return
            }
            start(p,source:fresh)
        } catch { failure = RequestFeedback.message(error) }
    }

    @MainActor private func refreshNow() async {
        guard !unavailable else { return }
        processing = true
        defer { processing = false }
        do {
            let matches = data["accounts"].list.filter { $0["authorized"].flag && $0["mask"].text == "6189" }
            guard matches.count == 1, let account = matches.first else {
                failure = "Connect a single bills account first."
                return
            }
            let id = account["id"].text
            _ = try await store.json("api/bank/sync-on-login",body:["role":"bills","manual":true])
            try await loadMatches(id)
            matchAccount = id
            matching = true
        } catch { failure = RequestFeedback.message(error) }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
        if onToday {
            let linked = data["accounts"].list.filter { $0["authorized"].flag && $0["mask"].text == "6189" }.count == 1
            Button { Task { await refreshNow() } } label: {
                TodayReviewLabel(icon:"arrow.triangle.2.circlepath",title:"Match transactions",
                    detail:linked ? (processing ? "Checking TD…" : "New activity in Bills ••••6189") : "Check your bills account in Spending",
                    actionable:linked)
            }.buttonStyle(.plain).disabled(!linked || unavailable)
        } else {
        if data["accounts"].list.contains(where:{ $0["authorized"].flag && $0["mask"].text == "6189" }) {
            Button { Task { await refreshNow() } } label: {
                Label(processing ? "Updating…" : "Match transactions",systemImage:"arrow.triangle.2.circlepath")
            }.buttonStyle(.bordered).disabled(unavailable)
            Button("Adjust balance") { Task { await reviewBalance() } }
                .font(.footnote).disabled(unavailable)
        }
        TimelineView(.periodic(from:.now, by:60)) { _ in
            if let p = proposal(data) {
                Button {
                    start(p)
                } label: {
                    HStack {
                        Image(systemName:"flag.fill").foregroundStyle(Theme.coral)
                        VStack(alignment:.leading, spacing:4) {
                            Text("Today’s opening balance").font(.subheadline.bold())
                            Text("Available at \(p.time) was \(abs(p.delta).dollars) \(p.delta < 0 ? "lower" : "higher") than expected.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Review").font(.subheadline.bold()).foregroundStyle(.tint)
                    }.padding(12).background(Theme.coral.opacity(0.09), in:RoundedRectangle(cornerRadius:16))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(unavailable)
            }
        }
        }
        }
        .sheet(isPresented:$matching,onDismiss:onClose) { matchSheet.billsSheetSize() }
        .sheet(item:$reviewing,onDismiss:onClose) { p in
            review(p).billsSheetSize()
        }
        .alert("Bills account", isPresented:Binding(get:{ failure != nil }, set:{ if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let cents: Int
        let pending: Bool
        let delivery: Bool
        let matches: [Payment]
    }
    @State private var entries: [Entry] = []
    @State private var selected = Set<String>()
    @State private var moves = [String:String]()
    @State private var other = ""
    @State private var full = false
    @State private var revision = -1

    private func candidates(_ source: JSONValue, _ p: Proposal) -> [Entry] {
        guard source["selectedAccountId"].text == p.accountID else { return [] }
        let days = (store.snapshot?.days ?? []).filter {
            abs(Dates.date($0.date).timeIntervalSince(Dates.date(p.date))) < 7.5 * 86400
        }
        let items = days.flatMap(\.items).filter { !$0.isReconciliation }
        return source["transactions"].list.compactMap { t in
            guard t["date"].text == p.date, !(store.snapshot?.days.first(where:{ $0.date == p.date })?.reconciledIDs ?? []).contains(t["id"].text) else { return nil }
            let cents = -Int(t["amountCents"].number)
            let name = t["merchant"].text
            let delivery = t["categoryKey"].text.lowercased() == "delivery income" ||
                name.range(of:#"(?i)\b(spark driver|walmart spark|roadie|shipt|instacart|uber eats|doordash)\b"#,options:.regularExpression) != nil
            return Entry(id:t["id"].text,name:name,cents:cents,pending:t["pending"].flag,delivery:delivery,
                         matches:items.filter { Int(($0.amount * 100).rounded()) == cents })
        }
    }

    private func start(_ p: Proposal, source: JSONValue? = nil) {
        entries = candidates(source ?? data,p)
        selected = Set(entries.filter { $0.delivery && !$0.pending && $0.cents > 0 && $0.matches.isEmpty && p.target > p.expected }.map(\.id))
        if included.reduce(0,{ $0 + $1.cents }) > p.target - p.expected { selected.removeAll() }
        if p.live { selected.removeAll() }
        moves = [:]
        other = ""
        full = false
        revision = store.snapshot?.revision ?? -1
        reviewing = p
    }

    private var included: [Entry] { entries.filter { selected.contains($0.id) } }
    private var manual: Int? {
        if other.isEmpty { return 0 }
        guard other.range(of:#"^[+-]?[0-9]{1,7}(\.[0-9]{1,2})?$"#,options:.regularExpression) != nil,
              let amount = Double(other) else { return nil }
        return Int((amount * 100).rounded())
    }
    private func money(_ cents: Int) -> String { (Double(cents)/100).dollars }

    private func choice(_ row: Entry, _ p: Proposal) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Toggle(isOn:Binding(get:{ selected.contains(row.id) },set:{ on in
                moves[row.id] = nil
                if on { selected.insert(row.id) } else { selected.remove(row.id) }
            })) {
                Text(row.name)
                Text(money(row.cents) + (row.pending ? " · Pending" : " · Posted")).font(.subheadline)
            }
            .disabled(p.live && (row.pending || p.paid["rows"].list.contains {
                $0["transactionID"].text == row.id && $0["status"].text == "posted"
            }))
            ForEach(row.matches) { item in
                let date = item.date ?? ""
                Text("Possible match · \(item.name) · \(Dates.label(date))").font(.caption)
                if item.incomeSource == true && date > p.date && !item.completed {
                    Button(moves[row.id] == item.id ? "Undo move to today" : "Move this paycheck to today") {
                        selected.remove(row.id)
                        moves[row.id] = moves[row.id] == item.id ? nil : item.id
                    }.buttonStyle(.bordered)
                    .disabled(moves.values.contains(item.id) && moves[row.id] != item.id)
                }
            }
        }
    }

    private func bankStatus(_ row: JSONValue) -> String {
        switch row["status"].text {
        case "posted": return "Likely match · Posted"
        case "pending": return "Likely match · Pending"
        case "possible": return row["pending"].flag ? "Amount only · Pending" : "Amount only · Posted"
        case "ambiguous": return "Multiple possible matches"
        default: return "No withdrawal found"
        }
    }

    private func paidSection(_ p: Proposal) -> some View {
        let rows = p.paid["rows"].list
        let missing = rows.filter { $0["status"].text == "missing" }.count
        let pending = rows.filter { $0["status"].text == "pending" }.count
        let uncertain = rows.filter { ["possible","ambiguous"].contains($0["status"].text) }.count
        return Section("Paid bills · Last 14 days") {
            DisclosureGroup {

            if rows.isEmpty { Text("No completed bills in this period.") }
            ForEach(rows.indices,id:\.self) { index in
                let row = rows[index]
                VStack(alignment:.leading,spacing:4) {
                    LabeledContent(row["name"].text,value:money(Int(row["cents"].number)))
                    Text(Dates.label(row["date"].text) + " · " + bankStatus(row))
                        .font(.subheadline).foregroundStyle(row["status"].text == "posted" ? Theme.positive : Theme.coral)
                    if !row["bankDate"].text.isEmpty {
                        Text(row["merchant"].text + " · " + Dates.label(row["bankDate"].text))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Matches use equal amounts within seven days of the calendar date. Check the merchant before relying on a match. TD activity can arrive late. Paid status stays unchanged.")
                .font(.footnote).foregroundStyle(.secondary)
            } label: {
                VStack(alignment:.leading,spacing:4) {
                    Text("Compare withdrawals").font(.subheadline.bold())
                    Text("\(missing) missing · \(pending) pending · \(uncertain) uncertain")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func review(_ p: Proposal) -> some View {
        let target = full ? p.target : p.expected + included.reduce(0,{ $0 + $1.cents }) + (manual ?? 0)
        let moved = full ? 0 : entries.filter { moves[$0.id] != nil }.reduce(0,{ $0 + $1.cents })
        return NavigationStack {
            Form {
                Section("Bills ••••6189 · " + Dates.label(p.date)) {
                    LabeledContent(p.live ? "Expected now" : "Expected opening",value:money(p.expected))
                    LabeledContent("Available at " + p.time,value:money(p.target))
                    LabeledContent("Difference",value:money(p.target-p.expected))
                    if p.live && p.unseen > 0 {
                        LabeledContent("Today’s paid bills without a debit",value:money(p.unseen))
                        LabeledContent("Difference if still outstanding",value:money(p.target-p.expected-p.unseen))
                        Text("Keep this money reserved. A delayed withdrawal needs no calendar adjustment.").font(.footnote)
                    }
                    if p.live {
                        Text("Expected includes completed items and adjustments. Pending holds can affect TD’s balance.").font(.footnote)
                    } else { Toggle("Use full difference",isOn:$full) }
                }
                if p.live { paidSection(p) }
                if !full {
                    Section(p.live ? "Anything missing from the calendar?" : "Today’s bank activity") {
                        Text(p.live ? "Select only missing posted activity. Leave scheduled or previously counted amounts unchecked." : "Include only amounts missing from the opening. Leave scheduled items off. Moving a paycheck changes its date only. Activity may include later payments or pending holds.").font(.footnote).foregroundStyle(.secondary)
                        if entries.isEmpty { Text("No activity loaded for today.") }
                        ForEach(entries) { row in choice(row,p) }
                        TextField("Other adjustment, e.g. -27.00",text:$other)
                        if manual == nil { Text("Enter a signed amount with up to two decimals.").foregroundStyle(Theme.coral) }
                    }
                } else {
                    Text("Uses the entire morning balance. Selections and moves are ignored. Scheduled items may be counted twice.")
                }
                if p.live && selected.isEmpty && moves.isEmpty && other.isEmpty {
                    Button("Done without changes") { reviewing = nil }
                } else {
                Section("Preview") {
                    LabeledContent(p.live ? "Daytime adjustment" : "Opening adjustment",value:money(target-p.expected))
                    LabeledContent(p.live ? "Updated expected balance" : "New opening",value:money(target)).bold()
                    if moved != 0 { LabeledContent("Paychecks moved in",value:money(moved)) }
                    LabeledContent("Projected ending",value:(p.ending + Double(target-p.expected+moved)/100).dollars)
                    LabeledContent(p.live ? "Bank less updated balance" : "Bank less new opening",value:money(p.target-target))
                    Text(p.live ? "The opening stays unchanged. You can reconcile again today. No money moves." : "This closes today’s review. Later projections change until the next fixed opening. No money moves.").font(.footnote)
                    Button(full ? "Apply full difference" : "Apply selected changes") {
                        Task { await decide(p,accept:true,target:target) }
                    }.buttonStyle(.borderedProminent)
                    .disabled((!full && manual == nil) || (target == p.expected && moved == 0) || abs(target)>100_000_000)
                    if !p.live { Button("Keep opening and dismiss today") { Task { await decide(p,accept:false,target:p.expected) } } }
                }
                }
            }.formStyle(.grouped).navigationTitle(p.live ? "Reconcile bills" : "Review opening")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { reviewing = nil } } }
            .disabled(unavailable)
        }.interactiveDismissDisabled(processing)
    }

    @State private var reviewing: Proposal?
    private var unavailable: Bool { busy || processing || store.saving != nil || store.spendingSyncInProgress }

    @MainActor private func decide(_ p: Proposal, accept: Bool, target: Int) async {
        defer { reviewing = nil }
        guard !unavailable, p.live || proposal(data) == p else {
            failure = "The calendar or bank is updating. Review the latest amounts before choosing."
            return
        }
        processing = true
        defer { processing = false }
        do {
            if accept {
                let query = spendingQuery(period:"custom",start:p.date,end:p.date,account:p.accountID) + (p.live ? "&checkPaid=1" : "")
                let latest = try await store.json("api/bank/overview"+query)
                let current = candidates(latest,p)
                guard proposal(latest,live:p.live) == p, store.snapshot?.revision == revision, !store.spendingSyncInProgress,
                      full || entries.allSatisfy({ row in
                          current.contains { $0.id == row.id && $0.cents == row.cents && $0.pending == row.pending }
                      }) else {
                    failure = "The balance check changed. Refresh the calendar before reviewing it again."
                    return
                }
                let rows: [[String:Any]] = full ? [] : included.map { ["id":$0.id,"name":$0.name,"cents":$0.cents] }
                let moving: [String] = full ? [] : Array(moves.values)
                let extra = full ? p.target-p.expected : (manual ?? 0)
                try await store.mutate(p.live ? "reconcile-now" : "reconcile", values:["date":p.date,"revision":revision,
                    "expectedCents":p.expected,"targetCents":target,"entries":rows,"manual":extra,"moves":moving])
                if !p.live && target == p.expected {
                    _ = try await store.json("api/bank/keep-opening", body:["accountId":p.accountID, "checked":p.checked])
                }
            } else {
                _ = try await store.json("api/bank/keep-opening", body:["accountId":p.accountID, "checked":p.checked])
            }
            dismissed = p.live ? data["accounts"].list.first(where:{ $0["id"].text == p.accountID })?["openingCheck"]["checked"].text ?? "" : p.checked
        } catch {
            await store.refresh()
            failure = "Couldn’t confirm your choice. Refresh the calendar and review today’s balances."
        }
    }
}

#if os(iOS)
struct BillsCalendarAccountCard: View {
    @EnvironmentObject private var store: BillsStore
    let refreshRevision: Int
    @State private var bankData: JSONValue = .null
    @State private var bankError: String?
    @State private var loadingBank = false
    @State private var reloadPending = false
    @State private var showHistory = false
    @State private var editingManual = false
    @State private var manualInput = ""

    private var canViewBillsAccount: Bool {
        store.signedIn && !store.demo && store.snapshot?.viewOnly == false
    }

    private var billsAccount: JSONValue {
        let matches = bankData["accounts"].list.filter { $0["mask"].text == "6189" && $0["authorized"].flag }
        return matches.count == 1 ? matches[0] : .null
    }
    private var bankConnection: JSONValue {
        bankData["connections"].list.first { $0["id"] == billsAccount["connectionId"] } ?? .null
    }

    var body: some View {
        Panel {
            HStack {
                Text("Bills account ••••6189").font(.headline)
                Spacer()
                if loadingBank { ProgressView().controlSize(.small) }
                if ["connected","awaiting_sync","refresh_failed"].contains(bankConnection["status"].text) {
                    Button {
                        Task { await loadBank(sync:true) }
                    } label: {
                        Label("Refresh bills balance",systemImage:"arrow.clockwise").labelStyle(.iconOnly)
                    }.buttonStyle(.borderless).disabled(loadingBank || store.spendingSyncInProgress)
                }
            }
            if billsAccount != .null {
                let current = billsAccount["currentCents"]
                let available = billsAccount["availableCents"]
                if billsAccount["manualCents"] != .null {
                    Text((billsAccount["manualCents"].number / 100).dollars).font(.title3.bold()).monospacedDigit()
                    if let date = Dates.timestamp(billsAccount["manualAt"].text) {
                        Label("Manual balance · \(date.formatted(date:.abbreviated,time:.shortened))",systemImage:"pencil").font(.caption).foregroundStyle(.blue)
                    }
                } else if available != .null {
                    Text((available.number / 100).dollars)
                        .font(.title3.bold()).monospacedDigit()
                    Text("Available balance").font(.caption).foregroundStyle(.secondary)
                    if current != .null {
                        Text("Posted balance · \((current.number / 100).dollars)")
                            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                } else if current != .null {
                    Text((current.number / 100).dollars)
                        .font(.title3.bold()).monospacedDigit()
                    Text("Posted balance · Available amount not reported")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Balance unavailable").font(.caption).foregroundStyle(.secondary)
                }
                BalanceStatus(account:billsAccount,connection:bankConnection)
                MorningBalanceFlag(data:bankData, busy:loadingBank || bankError != nil)
                if bankConnection["status"].text == "reconnect_required" {
                    if store.sharedMember {
                        Text("Your partner manages this bank connection.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button("Reconnect bank",systemImage:"link") { Task { await reconnect() } }
                            .disabled(loadingBank || store.spendingSyncInProgress)
                    }
                }
                if billsAccount["manualCents"] != .null {
                    Button("Remove manual balance") { Task { await saveManual(nil) } }.disabled(loadingBank)
                } else {
                    Button("Enter temporary balance") { manualInput = ""; editingManual = true }.disabled(loadingBank)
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
                Button("View account history") { showHistory = true }
            } else if !loadingBank && bankError == nil {
                Text("Connect account ••••6189 in Spending to see its balance and activity.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let bankError { Text(bankError).font(.caption).foregroundStyle(.secondary) }
        }
        .alert("Temporary bills balance",isPresented:$editingManual) {
            TextField("0.00",text:$manualInput).keyboardType(.numbersAndPunctuation)
            Button("Cancel",role:.cancel) {}
            Button("Save") {
                let value = manualInput.trimmingCharacters(in:.whitespacesAndNewlines)
                guard value.range(of:#"^-?[0-9]{1,9}(\.[0-9]{1,2})?$"#,options:.regularExpression) != nil,
                      let amount = Double(value) else { bankError = "Enter dollars and cents, for example 1234.56."; return }
                Task { await saveManual(Int((amount * 100).rounded())) }
            }
        } message: {
            Text("Shown here until the next successful Plaid balance check. Your calendar forecast stays unchanged.")
        }
        .task { await loadBank() }
        .onChange(of:store.spendingSyncInProgress) { _, syncing in
            if !syncing { Task { await loadBank() } }
        }
        .onChange(of:store.bankLinkRevision) { _, _ in
            Task { await loadBank() }
        }
        .onChange(of:refreshRevision) { Task { await loadBank() } }
        .sheet(isPresented:$showHistory,onDismiss:{ Task { await loadBank() } }) {
            SpendingActivityView(
                request:SpendingDrill(title:"Bills account ••••6189"),
                accountId:billsAccount["id"].text,
                start:bankData["start"].text,
                end:bankData["end"].text
            ).billsSheetSize()
        }
    }

    @MainActor private func reconnect() async {
        guard canViewBillsAccount, !loadingBank else { return }
        loadingBank = true
        defer { loadingBank = false }
        do {
            let opened = try await openBankLink(store,id:bankConnection["id"].text)
            bankError = opened ? "Finish in your browser, then return to Spending." : "Could not open the bank link."
        } catch { bankError = RequestFeedback.refresh(error) }
    }

    @MainActor private func saveManual(_ cents: Int?) async {
        guard canViewBillsAccount, !loadingBank else { return }
        loadingBank = true
        var body: [String:Any] = ["accountId":billsAccount["id"].text,"revision":bankData["revision"].number,"cents":NSNull()]
        if let cents { body["cents"] = cents }
        do {
            _ = try await store.json("api/bank/manual-balance",body:body)
            loadingBank = false
            await loadBank()
        } catch { loadingBank = false; bankError = RequestFeedback.message(error) }
    }

    @MainActor private func loadBank(sync: Bool = false) async {
        guard canViewBillsAccount else { return }
        if loadingBank { reloadPending = true; return }
        loadingBank = true
        bankError = nil
        defer {
            loadingBank = false
            if reloadPending {
                reloadPending = false
                Task { await loadBank() }
            }
        }
        do {
            if sync, bankConnection != .null {
                do {
                    _ = try await store.json("api/bank/balance",body:["connectionId":bankConnection["id"].text])
                } catch { if sync { bankError = RequestFeedback.refresh(error) } }
            }
            let start = Dates.iso(Calendar.current.date(byAdding:.day,value:-89,to:Date()) ?? Date())
            let query = "api/bank/overview?period=custom&start=\(start)&end=\(Dates.today)"
            let overview = try await store.json(query)
            let matches = overview["accounts"].list.filter { $0["mask"].text == "6189" && $0["authorized"].flag }
            guard !Task.isCancelled, canViewBillsAccount else { return }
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
                guard !Task.isCancelled, canViewBillsAccount, detail["selectedAccountId"].text == accountID else { return }
                bankData = detail
            } else {
                bankData = .null
                if matches.count > 1 { bankError = "More than one linked account ends in 6189." }
            }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, canViewBillsAccount { bankError = RequestFeedback.refresh(error) }
        }
    }
}
#endif


private struct SpendingReview: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    @State var data: JSONValue
    @State private var selection = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var managing = false

    private var row: JSONValue { data["reviewItem"] }
    private var children: [JSONValue] {
        data["categoryTree"].list.filter {
            !$0["parent"].text.isEmpty && ($0["key"].text != "Delivery income" || row["cents"].number < 0)
        }
    }

    private var suggestedKey: String {
        let key = row["suggestionKey"].text
        return children.contains { $0["key"].text == key } ? key : ""
    }

    private var chosenKey: String { selection.isEmpty ? suggestedKey : selection }

    var body: some View {
        NavigationStack {
            Form {
                if let failure {
                    Section {
                        Text(failure)
                        Button("Refresh") { Task { await refresh() } }
                    }
                }
                if row == .null {
                    Label("No reviews in synced activity",systemImage:"checkmark.circle")
                    ActivityCheck(data:data)
                } else {
                    Section("\(row["pending"].flag ? "Pending" : "Posted") · \(Int(data["requiredReviews"].number)) left") {
                        Text(row["merchant"].text).font(.headline)
                        LabeledContent(row["today"].flag ? "Today" : row["date"].text, value:(abs(row["cents"].number)/100).dollars)
                        if row["hidden"].flag { Text("Hidden from category totals").foregroundStyle(.secondary) }
                        Text(row["cents"].number < 0 ? "Money in" : "Money out")
                        if suggestedKey.isEmpty {
                            Text("Suggested · \(row["suggestion"].text)").foregroundStyle(.secondary)
                        }
                    }
                    Section(suggestedKey.isEmpty ? "Choose a subcategory" : "Review subcategory") {
                        Picker("Subcategory", selection:Binding(get:{ chosenKey },set:{ selection = $0 })) {
                            if suggestedKey.isEmpty { Text("Choose…").tag("") }
                            ForEach(children.indices, id:\.self) { index in
                                let child = children[index]
                                Text(child["label"].text).tag(child["key"].text)
                            }
                        }.pickerStyle(.menu)
                        Button(!suggestedKey.isEmpty && chosenKey == suggestedKey ? "Confirm and continue" : "Save and continue") {
                            Task { await refresh(save:true) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(chosenKey.isEmpty || failure != nil)
                        Button("Manage categories") { managing = true }
                    }
                }
                if busy { ProgressView("Updating…") }
            }
            .formStyle(.grouped)
            .disabled(busy)
            .navigationTitle("Review transactions")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Close") { dismiss() }.disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy)
            .sheet(isPresented:$managing,onDismiss:{ Task { await refresh() } }) {
                SpendingCategoryManager(catalog:data).billsSheetSize()
            }
        }
    }

    @MainActor private func refresh(save: Bool = false) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if save {
                let body: [String:Any] = ["id":row["id"].text,"revision":data["revision"].number,
                                          "category":chosenKey,"review":true]
                data = try await store.json("api/bank/transaction",body:body)
            } else {
                data = try await store.json("api/bank/overview?period=cycle")
            }
            selection = ""
            failure = nil
        } catch { failure = RequestFeedback.message(error) }
    }
}
