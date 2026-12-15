import SwiftUI
import Charts

private struct WeekPayment: Identifiable {
    let date: String
    let payment: Payment

    var id: String { payment.id }
    var name: String { payment.name }
    var amount: Double { payment.amount }
    var status: String {
        if payment.isReconciliation { return "Balance adjustment" }
        if payment.completed { return "Paid" }
        return amount > 0 ? "Income" : "Scheduled"
    }
}

private struct MoveDraft: Equatable {
    let id: String
    let date: String
    let amount: Double
    let notes: String
    let revision: Int
    let sourceVersion: String?

    var payload: [String: Any] {
        [
            "id": id,
            "date": date,
            "amount": amount,
            "notes": notes,
            "revision": revision,
            "sourceVersion": sourceVersion.map { $0 as Any } ?? NSNull()
        ]
    }
}

private struct ForecastPoint: Identifiable {
    let date: String
    let day: Date
    let current: Double
    let proposed: Double?

    init(date: String, current: Double, proposed: Double?) {
        self.date = date
        self.day = Dates.date(date)
        self.current = current
        self.proposed = proposed
    }

    var id: String { date }
}

private struct MovePreview {
    let draft: MoveDraft
    let fingerprint: String
    let points: [ForecastPoint]
    let impact: JSONValue

    init?(draft: MoveDraft, response: JSONValue) {
        let fingerprint = response["fingerprint"].text
        let points = response["forecast"].list.compactMap { row -> ForecastPoint? in
            guard case .number(let current) = row["current"],
                  case .number(let proposed) = row["proposed"],
                  !row["date"].text.isEmpty else { return nil }
            return ForecastPoint(date: row["date"].text, current: current, proposed: proposed)
        }
        guard !fingerprint.isEmpty, !points.isEmpty else { return nil }
        self.draft = draft
        self.fingerprint = fingerprint
        self.points = points
        self.impact = response["impact"]
    }
}

struct MacWeekWorkspace: View {
    private enum SortField: String, CaseIterable, Identifiable {
        case date = "Date"
        case item = "Item"
        case amount = "Amount"
        case status = "Status"

        var id: Self { self }

        func comparator(order: SortOrder) -> KeyPathComparator<WeekPayment> {
            switch self {
            case .date: KeyPathComparator(\.date, order: order)
            case .item: KeyPathComparator(\.name, order: order)
            case .amount: KeyPathComparator(\.amount, order: order)
            case .status: KeyPathComparator(\.status, order: order)
            }
        }
    }

    @Environment(\.theme) private var theme
    @EnvironmentObject private var store: BillsStore
    @State private var selectedID: WeekPayment.ID?
    @State private var focusedDay: String?
    @State private var sortField = SortField.date
    @State private var sortOrder = SortOrder.forward
    @State private var proposedDate: Date?
    @State private var preview: MovePreview?
    @State private var error: String?
    @State private var applying = false
    @State private var editing: Payment?

    private var snapshot: CalendarSnapshot? { store.snapshot }
    private var calendarDays: [CashDay] { snapshot?.days ?? [] }
    private var week: WeekWindow {
        if store.demo, let sampleDay = calendarDays.first {
            return WeekWindow(containing: Dates.date(sampleDay.date))
        }
        return WeekWindow()
    }
    private var weekDays: [CashDay] {
        let window = week
        return calendarDays.filter { window.contains($0.date) }
    }
    private var activityDays: [CashDay] {
        if let focusedDay { return calendarDays.filter { $0.date == focusedDay } }
        return weekDays
    }
    private var rows: [WeekPayment] {
        activityDays.flatMap { day in day.items.map { WeekPayment(date: day.date, payment: $0) } }
            .sorted(using: [sortField.comparator(order: sortOrder), KeyPathComparator(\.date), KeyPathComparator(\.name)])
    }
    private var selection: WeekPayment? {
        guard let selectedID else { return nil }
        for day in calendarDays {
            if let payment = day.items.first(where: { $0.id == selectedID }) {
                return WeekPayment(date: day.date, payment: payment)
            }
        }
        return nil
    }
    private var canEdit: Bool { snapshot?.viewOnly == false && !store.demo && store.saving == nil && !applying }
    private var draft: MoveDraft? {
        guard let selected = selection, let proposedDate, let snapshot,
              !snapshot.viewOnly, !store.demo, !selected.payment.completed, selected.amount < 0,
              Dates.iso(proposedDate) != selected.date else { return nil }
        return MoveDraft(id: selected.id, date: Dates.iso(proposedDate), amount: abs(selected.amount),
                         notes: selected.payment.notes ?? "", revision: snapshot.revision,
                         sourceVersion: snapshot.sourceVersion)
    }
    private var activePreview: MovePreview? { preview?.draft == draft ? preview : nil }
    private var points: [ForecastPoint] {
        activePreview?.points ?? weekDays.map { ForecastPoint(date: $0.date, current: $0.ending, proposed: nil) }
    }

