import SwiftUI

private struct MacCalendarRow: Identifiable {
    let date: String
    let payment: Payment?
    let ending: Double
    var id: String { date+"|"+(payment?.id ?? "empty") }
}
struct MacCalendarView: View {
    @EnvironmentObject private var store: BillsStore
    @ObservedObject private var route = NotificationRoute.shared
    @State private var month = ""
    @State private var search = ""
    @State private var unpaidOnly = false
    @State private var selected: String?
    @State private var editing: Payment?
    private var months: [String] { Array(Set((store.snapshot?.days ?? []).map { String($0.date.prefix(7)) })).sorted() }
    private var days: [CashDay] { (store.snapshot?.days ?? []).filter { $0.date.hasPrefix(month) } }
    private var rows: [MacCalendarRow] {
        let scope = search.isEmpty ? days : store.snapshot?.days ?? []
        return scope.flatMap { day -> [MacCalendarRow] in
            if day.items.isEmpty { return search.isEmpty ? [MacCalendarRow(date:day.date,payment:nil,ending:day.ending)] : [] }
            return day.items.filter { (!unpaidOnly || !$0.completed) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }.map { MacCalendarRow(date:day.date,payment:$0,ending:day.ending) }
        }
    }
    private var selection: MacCalendarRow? { rows.first { $0.id == selected } }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                HStack(spacing:24) {
                    Picker("Month",selection:$month) { ForEach(months,id:\.self) { Text(Dates.monthLabel($0)).tag($0) } }.frame(width:260)
                    Toggle("Unpaid only",isOn:$unpaidOnly).toggleStyle(.checkbox)
                    Spacer()
                    if let last = days.last { VStack(alignment:.trailing) { Text("MONTH-END FORECAST").font(.caption).foregroundStyle(.secondary); Text(last.ending.dollars).font(.title2.bold()).foregroundStyle(last.ending < 0 ? Theme.coral : Theme.positive) } }
                }.padding(20)
                StatusBanner().padding(.horizontal,20)
                if !days.isEmpty { CashChart(days:days,floor:store.workspace["floor"] == .null ? 950 : store.workspace["floor"].number).padding(.horizontal,20).padding(.bottom,16) }
                if !search.isEmpty { Text("Search results across all forecast months").font(.caption).foregroundStyle(.secondary).padding(8) }
                GeometryReader { area in
                    if area.size.width >= 1000 {
                        HSplitView { calendarTable.frame(minWidth:610); inspector.frame(minWidth:270,idealWidth:300,maxWidth:370) }
                    } else {
                        VSplitView {
                            calendarTable.frame(minHeight:140)
                            if selection != nil { inspector.frame(minHeight:120,idealHeight:160,maxHeight:220) }
                        }
                    }
                }
            }.background(AppBackground()).navigationTitle("Calendar").searchable(text:$search,prompt:"Search all calendar items")
            .toolbar { ToolbarItemGroup(placement:.primaryAction) { NavigationLink { PaymentDayView() } label: { Label("Find a day",systemImage:"calendar.badge.plus") }; NavigationLink { SuggestionsView() } label: { Label("Plan ahead",systemImage:"arrow.triangle.branch") }; AddItemMenu(); Button { Task { await store.refresh() } } label: { Label("Refresh",systemImage:"arrow.clockwise") } } }
            .onAppear { selectMonth(); openRoute() }
            .onChange(of:months) { selectMonth(); openRoute() }
            .onChange(of:route.requestID) { openRoute() }
            .sheet(item:$editing) { OccurrenceEditor(payment:$0).billsSheetSize() }
        }
    }
    private var calendarTable: some View {
        Table(rows,selection:$selected) {
            TableColumn("Date") { Text(Dates.label($0.date)).font(.callout) }.width(min:115,ideal:135)
            TableColumn("Paid") { row in
                if let item = row.payment, item.canComplete {
                    Button { Task { await store.toggle(item) } } label: { Image(systemName:item.completed ? "checkmark.circle.fill" : "circle").foregroundStyle(item.completed ? Theme.positive : .secondary) }.buttonStyle(.plain).disabled(store.demo || store.snapshot?.viewOnly != false || store.saving != nil).accessibilityLabel((item.completed ? "Mark unpaid: " : "Mark paid: ")+item.name)
                } else { Text("—").foregroundStyle(.secondary) }
            }.width(42)
            TableColumn("Item") { Text($0.payment?.name ?? "No scheduled items").foregroundStyle($0.payment == nil ? .secondary : .primary) }.width(min:180,ideal:260)
            TableColumn("Amount") { row in if let item = row.payment { Text(item.amount.dollars).monospacedDigit().foregroundStyle(item.amount > 0 ? Theme.positive : .primary) } }.width(min:95,ideal:115)
            TableColumn("Day ending") { Text($0.ending.dollars).monospacedDigit().foregroundStyle($0.ending < 0 ? Theme.coral : .primary) }.width(min:105,ideal:125)
        }
    }
    @ViewBuilder private var inspector: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if let row = selection {
                    Text(SpendingFunding.postedDate(row.date)).font(.headline)
                    if let item = row.payment {
                        Text(item.name).font(.title2.bold())
                        Text(abs(item.amount).dollars).font(.system(size:32,weight:.bold)).foregroundStyle(item.amount > 0 ? Theme.positive : .primary)
                        Label(item.completed ? "Marked paid" : item.amount > 0 ? "Expected income" : "Scheduled payment",systemImage:item.completed ? "checkmark.circle" : "calendar")
                        if let notes = item.notes, !notes.isEmpty { Text(notes).foregroundStyle(.secondary) }
                        Button("Edit this occurrence",systemImage:"pencil") { editing = item }.buttonStyle(.borderedProminent).disabled(store.demo || store.snapshot?.viewOnly != false)
                    } else { Text("No scheduled transactions on this date.").foregroundStyle(.secondary) }
                    Divider()
                    MetricLine(label:"Projected day ending",value:row.ending)
                    Text("The forecast includes all scheduled items, even when marked paid. Marking paid does not send money.").font(.caption).foregroundStyle(.secondary)
                } else { ContentUnavailableView("Choose an item",systemImage:"sidebar.right",description:Text("Select a calendar row to see its details and edit it.")) }
            }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func selectMonth() { if !months.contains(month) { let current = String(Dates.today.prefix(7)); month = months.contains(current) ? current : months.first ?? "" } }
    private func openRoute() { if let date = route.date, months.contains(String(date.prefix(7))) { month = String(date.prefix(7)); selected = rows.first { $0.date == date }?.id; route.date = nil } }
}
