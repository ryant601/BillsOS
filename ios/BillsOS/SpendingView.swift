import SwiftUI
import AuthenticationServices
import Charts

@MainActor final class BankAuthSession: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
    func start(_ link: JSONValue,completion: @escaping (Result<String,Error>) -> Void) {
        guard let url = BankLinkValidation.hostedURL(link["url"].text), !link["sessionId"].text.isEmpty, !link["state"].text.isEmpty else { completion(.failure(APIError.message("The bank link could not be verified."))); return }
        let id = link["sessionId"].text,state = link["state"].text
        session = ASWebAuthenticationSession(url:url,callbackURLScheme:"billsos") { [weak self] callback,error in
            Task { @MainActor in
                self?.session = nil
                if let error { completion(.failure(error)); return }
                guard let callback, BankLinkValidation.matches(callback,session:id,state:state) else { completion(.failure(APIError.message("This bank response did not match your connection session."))); return }
                // Only the authenticated server can determine whether linking actually succeeded.
                completion(.success(id))
            }
        }
        session?.presentationContextProvider = self
        session?.prefersEphemeralWebBrowserSession = true
        if session?.start() != true { session = nil; completion(.failure(APIError.message("Could not open the bank connection sheet."))) }
    }
}
struct SpendingView: View {
    @EnvironmentObject private var store: BillsStore
    @EnvironmentObject private var auth: BankAuthSession
    @State private var data: JSONValue = .null
    @State private var busy = false
    @State private var loading = false
    @State private var error: String?
    @State private var message: String?
    @State private var start = Dates.date(String(Dates.today.prefix(7))+"-01")
    @State private var end = Date()
    @State private var search = ""
    @State private var selected: SourceSelection?
    @State private var disconnect: SourceSelection?
    private var owner: Bool { store.snapshot?.viewOnly == false && !store.demo }
    private var account: JSONValue { data["accounts"].list.first { $0["id"] == data["selectedAccountId"] } ?? .null }
    private var transactions: [JSONValue] { data["transactions"].list.filter { search.isEmpty || ($0["merchant"].text+" "+$0["description"].text).localizedCaseInsensitiveContains(search) } }
    private var query: String { "?start="+Dates.iso(start)+"&end="+Dates.iso(end) }
    private func dollars(_ value: JSONValue) -> Double { value.number / 100 }
    var body: some View {
        List {
            if !owner { Section { Text("Sign in with the owner account to connect and review everyday spending.") } }
            if let error { Section { Text(error).foregroundStyle(Theme.coral); Button("Refresh") { Task { await reload() } }.disabled(busy) } }
            if let message { Section { Text(message).foregroundStyle(Theme.mint) } }
            if loading { ProgressView("Loading spending…") }
            if data != .null {
                connectionSection
                if !data["accounts"].list.isEmpty { accountSection }
                if account != .null { activitySections }
            }
        }.navigationTitle("Spending").searchable(text:$search,prompt:"Search merchants and transactions")
        .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
        .refreshable { await reload() }
        .task(id:owner) { await reload() }
        .sheet(item:$selected) { SpendingTransactionEditor(value:$0.value,data:data,start:Dates.iso(start),end:Dates.iso(end)) { updated in data = updated } }
        .confirmationDialog("Disconnect this bank? Syncing will stop. Saved spending history will remain.",isPresented:Binding(get:{disconnect != nil},set:{if !$0 { disconnect = nil }})) {
            Button("Disconnect bank",role:.destructive) { let id = disconnect?.value["id"].text ?? ""; Task { await perform { data = try await store.json("api/bank/disconnect",body:["connectionId":id,"revision":data["revision"].number]); disconnect = nil; await reload() } } }
        }
    }
    private var connectionSection: some View {
        Section {
            Label("Everyday spending",systemImage:"cart").font(.headline)
            Text("Connect your everyday checking account to review purchases, categories, and merchants. Bank activity stays separate from the bills calendar.").font(.footnote).foregroundStyle(.secondary)
            if data["environment"].text == "sandbox" && data["configured"].flag { Label("Plaid test environment · sample accounts only",systemImage:"testtube.2").font(.footnote) }
            if data["setupRequired"].flag {
                Text("Bank linking needs a one-time server setup before you can connect.").font(.subheadline)
                DisclosureGroup("Connection setup") {
                    Text("The Plaid account environment and server credentials need to be configured. Keep secret keys out of this app and chat.").font(.footnote)
                    ForEach(data["missing"].list.indices,id:\.self) { i in Text(data["missing"].list[i].text).font(.caption.monospaced()) }
                }
            }
            Button { Task { await connect() } } label: { Label(busy ? "Working…" : "Add bank account",systemImage:"building.columns.fill") }.disabled(!owner || busy || !data["configured"].flag)
            ForEach(data["pendingLinks"].list.indices,id:\.self) { i in
                let link = data["pendingLinks"].list[i]
                Button("Check unfinished connection",systemImage:"arrow.clockwise") { Task { await finish(link["id"].text) } }.disabled(busy)
                Button("Dismiss unfinished connection") { Task { await perform { _ = try await store.json("api/bank/link/cancel",body:["sessionId":link["id"].text]); await reload() } } }.disabled(busy)
            }
            ForEach(data["connections"].list.indices,id:\.self) { i in
                let c = data["connections"].list[i]
                DisclosureGroup(c["institution"].text) {
                    Text(c["status"].text.replacingOccurrences(of:"_",with:" ").capitalized).font(.footnote)
                    if let date = Dates.timestamp(c["lastSyncedAt"].text) { Text("Retrieved \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption) }
                    if c["updateStatus"].text == "NOT_READY" { Text("Initial transaction history is still being prepared. Sync again in a moment.").font(.caption) }
                    if !c["lastError"].text.isEmpty { Text(c["lastError"].text).foregroundStyle(Theme.coral) }
                    if c["status"].text != "disconnected" {
                        Button("Sync bank activity",systemImage:"arrow.clockwise") { Task { await perform { data = try await store.json("api/bank/sync",body:["connectionId":c["id"].text,"start":Dates.iso(start),"end":Dates.iso(end)]) } } }.disabled(busy || !data["configured"].flag)
                        Button("Reconnect",systemImage:"link") { Task { await connect(c["id"].text) } }.disabled(busy || !data["configured"].flag)
                        Button("Disconnect bank",role:.destructive) { disconnect = SourceSelection(value:c) }.disabled(busy)
                    }
                }
            }
        }
    }
    private var accountSection: some View {
        Section("Spending account") {
            ForEach(data["accounts"].list.indices,id:\.self) { i in
                let a = data["accounts"].list[i]
                Button { Task { await perform { data = try await store.json("api/bank/select",body:["accountId":a["id"].text,"revision":data["revision"].number]); await reload() } } } label: {
                    HStack { VStack(alignment:.leading) { Text(a["name"].text); Text("••••\(a["mask"].text) · \(a["institution"].text)").font(.caption).foregroundStyle(.secondary) }; Spacer(); if a["id"] == data["selectedAccountId"] { Image(systemName:"checkmark.circle.fill").foregroundStyle(Theme.mint) } }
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
    @ViewBuilder private var activitySections: some View {
        Section("Date range") {
            DatePicker("From",selection:$start,displayedComponents:.date)
            DatePicker("Through",selection:$end,displayedComponents:.date)
            Button("Apply dates") { Task { await reload() } }.disabled(busy || start > end)
        }
        Section("Activity summary") {
            MetricLine(label:"Posted spending",value:dollars(data["totals"]["postedSpendingCents"]))
            MetricLine(label:"Pending spending",value:dollars(data["totals"]["pendingSpendingCents"]))
            MetricLine(label:"Credits & refunds",value:dollars(data["totals"]["creditsCents"]))
            DisclosureGroup("Account transfers") { MetricLine(label:"In",value:dollars(data["totals"]["transfersInCents"])); MetricLine(label:"Out",value:dollars(data["totals"]["transfersOutCents"])) }
            Text("Transfers are listed but excluded from spending totals. Credits and refunds remain separate. This does not add expenses or funding transfers to your bills calendar.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Where it went · posted spending") {
            if !data["categories"].list.isEmpty {
                Chart(Array(data["categories"].list.prefix(8).enumerated()),id:\.offset) { _,category in
                    BarMark(x:.value("Spent",dollars(category["amountCents"])),y:.value("Category",category["name"].text.capitalized)).foregroundStyle(Theme.mint)
                }.frame(height:220)
            }
            ForEach(data["categories"].list.indices,id:\.self) { i in let c = data["categories"].list[i]; MetricLine(label:c["name"].text.capitalized,value:dollars(c["amountCents"])) }
        }
        Section("Top merchants · posted spending") {
            ForEach(Array(data["merchants"].list.prefix(10).enumerated()),id:\.offset) { _,m in MetricLine(label:m["name"].text,value:dollars(m["amountCents"])) }
        }
        Section("Transactions") {
            if data["transactionCount"].number > 500 { Text("Showing the latest 500 transactions. Narrow the date range to see others. Totals include the whole selected range.").font(.caption) }
            if transactions.isEmpty { Text("No imported transactions match this range. Sync the bank to check for activity. Initial history can take time to become available.").font(.footnote) }
            ForEach(transactions.indices,id:\.self) { i in
                let t = transactions[i]
                Button { selected = SourceSelection(value:t) } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:5) { Text(t["merchant"].text); Text("\(t["date"].text) · \(t["category"].text.capitalized)\(t["pending"].flag ? " · Pending" : "")").font(.caption).foregroundStyle(.secondary) }
                        Spacer(); Text(dollars(t["amountCents"]).dollars).monospacedDigit().foregroundStyle(t["amountCents"].number < 0 ? Theme.mint : .primary)
                    }
                }.buttonStyle(.plain)
            }
        }
    }
    @MainActor private func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }; busy = true; error = nil; message = nil; defer { busy = false }
        do { try await action() } catch { self.error = error.localizedDescription }
    }
    @MainActor private func reload() async {
        guard owner else { return }; loading = true; defer { loading = false }
        do { data = try await store.json("api/bank/overview"+query); error = nil } catch { self.error = error.localizedDescription }
    }
    @MainActor private func connect(_ id: String? = nil) async {
        guard !busy else { return }; busy = true; error = nil; message = nil
        do {
            let link = try await store.json("api/bank/link/start",body:id.map { ["connectionId":$0] } ?? [:])
            auth.start(link) { result in
                busy = false
                switch result {
                case .success(let session): Task { await finish(session) }
                case .failure(let error):
                    if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { message = "Connection cancelled."; Task { _ = try? await store.json("api/bank/link/cancel",body:["sessionId":link["sessionId"].text]); await reload() } }
                    else { self.error = error.localizedDescription }
                }
            }
        } catch { busy = false; self.error = error.localizedDescription }
    }
    @MainActor private func finish(_ id: String) async {
        await perform {
            for attempt in 0..<4 {
                let result = try await store.json("api/bank/link/finish",body:["sessionId":id])
                if result["state"].text == "connected" { data = result["overview"]; await reload(); message = "Bank connected. Choose your everyday checking account, then sync its activity."; return }
                if result["state"].text == "no_supported_accounts" { data = result["overview"]; message = "No USD checking accounts were shared. Reconnect and select your everyday checking account."; return }
                if result["state"].text == "exited" { _ = try await store.json("api/bank/link/cancel",body:["sessionId":id]); message = "No bank account was connected."; await reload(); return }
                if attempt < 3 { try await Task.sleep(for:.seconds(1)) }
            }
            message = "Plaid is still finishing the connection. Use Check unfinished connection in a moment."; await reload()
        }
    }
}
struct SpendingTransactionEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let value: JSONValue
    let data: JSONValue
    let start: String
    let end: String
    let onSave: (JSONValue) -> Void
    @State private var category: String
    @State private var kind: String
    init(value: JSONValue,data: JSONValue,start: String,end: String,onSave: @escaping (JSONValue)->Void) { self.value = value; self.data = data; self.start = start; self.end = end; self.onSave = onSave; _category = State(initialValue:value["category"].text); _kind = State(initialValue:value["kind"].text) }
    var body: some View {
        NavigationStack {
            Form {
                Section(value["merchant"].text) {
                    Text(value["description"].text).font(.footnote)
                    MetricLine(label:"Bank amount",value:value["amountCents"].number/100)
                    Text("Positive amounts are money out; negative amounts are money in. Editing classification does not change the bank transaction.").font(.caption)
                    TextField("Category",text:$category)
                    Picker("Count as",selection:$kind) { if value["amountCents"].number >= 0 { Text("Spending").tag("expense") }; Text("Transfer").tag("transfer"); if value["amountCents"].number <= 0 { Text("Credit / refund").tag("credit") } }
                    AsyncAction(title:"Save classification") { let next = try await store.json("api/bank/transaction",body:["id":value["id"].text,"revision":data["revision"].number,"category":category,"kind":kind,"accountId":data["selectedAccountId"].text,"start":start,"end":end]); onSave(next); dismiss() }
                }
            }.navigationTitle("Transaction").toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
