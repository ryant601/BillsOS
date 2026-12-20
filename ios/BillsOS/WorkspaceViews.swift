import SwiftUI
import Charts

struct MoneyField: View {
    let title: String
    @Binding var value: String
    var body: some View { TextField(title,text:$value).sparedayEntryField().billsKeyboard(.decimalPad) }
}
struct AsyncAction: View {
    let title: String
    var disabled = false
    var role: ButtonRole? = nil
    let action: () async throws -> Void
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Button(role: role) {
                guard !busy else { return }
                busy = true
                error = nil
                Task {
                    defer { busy = false }
                    do { try await action() }
                    catch { self.error = RequestFeedback.message(error) }
                }
            } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().controlSize(.small) }
                    Text(title).multilineTextAlignment(.leading)
                }
            }
            .disabled(disabled || busy)
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.coral) }
        }
    }
}
private struct SaveCancelEditor: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let disabled: Bool
    let inline: Bool
    let cancel: (() -> Void)?
    let save: () async throws -> Void
    @State private var saving = false
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .disabled(saving)
            .safeAreaInset(edge:.bottom,spacing:0) {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.coral)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .padding(12)
                        .background(.regularMaterial)
                }
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                if inline {
                    HStack {
                        Spacer()
                        cancelButton
                        saveButton.buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(.regularMaterial)
                }
            }
            .toolbar {
                if !inline {
                    ToolbarItem(placement:.cancellationAction) { cancelButton }
                    ToolbarItem(placement:.confirmationAction) { saveButton }
                }
            }
            .interactiveDismissDisabled(saving)
    }

    private var cancelButton: some View {
        Button("Cancel") {
            error = nil
            if let cancel { cancel() } else { dismiss() }
        }.disabled(saving)
        .keyboardShortcut(.cancelAction)
    }

    private var saveButton: some View {
        Button {
            guard !saving else { return }
            saving = true
            error = nil
            Task {
                defer { saving = false }
                do { try await save() }
                catch { self.error = RequestFeedback.message(error) }
            }
        } label: {
            Text("Save")
                .opacity(saving ? 0 : 1)
                .overlay {
                    if saving {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                    }
                }
        }
        .accessibilityLabel(saving ? Text("Saving") : Text("Save"))
        .disabled(disabled || saving)
        .keyboardShortcut(.defaultAction)
    }
}

extension View {
    func saveCancelEditor(disabled: Bool = false, inline: Bool = false, cancel: (() -> Void)? = nil,
                          save: @escaping () async throws -> Void) -> some View {
        modifier(SaveCancelEditor(disabled:disabled,inline:inline,cancel:cancel,save:save))
    }
}

struct MetricLine: View {
    let label: String
    let value: Double
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).fixedSize()
                Spacer(minLength: 12)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                amount
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var amount: some View { Text(value.dollars).monospacedDigit().bold() }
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
            }.sheet(item:$detail) { CashDetailSheet(selection:$0).billsSheetSize() }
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
struct EditorPage<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: icon).foregroundStyle(theme.accent)
                    .frame(width: 32, height: 32)
                    .background(theme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            content.formStyle(.grouped).scrollContentBackground(.hidden)
        }
        .background(AppBackground())
        .tint(theme.accent)
        #else
        NavigationStack { content.navigationTitle(title).billsTitleStyle() }
        #endif
    }
}

struct OccurrenceEditor: View {
    private struct Draft {
        let id: String
        let date: String
        let amount: String
        let notes: String
        let secondAmount: String?
        let secondDate: String?
        let revision: Int
        let sourceVersion: String?

        var payload: [String:Any] {
            var values: [String:Any] = [
                "id":id, "date":date, "amount":Double(amount) ?? -1, "notes":notes,
                "revision":revision, "sourceVersion":sourceVersion.map { $0 as Any } ?? NSNull()
            ]
            if let secondAmount, let secondDate {
                values["split"] = ["amount":Double(secondAmount) ?? -1,"date":secondDate]
            }
            return values
        }
    }

    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let payment: Payment
    @State private var amount: String
    @State private var date: Date
    @State private var notes: String
    @State private var split = false
    @State private var secondAmount = ""
    @State private var secondDate: Date

    @State private var confirmingDelete = false
    @State private var deleteError: String?
    @State private var confirmedMove: String?
    @FocusState private var editingAmount: String?

