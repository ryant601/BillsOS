import SwiftUI

struct DetailMetricButton: View {
    let label: String
    let value: Double
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                MetricLine(label: label, value: value)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel("\(label), \(value.dollars)")
        .accessibilityHint("Shows the items and dates behind this amount.")
    }
}
struct CashDetailSheet: View {
    @EnvironmentObject private var store: BillsStore
    @Environment(\.dismiss) private var dismiss
    let selection: CashDetailSelection
    private var summary: CashDetailSummary { CashDetailSummary(days:store.snapshot?.days ?? [],selection:selection) }
    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        Panel {
                            Text(selection.start == selection.end ? Dates.label(selection.start) : "\(Dates.label(selection.start)) – \(Dates.label(selection.end))").font(.subheadline).foregroundStyle(.secondary)
                            Text(summary.displayedValue.dollars).font(.largeTitle.bold()).monospacedDigit()
                            Text("\(summary.itemCount) scheduled \(summary.itemCount == 1 ? "item" : "items")").font(.subheadline)
                            if selection.kind == .balance {
                                Divider()
                                MetricLine(label:"Starting cash",value:summary.opening)
                                MetricLine(label:"Income",value:summary.income)
                                MetricLine(label:"Outflows",value:-summary.outflow)
                                if abs(summary.balanceAdjustments) >= 0.005 { MetricLine(label:"Balance adjustments",value:summary.balanceAdjustments) }
                                MetricLine(label:"Projected ending cash",value:summary.ending)
                            }
                            Text("Forecast amounts include items marked paid. Checking an item changes its status, not its cash-flow amount.").font(.caption).foregroundStyle(.secondary)
                        }
                        if summary.itemDays.isEmpty {
                            Text("No scheduled items in this window.").foregroundStyle(.secondary)
                        }
                        ForEach(summary.itemDays) { day in
                            Panel {
                                Text(Dates.label(day.date)).font(.headline)
                                ForEach(summary.items(on:day)) { payment in PaymentRow(payment:payment) }
                            }
                        }
                    }.padding(20)
                }.refreshable { await store.refresh() }
            }.navigationTitle(selection.title).billsTitleStyle()
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
    }
}