    private func axisDates(for series: [ForecastPoint]) -> [Date] {
        guard series.count > 5 else { return series.map(\.day) }
        return (0..<5).map { series[$0 * (series.count - 1) / 4].day }
    }

    var body: some View {
        let series = points
        return NavigationStack {
            HSplitView {
                VStack(alignment: .leading, spacing: 16) {
                    StatusBanner()
                    if !series.isEmpty { forecastPanel(series) }
                    activity
                }
                .padding(20)
                .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                inspector
                    .frame(minWidth: 250, idealWidth: 285, maxWidth: 410, maxHeight: .infinity, alignment: .top)
            }
            .background(AppBackground())
            .navigationTitle("This Week")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    NavigationLink {
                        ScrollView {
                            VStack(spacing: 16) {
                                PaydayPanel()
                                PlanningHomePanel()
                            }
                            .padding(24)
                            .frame(maxWidth: 740)
                            .frame(maxWidth: .infinity)
                            .overlay {
                                if store.workspace["payday"] == .null && store.planning == .null {
                                    ContentUnavailableView("No plan details yet", systemImage: "banknote")
                                }
                            }
                        }
                        .navigationTitle("Payday and plan")
                    } label: {
                        Label("Payday and plan", systemImage: "banknote")
                    }
                    AddItemMenu()
                    Button { Task { await store.refresh() } } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.demo || applying)
                }
            }
            .environment(\.timeZone, TimeZone(identifier: "America/New_York")!)
            .onChange(of: selectedID) {
                proposedDate = nil
                preview = nil
                error = nil
            }
            .onAppear {
                if store.demo && selectedID == nil { selectedID = rows.first?.id }
            }
            .task(id: draft) { await loadPreview(draft) }
            .sheet(item: $editing) { OccurrenceEditor(payment: $0).billsSheetSize() }
        }
    }

    private func forecastPanel(_ points: [ForecastPoint]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SparedayValueRow {
                VStack(alignment: .leading, spacing: 4) {
                    Text(activePreview == nil ? "Weekly cash outlook" : "Payment date preview")
                        .font(.system(.title2, design: .serif, weight: .semibold))
                    if let first = points.first, let last = points.last {
                        Text("\(Dates.label(first.date)) – \(Dates.label(last.date))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } value: {
                if let last = points.last {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(activePreview == nil ? "Projected week-end cash" : "Proposed ending cash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text((last.proposed ?? last.current).dollars)
                            .font(.system(.title, design: .serif, weight: .semibold)).monospacedDigit()
                            .foregroundStyle((last.proposed ?? last.current) < 0 ? Theme.coral : theme.paper)
                    }
                }
            }
            forecastChart(points)
            if activePreview != nil {
                HStack(spacing: 16) {
                    Label("Current", systemImage: "line.horizontal.3").foregroundStyle(.secondary)
                    Label("Proposed", systemImage: "line.diagonal").foregroundStyle(theme.highlight)
                    Label("Lower than current", systemImage: "circle.fill").foregroundStyle(Theme.coral)
                }
                .font(.caption)
            }
            if let point = points.first(where: { $0.date == focusedDay }) {
                HStack {
                    Text(Dates.label(point.date)).fontWeight(.semibold)
                    Spacer()
                    Text(point.current.dollars).monospacedDigit()
                    if let proposed = point.proposed {
                        Text("→").foregroundStyle(.secondary)
                        Text(proposed.dollars).monospacedDigit().foregroundStyle(theme.highlight)
                    }
                }
                .font(.caption)
            } else {
                Text("Click the forecast to see that day’s scheduled items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .foregroundStyle(theme.paper)
        .background(theme.cover, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(theme.highlight.opacity(0.28)).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
    }

    private func forecastChart(_ points: [ForecastPoint]) -> some View {
        Chart {
            ForEach(points) { point in
                LineMark(x: .value("Day", point.day), y: .value("Cash", point.current),
                         series: .value("Series", "Current"))
                    .foregroundStyle(activePreview == nil ? theme.highlight : Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: activePreview == nil ? [] : [5, 4]))
                if activePreview == nil {
                    PointMark(x: .value("Day", point.day), y: .value("Cash", point.current))
                        .foregroundStyle(point.current < 0 ? Theme.coral : theme.paper)
                        .symbolSize(point.date == focusedDay ? 65 : 24)
                }
                if let proposed = point.proposed {
                    LineMark(x: .value("Day", point.day), y: .value("Cash", proposed),
                             series: .value("Series", "Proposed"))
                        .foregroundStyle(theme.highlight)
                        .lineStyle(StrokeStyle(lineWidth: 3))
                    if abs(proposed - point.current) >= 0.005 {
                        PointMark(x: .value("Day", point.day), y: .value("Cash", proposed))
                            .foregroundStyle(proposed > point.current ? Theme.positive : Theme.coral)
                            .symbolSize(18)
                    }
                }
            }
            if let point = points.first(where: { $0.date == focusedDay }) {
                RuleMark(x: .value("Selected day", point.day))
                    .foregroundStyle(.secondary.opacity(0.55))
            }
        }
        .chartXAxis { AxisMarks(values: axisDates(for: points)) { _ in
            AxisValueLabel(format: .dateTime.month(.abbreviated).day())
        } }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { event in
                        guard let plotFrame = proxy.plotFrame else { return }
                        let plot = geometry[plotFrame]
                        guard plot.contains(event.location),
                              let date = proxy.value(atX: event.location.x - plot.minX, as: Date.self),
                              let nearest = points.min(by: {
                                  abs($0.day.timeIntervalSince(date)) < abs($1.day.timeIntervalSince(date))
                              }) else { return }
                        focus(nearest.date)
                    })
            }
        }
        .frame(height: 152)
        .accessibilityLabel(activePreview == nil ? "Projected weekly cash" : "Current and proposed cash forecast")
    }

    private var activity: some View {
        let rows = self.rows
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(focusedDay.map { Dates.label($0) } ?? "This week’s items").font(.system(.title3,design:.serif,weight:.semibold))
                Spacer()
                if focusedDay != nil {
                    Button("Show week") { focusedDay = nil }.controlSize(.small)
                } else {
                    Text(week.label).font(.caption).foregroundStyle(.secondary)
                }
                if !rows.isEmpty { activitySort }
            }
            if rows.isEmpty {
                ContentUnavailableView("No scheduled items", systemImage: "calendar")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(rows) { row in
                            Button {
                                selectedID = row.id
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: row.payment.completed ? "checkmark" : row.amount > 0 ? "arrow.down.left" : "arrow.up.right")
                                        .font(.caption.bold()).frame(width: 26, height: 26)
                                        .foregroundStyle(row.amount > 0 ? Theme.positive : theme.accent)
                                        .background(theme.accent.opacity(0.10), in: Circle()).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(row.name).font(.subheadline.weight(.medium))
                                        Text("\(Dates.label(row.date)) · \(row.status)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(row.amount.dollars).font(.subheadline.weight(.semibold)).monospacedDigit()
                                        .foregroundStyle(row.amount > 0 ? Theme.positive : .primary)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .buttonStyle(MacLedgerRowStyle(selected: selectedID == row.id))
                            .accessibilityHint("Opens payment details")
                        }
                    }.padding(.vertical, 2)
                }
                .accessibilityLabel("Scheduled calendar items")
                .disabled(applying)
            }
        }
    }

    private var activitySort: some View {
        Menu {
            Picker("Sort by", selection: $sortField) {
                ForEach(SortField.allCases) { field in Text(field.rawValue).tag(field) }
            }
            Divider()
            Picker("Order", selection: $sortOrder) {
                Text("Ascending").tag(SortOrder.forward)
                Text("Descending").tag(SortOrder.reverse)
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .fixedSize()
        .disabled(applying)
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let row = selection {
                    Text("Occurrence").font(.subheadline).foregroundStyle(.secondary)
                    Text(row.name).font(.title2.bold())
                    Text(row.amount.dollars).font(.title.monospacedDigit())
                    LabeledContent("Scheduled", value: Dates.label(row.date))
                    LabeledContent("Status", value: row.status)
                    if let notes = row.payment.notes, !notes.isEmpty {
                        Text(notes).font(.callout).foregroundStyle(.secondary)
                    }
                    if row.payment.canComplete {
                        Button(row.payment.completed ? "Mark unpaid" : "Mark paid",
                               systemImage: row.payment.completed ? "arrow.uturn.backward" : "checkmark.circle") {
                            Task { await store.toggle(row.payment) }
                        }
                        .disabled(!canEdit)
                    }
                    Button("Edit occurrence…", systemImage: "pencil") { editing = row.payment }
                        .disabled(!canEdit)
                    if row.amount < 0 && !row.payment.isReconciliation && !row.payment.completed && snapshot?.viewOnly == false && !store.demo {
                        Divider()
                        dateEditor(for: row)
                    }
                } else {
                    ContentUnavailableView("Select an item", systemImage: "sidebar.right",
                                           description: Text("View details, mark it paid, or preview a different date."))
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func dateEditor(for row: WeekPayment) -> some View {
        Text("Preview a new date").font(.headline)
        if let first = calendarDays.first, let last = calendarDays.last {
            DatePicker("Payment date", selection: Binding(
                get: { proposedDate ?? Dates.date(row.date) },
                set: { proposedDate = $0 }
            ), in: Dates.date(first.date)...Dates.date(last.date), displayedComponents: .date)
            .disabled(!canEdit)
        }
        if let preview = activePreview {
            let impact = preview.impact
            LabeledContent("Lowest projected cash") {
                Text("\(impact["lowestBefore"].number.dollars) → \(impact["lowestAfter"].number.dollars)")
                    .monospacedDigit()
            }
            LabeledContent("Days below $0") {
                Text("\(Int(impact["negativeBefore"].number)) → \(Int(impact["negativeAfter"].number))")
            }
            Text("Across the remaining forecast").font(.caption).foregroundStyle(.secondary)
        } else if draft != nil && error == nil {
            ProgressView("Updating forecast…").controlSize(.small)
        }
        if let error {
            Text(error).font(.callout).foregroundStyle(Theme.coral)
        }
        if let draft {
            HStack {
                Button("Cancel") { proposedDate = nil; preview = nil; error = nil }.disabled(applying)
                Button("Save") {
                    Task {
                        if let activePreview { await save(activePreview) }
                        else { await loadPreview(draft) }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canEdit || (activePreview == nil && error == nil))
            }
        }
    }

    private func focus(_ date: String) {
        guard !applying else { return }
        focusedDay = date
        if draft == nil {
            selectedID = calendarDays.first { $0.date == date }?.items.first?.id
        }
    }

    @MainActor private func loadPreview(_ candidate: MoveDraft?) async {
        guard candidate == draft else { return }
        preview = nil
        error = nil
        guard let candidate else { return }
        do {
            try await Task.sleep(for: .milliseconds(280))
            try Task.checkCancellation()
            var payload = candidate.payload
            payload["includeForecast"] = true
            let response = try await store.json("api/mobile/occurrence-preview", body: payload)
            guard !Task.isCancelled, candidate == draft else { return }
            guard let result = MovePreview(draft: candidate, response: response) else {
                throw APIError.message("Could not load the forecast comparison.")
            }
            preview = result
        } catch {
            guard !Task.isCancelled, candidate == draft else { return }
            if case APIError.conflict = error {
                await store.refresh()
                guard candidate == draft, !Task.isCancelled else { return }
            }
            self.error = error.localizedDescription
        }
    }

    @MainActor private func save(_ preview: MovePreview) async {
        guard canEdit, preview.draft == draft else { return }
        applying = true
        defer { applying = false }
        var payload = preview.draft.payload
        payload["fingerprint"] = preview.fingerprint
        do {
            try await store.mutate("occurrence", values: payload)
            proposedDate = nil
            self.preview = nil
            focusedDay = week.contains(preview.draft.date) ? nil : preview.draft.date
            selectedID = preview.draft.id
            store.notice = "Payment moved to \(Dates.label(preview.draft.date))"
        } catch {
            self.preview = nil
            await store.refresh()
            if preview.draft == draft {
                await loadPreview(preview.draft)
                if activePreview == nil && self.error == nil { self.error = error.localizedDescription }
            }
        }
    }
}