    private static func fixedAmount(_ number: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), number)
    }

    private static func parseAmount(_ text: String) -> Double? {
        guard text.range(of: #"^(?:[0-9]+(?:\.[0-9]{0,2})?|\.[0-9]{1,2})\z"#,
                         options: .regularExpression) != nil,
              let number = Double(text), number.isFinite else { return nil }
        return number
    }

    private var splitMessage: String {
        let total = abs(payment.amount)
        guard let first = Self.parseAmount(amount), let second = Self.parseAmount(secondAmount),
              first > 0, second > 0 else {
            return "Enter two positive payments totaling \(total.dollars)."
        }
        let difference = total - first - second
        if abs(difference) < 0.00001 { return "Payments total \(total.dollars)." }
        return difference > 0 ? "\(difference.dollars) remaining to split." : "\(abs(difference).dollars) over the total."
    }

    private func occurrenceAmount(_ title: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.medium))
            HStack(spacing: 6) {
                Text("$").accessibilityHidden(true)
                MoneyField(title: title, value: Binding(
                    get: { value.wrappedValue },
                    set: { input in
                        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        if text.range(of: #"^\$?(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{0,2})?\z"#, options: .regularExpression) != nil {
                            value.wrappedValue = text.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
                        } else {
                            value.wrappedValue = text
                        }
                    }
                ))
                    .labelsHidden().monospacedDigit()
                    .focused($editingAmount, equals: title)
                    .accessibilityLabel("\(title) in dollars")
                    .onChange(of: editingAmount) { old, new in
                        if old == title, new != title, let number = Self.parseAmount(value.wrappedValue) {
                            value.wrappedValue = Self.fixedAmount(number)
                        }
                    }
            }
            if Self.parseAmount(value.wrappedValue) == nil {
                Text("Enter a dollar amount with up to two decimal places.")
                    .font(.footnote).foregroundStyle(Theme.coral)
            }
        }
    }

    private var changingIncomeDate: Bool {
        payment.amount >= 0 && Dates.iso(date) != originalDate
    }

    @ViewBuilder private var moveConfirmation: some View {
        if changingIncomeDate {
            Toggle("Move income from \(originalDate) to \(Dates.iso(date))", isOn: Binding(
                get: { confirmedMove == Dates.iso(date) },
                set: { confirmedMove = $0 ? Dates.iso(date) : nil }
            ))
        }
    }

    private let close: (() -> Void)?

    init(payment: Payment, close: (() -> Void)? = nil) {
        self.close = close
        self.payment = payment
        _amount = State(initialValue:Self.fixedAmount(abs(payment.amount)))
        _secondDate = State(initialValue:Dates.date(payment.date ?? String(payment.id.prefix(10))))
        _date = State(initialValue:Dates.date(payment.date ?? String(payment.id.prefix(10))))
        _notes = State(initialValue:payment.notes ?? "")
    }

    private var draft: Draft? {
        guard let snapshot = store.snapshot, !snapshot.viewOnly, !store.demo, changed, valid, !changingIncomeDate || confirmedMove == Dates.iso(date) else { return nil }
        return Draft(id:payment.id,date:Dates.iso(date),amount:amount,notes:notes,
                     secondAmount:split ? secondAmount : nil,secondDate:split ? Dates.iso(secondDate) : nil,
                     revision:snapshot.revision,sourceVersion:snapshot.sourceVersion)
    }

    private var originalDate: String { payment.date ?? String(payment.id.prefix(10)) }
    private var originalItemChanged: Bool {
        guard let snapshot = store.snapshot else { return true }
        guard let day = snapshot.days.first(where:{ $0.items.contains { $0.id == payment.id } }),
              let current = day.items.first(where:{ $0.id == payment.id }) else { return true }
        return current.sourceId != payment.sourceId || day.date != originalDate || current.amount != payment.amount ||
            (current.notes ?? "") != (payment.notes ?? "") || current.completed != payment.completed
    }
    private var changed: Bool { Dates.iso(date) != originalDate || Double(amount) != abs(payment.amount) || notes != (payment.notes ?? "") || split }
    private var valid: Bool {
        guard let first = Self.parseAmount(amount), first.isFinite, first >= 0, !originalItemChanged else { return false }
        if !split { return true }
        guard let second = Self.parseAmount(secondAmount), second.isFinite, first > 0, second > 0 else { return false }
        return abs(first + second - abs(payment.amount)) < 0.00001
    }
    var body: some View {
        if payment.isReconciliation, let day = store.snapshot?.days.first(where: { $0.date == originalDate }) {
            CalendarBalanceEditor(day: day) {
                if let close { close() } else { dismiss() }
            }
        } else {
            occurrenceForm
        }
    }

    @ViewBuilder private var deleteControl: some View {
        if payment.canDeleteOccurrence == true, store.snapshot?.viewOnly == false, !store.demo {
            Button(role: .destructive) {
                editingAmount = nil
                confirmingDelete = true
            } label: {
                Label("Delete this occurrence", systemImage: "trash")
            }
            .disabled(originalItemChanged || store.saving != nil)
            .alert("Delete this occurrence?", isPresented: $confirmingDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    Task { await deleteOccurrence() }
                }
            } message: {
                Text("Remove \(payment.name) (\(abs(payment.amount).dollars)) on \(originalDate) from the calendar? Other dates will stay unchanged. This won’t cancel a bank payment.")
            }
            if let deleteError {
                Text(deleteError).font(.footnote).foregroundStyle(Theme.coral)
            }
        }
    }

    @MainActor private func deleteOccurrence() async {
        guard !originalItemChanged, let sourceID = payment.sourceId else { return }
        do {
            try await store.mutate("occurrence-delete", values: ["id": payment.id, "sourceId": sourceID])
            if let close { close() } else { dismiss() }
        } catch {
            deleteError = RequestFeedback.message(error)
        }
    }

    @ViewBuilder private var occurrenceForm: some View {
        #if os(macOS)
        EditorPage(title: payment.name, icon: "pencil") {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Edit this occurrence only").font(.subheadline).foregroundStyle(.secondary)
                    paymentFields(title: split ? "First payment" : "Amount", value: $amount, day: $date)
                    moveConfirmation
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes").font(.headline)
                        TextField("Optional", text: $notes, axis: .vertical)
                            .labelsHidden().sparedayEntryField().lineLimit(2...5)
                    }
                    if payment.amount < 0 && !payment.completed {
                        Toggle("Split this payment", isOn: $split).toggleStyle(.switch)
                    }
                    if split {
                        paymentFields(title: "Second payment", value: $secondAmount, day: $secondDate)
                        Text(splitMessage).font(.footnote)
                    }
                    deleteControl
                    if originalItemChanged {
                        Text("This occurrence changed elsewhere. Reopen it to review the latest details.").foregroundStyle(Theme.coral)
                    }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.timeZone, Dates.timeZone)
            .saveCancelEditor(disabled: draft == nil || store.saving != nil, inline: true, cancel: close, save: save)
        }
        #else
        NavigationStack {
            Form {
                Section(payment.name) {
                    occurrenceAmount(split ? "First payment" : "Amount", value: $amount)
                    DatePicker("Payment date",selection:$date,displayedComponents:.date)
                    moveConfirmation
                    TextField("Notes",text:$notes,axis:.vertical).sparedayEntryField()
                    if payment.amount < 0 && !payment.completed { Toggle("Split this payment",isOn:$split) }
                    if split {
                        occurrenceAmount("Second payment", value: $secondAmount)
                        DatePicker("Second date",selection:$secondDate,displayedComponents:.date)
                        Text(splitMessage).font(.footnote)
                    }
                    Text("Changes apply to this occurrence only.").font(.footnote).foregroundStyle(.secondary)
                }
                Section { deleteControl }
                if originalItemChanged {
                    Section { Text("This occurrence changed elsewhere. Reopen it to review the latest details.").foregroundStyle(Theme.coral) }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editingAmount = nil }
                }
            }
            .navigationTitle("Edit item").billsTitleStyle()
            .environment(\.timeZone, Dates.timeZone)
            .saveCancelEditor(disabled: draft == nil || store.saving != nil, save: save)
        }
        #endif
    }

    #if os(macOS)
    private func paymentFields(title: String, value: Binding<String>, day: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 10) {

            occurrenceAmount(title, value: value)
            DatePicker("Payment date", selection: day, displayedComponents: .date)
                .datePickerStyle(.compact).controlSize(.large)
        }
    }
    #endif

    @MainActor private func save() async throws {
        guard let draft else { return }
        do {
            try await commit(draft)
        } catch APIError.conflict(let message) {
            await store.refresh()
            // Retry against the new revision only if this occurrence still matches the opened item.
            guard let latest = self.draft,
                  latest.revision != draft.revision || latest.sourceVersion != draft.sourceVersion else {
                if originalItemChanged { return }
                throw APIError.conflict(message)
            }
            try await commit(latest)
        }
        if let close { close() } else { dismiss() }
    }

    @MainActor private func commit(_ draft: Draft) async throws {
        var values = draft.payload
        if draft.date != originalDate && confirmedMove == draft.date { values["moveFrom"] = originalDate }
        let result = try await store.json("api/mobile/occurrence-preview",body:values)
        let fingerprint = result["fingerprint"].text
        guard !fingerprint.isEmpty else { throw APIError.message("Could not verify the calendar revision. Select Save to try again.") }
        values["fingerprint"] = fingerprint
        try await store.mutate("occurrence",values:values)
    }
}
struct SourceSelection: Identifiable { let value: JSONValue; var id: String { value["collection"].text+value["id"].text } }
struct ControlCenterView: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.theme) private var theme
    @State private var settings = false

    private func card(_ title: String, _ icon: String, _ detail: String) -> some View {
        Panel {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(theme.accent)
                    .frame(width: 44, height: 44).background(theme.accent.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
        }.contentShape(Rectangle())
    }

    var body: some View {
        let sources = store.workspace["sources"].list
        let count = sources.filter { $0["collection"].text == "bills" && $0["active"] != .bool(false) }.count
        ZStack {
            AppBackground()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320, maximum: 560), spacing: 16)], spacing: 16) {
                    NavigationLink { ScheduleLibrary() } label: {
                        card("Recurring bills", "calendar.badge.clock", sources.isEmpty ? "Edit schedules and add bills" : "\(count) active · Edit schedules and amounts")
                    }
                    if store.signedIn && !store.demo && store.snapshot?.viewOnly == false {
                        NavigationLink { RetirementView() } label: {
                            card("Investments", "chart.line.uptrend.xyaxis", "Retirement accounts and balance history")
                        }
                    }
                    NavigationLink { ScheduleLibrary(section: "income") } label: {
                        card("Income & funding", "banknote", "Paychecks and spending transfers")
                    }
                    NavigationLink { ScheduleLibrary(section: "oneTimeEvents") } label: {
                        card("One-time items", "calendar.badge.plus", "Individual payments and deposits")
                    }
                    NavigationLink { DebtAccountsContent() } label: {
                        card("Debt", "creditcard", "Credit cards and loans")
                    }
                    NavigationLink { PlanningHubView() } label: {
                        card("Your plan", "leaf", "Savings and cash-flow tools")
                    }
                    NavigationLink { RecentChangesView() } label: {
                        card("Recent changes", "clock.arrow.circlepath", store.workspace["history"].list.first?["label"].text ?? "Review and undo calendar edits")
                    }
                    Button { settings = true } label: {
                        card("Settings", "gearshape", "Household, appearance and alerts")
                    }
                }.buttonStyle(.plain).padding(20)
            }.refreshable { await store.refresh() }
        }.navigationTitle("Hub")
        .sheet(isPresented: $settings) { SettingsView().billsSheetSize() }
        .task { await store.refresh() }
    }
}

private struct ScheduleLibrary: View {
    init(section: String = "bills") { _section = State(initialValue: section) }
    @EnvironmentObject private var store: BillsStore
    @State private var search = ""
    @State private var section = "bills"
    @State private var selected: SourceSelection?
    @State private var income = false
    @AppStorage("manage-show-hidden") private var showHidden = false
    @State private var visibilityError: String?
    private func isHidden(_ row: JSONValue) -> Bool {
        store.planning["hiddenSources"].list.contains { $0["sourceId"] == row["id"] && $0["collection"] == row["collection"] }
    }
    private func matchingRows(favorites: Set<String>) -> [JSONValue] {
        store.workspace["sources"].list.filter { row in
            let funding = row["name"].text.localizedCaseInsensitiveContains("fund") && row["name"].text.localizedCaseInsensitiveContains("spending")
            let match = section == "funding" ? funding : row["collection"].text == section && !funding
            return match && (search.isEmpty || row["name"].text.localizedCaseInsensitiveContains(search))
        }.sorted { a,b in
            let aIsFavorite = favorites.contains(a["id"].text)
            let bIsFavorite = favorites.contains(b["id"].text)
            if aIsFavorite != bIsFavorite { return aIsFavorite }
            return a["name"].text < b["name"].text
        }
    }
    var body: some View {
        let favorites = Set(store.planning["favorites"].list.map { $0["id"].text })
        let matches = matchingRows(favorites:favorites).map { (row:$0, hidden:isHidden($0)) }
        let hiddenCount = matches.filter { $0.hidden }.count
        let rows = showHidden ? matches : matches.filter { !$0.hidden }
        List {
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
                let (row, hidden) = rows[i]
                Button { selected = SourceSelection(value:row) } label: {
                    HStack {
                        VStack(alignment:.leading) { Text(row["name"].text); if hidden { Label("Hidden from Schedules",systemImage:"eye.slash").font(.caption).foregroundStyle(.secondary) }; Text(row["active"] == .bool(false) ? "Inactive" : row["date"].text.isEmpty ? "Recurring schedule" : Dates.label(row["date"].text)).font(.caption).foregroundStyle(.secondary) }
                        Spacer(); Text(abs(row["amount"].number).dollars).monospacedDigit()
                    }
                }.disabled(store.demo || store.snapshot?.viewOnly != false)
                .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                    visibilityButton(row,hidden:hidden).tint(hidden ? .teal : .gray)
                }
                .contextMenu {
                    let favorite = favorites.contains(row["id"].text)
                    Button(favorite ? "Remove favorite" : "Favorite this item",systemImage:favorite ? "star.slash" : "star") {
                        updateOrganization("favorite",values:["id":row["id"].text,"favorite":!favorite])
                    }.disabled(!canOrganize)
                    visibilityButton(row,hidden:hidden)
                }
            }
        }.navigationTitle("Schedules").searchable(text:$search,prompt:"Search saved items")
        .refreshable { await store.refresh() }
        .sheet(item:$selected) { SourceEditor(row:$0.value).billsSheetSize() }
        .sheet(isPresented:$income) { IncomeForm().billsSheetSize() }
        .task { await store.refresh() }
    }
    private var canOrganize: Bool {
        !store.demo && store.snapshot?.viewOnly == false && store.saving == nil && store.planning != .null
    }

    private func visibilityButton(_ row: JSONValue, hidden: Bool) -> some View {
        return Button(hidden ? "Restore in Schedules" : "Hide from Schedules",systemImage:hidden ? "eye" : "eye.slash") {
            updateOrganization("source-visibility",values:["id":row["id"].text,"collection":row["collection"].text,"hidden":!hidden])
        }.disabled(!canOrganize)
    }

    private func updateOrganization(_ action: String, values: [String:Any]) {
        Task {
            do { try await store.plan(action,values:values); visibilityError = nil }
            catch { visibilityError = RequestFeedback.message(error) }
        }
    }

}
struct SourceEditor: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let row: JSONValue
    @State private var name: String
    private var billName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var invalidName: Bool {
        row["collection"].text == "bills" && (billName.isEmpty || billName.utf16.count > 100 || billName.contains(where: { "|<>".contains($0) }))
    }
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
        _name = State(initialValue: row["name"].text)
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
                Section(row["collection"].text == "bills" ? "Bill details" : row["name"].text) {
                    if row["collection"].text == "bills" {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Bill name").font(.caption).foregroundStyle(.secondary)
                            TextField("Bill name", text: $name).labelsHidden().sparedayEntryField()
                            if invalidName {
                                Text("Enter a name of 1–100 characters without |, < or >.").font(.caption).foregroundStyle(Theme.coral)
                            }
                        }
                    }
                    MoneyField(title:"Amount ($)",value:$amount)
                    if row["collection"].text != "oneTimeEvents" { Toggle("Active",isOn:$active) }
                    if row["collection"].text == "bills" {
                        Stepper("Due day: \(dueDay)",value:$dueDay,in:1...31)
                        Picker("Payment",selection:$payMethod) { Text("Manual").tag("manual"); Text("Auto pay").tag("auto") }
                        TextField("Start month (YYYY-MM)",text:$start).sparedayEntryField()
                        TextField("End month (optional)",text:$end).sparedayEntryField()
                    } else {
                        DatePicker(row["collection"].text == "income" ? "Start date" : "Date",selection:$date,displayedComponents:.date)
                        if row["collection"].text == "income" {
                            Picker("Schedule",selection:$schedule) { Text("Manual").tag("manual"); Text("Monthly").tag("monthly"); Text("Every two weeks").tag("biweekly"); Text("15th and 30th").tag("semi-monthly-15-30") }
                            Stepper("Monthly day: \(dueDay)",value:$dueDay,in:1...31)
                        }
                    }
                    TextField("Payment account (label only)",text:$paymentAccount).sparedayEntryField()
                    TextField("Biller website (https://…)",text:$billerURL).sparedayEntryField().billsCapitalization(.never).billsKeyboard(.URL)
                    if let url = URL(string:billerURL), url.scheme == "https" { Link("Open biller",destination:url) }
                    TextField("Promo APR ends (YYYY-MM-DD, optional)",text:$promoEnd).sparedayEntryField()
                    TextField("Notes",text:$notes,axis:.vertical).sparedayEntryField()
                    Text("Schedule changes affect all eligible occurrences. Separate date and amount adjustments remain attached to their original occurrences.").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Edit schedule").billsTitleStyle()
            .environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .saveCancelEditor(disabled:invalidName || store.saving != nil) {
                guard let calendar = store.snapshot, !calendar.viewOnly else { return }
                let workspace = try await store.json("api/mobile/workspace")
                let current = workspace["sources"].list.first { $0["id"] == row["id"] && $0["collection"] == row["collection"] }
                guard current == row else {
                    throw APIError.message("This schedule changed elsewhere. Reopen it to review the latest details.")
                }
                do {
                    try await store.mutate("source",values:["revision":calendar.revision,"sourceVersion":calendar.sourceVersion.map { $0 as Any } ?? NSNull(),"collection":row["collection"].text,"id":row["id"].text,"name":billName,"amount":Double(amount) ?? -1,"notes":notes,"active":active,"dueDay":dueDay,"date":Dates.iso(date),"startDate":Dates.iso(date),"schedule":schedule,"payMethod":payMethod,"startMonth":start,"endMonth":end,"paymentAccount":paymentAccount,"billerURL":billerURL,"promoEnd":promoEnd])
                    dismiss()
                } catch APIError.conflict {
                    await store.refresh()
                    let latest = store.workspace["sources"].list.first { $0["id"] == row["id"] && $0["collection"] == row["collection"] }
                    throw APIError.message(latest == row ? "The calendar was updated. Review your details and select Save again." : "This schedule changed elsewhere. Reopen it to review the latest details.")
                }
            }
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
                TextField("Income name",text:$name).sparedayEntryField()
                MoneyField(title:"Amount ($)",value:$amount)
                DatePicker("Date",selection:$date,displayedComponents:.date)
                TextField("Notes",text:$notes,axis:.vertical).sparedayEntryField()
            }.navigationTitle("One-time income").environment(\.timeZone,TimeZone(identifier:"America/New_York")!)
            .saveCancelEditor(disabled:name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || store.saving != nil) {
                try await store.mutate("income",values:["requestId":requestId,"name":name,"amount":Double(amount) ?? -1,"date":Dates.iso(date),"notes":notes],retryingCalendarConflict:true)
                dismiss()
            }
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
                    if !entry["author"].text.isEmpty {
                        Label(entry["author"].text,systemImage:"person").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(Dates.timestamp(entry["at"].text)?.formatted(date:.abbreviated,time:.shortened) ?? entry["at"].text).font(.caption).foregroundStyle(.secondary)
                    if entry["undone"].flag { Text(entry["undoneBy"].text.isEmpty ? "Undone" : "Undone by " + entry["undoneBy"].text).foregroundStyle(Theme.positive) }
                    else { AsyncAction(title:"Undo this change",disabled:store.snapshot?.viewOnly != false || store.saving != nil) { try await store.mutate("undo",values:["id":entry["id"].text]) } }
                }
            }
        }.navigationTitle("Recent changes").refreshable { await store.refresh() }.task { await store.refresh() }
    }
}
struct SuggestionsView: View {
    var reliefOnly = false
    @EnvironmentObject private var store: BillsStore
    @State private var choices: [JSONValue] = []
    @State private var floor = 950.0
    @State private var message: String?
    var body: some View {
        List {
            if reliefOnly {
                Text("Based on your planned calendar. Confirm the biller allows this timing before changing your plan. Applying a suggestion only updates Spareday.").font(.callout)
            } else {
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
            }
            if let message { Text(message) }
            ForEach(choices.indices,id:\.self) { i in SuggestionCard(choice:choices[i]) { choices = []; message = reliefOnly ? "Calendar updated." : "Suggestion applied. Find suggestions again to review the updated calendar." } }
        }.navigationTitle("Plan ahead")
        .task {
            await store.refresh()
            floor = store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number
            if !store.demo {
                do { let result = try await store.json(reliefOnly ? "api/mobile/relief" : "api/mobile/suggestions?floor=\(Int(floor))"); choices = result["choices"].list; if choices.isEmpty { message = "No eligible payment changes improve the forecast at this cushion." } }
                catch { message = RequestFeedback.refresh(error) }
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
            if choice["lowestAfter"].number > choice["lowestBefore"].number {
                Text("Projected low improves by \((choice["lowestAfter"].number - choice["lowestBefore"].number).dollars)")
                    .foregroundStyle(Theme.positive)
            }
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
                TextField("Expense name",text:$name).sparedayEntryField()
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

struct CalendarBalanceEditor: View {
    @EnvironmentObject private var store: BillsStore
    let close: () -> Void
    @State private var day: CashDay
    @State private var opening = false
    @State private var amount = ""

    init(day: CashDay, opening: Bool = false, close: @escaping () -> Void) {
        self.close = close
        _day = State(initialValue: day)
        _opening = State(initialValue: opening)
    }

    private var current: Double { opening ? day.beginning : day.ending }
    private var target: Int? {
        let value = amount.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "$", with: "")
        guard value.range(of: #"^-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let number = Double(value.replacingOccurrences(of: ",", with: "")),
              abs(number) <= 1_000_000 else { return nil }
        return Int((number * 100).rounded())
    }
    private var expected: Int { Int((current * 100).rounded()) }
    private var stale: Bool {
        guard let live = store.snapshot?.days.first(where: { $0.date == day.date }) else { return true }
        return live.beginning != day.beginning || live.ending != day.ending
    }
    private var invalid: Bool {
        target == nil || target == expected || stale || store.saving != nil || store.demo || store.snapshot?.viewOnly != false
    }

    var body: some View {
        EditorPage(title: "Edit balance", icon: "pencil") {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let days = store.snapshot?.days, let first = days.first, let last = days.last {
                        DatePicker("Date", selection: Binding(get: { Dates.date(day.date) }, set: { date in
                            if let selected = days.first(where: { $0.date == Dates.iso(date) }) {
                                day = selected
                                amount = ""
                            }
                        }), in: Dates.date(first.date)...Dates.date(last.date), displayedComponents: .date)
                        .datePickerStyle(.compact)
                    }
                    Picker("Balance", selection: $opening) {
                        Text("Starting").tag(true)
                        Text("Ending").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().onChange(of: opening) { amount = "" }
                    MetricLine(label: opening ? "Current start" : "Current ending", value: current)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("New balance ($)").font(.headline)
                        HStack {
                            MoneyField(title: "0.00", value: $amount).labelsHidden().monospacedDigit()
                            Button {
                                if amount.hasPrefix("-") { amount.removeFirst() } else { amount = "-" + amount }
                            } label: { Image(systemName: "plusminus") }.accessibilityLabel("Change sign")
                        }
                    }
                    if stale {
                        Text("This day changed. Reopen the editor to review the latest balances.").foregroundStyle(Theme.coral)
                    } else if let target {
                        let delta = Double(target - expected) / 100
                        Panel {
                            MetricLine(label: "Adjustment", value: delta)
                            MetricLine(label: "New start", value: day.beginning + (opening ? delta : 0))
                            MetricLine(label: "New ending", value: day.ending + delta)
                        }
                    } else if !amount.isEmpty {
                        Text("Enter up to $1,000,000 with at most two decimal places.").foregroundStyle(Theme.coral)
                    }
                    Text(opening ? "Sets the starting balance before this day’s bills. Earlier changes won’t move this starting balance." : "Records the difference after this day’s bills. Future edits to those bills still affect the ending balance.")
                    Text("Later balances update until the next fixed start. Earlier days and your bank account stay unchanged.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.timeZone, Dates.timeZone)
            .saveCancelEditor(disabled: invalid, inline: true, cancel: close) {
                guard !invalid, let target else { return }
                do {
                    try await store.mutate("balance", values: ["date": day.date, "kind": opening ? "beginning" : "ending",
                                                               "expectedCents": expected, "targetCents": target])
                    close()
                } catch APIError.conflict(let message) {
                    await store.refresh()
                    throw APIError.conflict(message)
                }
            }
        }
    }
}
