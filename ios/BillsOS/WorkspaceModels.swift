import Foundation

// Preserve full server planning choices when posting a reviewed scenario back.
enum JSONValue: Codable, Equatable {
    case object([String:JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String:JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .object(let v): try c.encode(v); case .array(let v): try c.encode(v); case .string(let v): try c.encode(v); case .number(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .null: try c.encodeNil() }
    }
    subscript(_ key: String) -> JSONValue { if case .object(let v) = self { return v[key] ?? .null }; return .null }
    var list: [JSONValue] { if case .array(let v) = self { return v }; return [] }
    var text: String { switch self { case .string(let v): return v; case .number(let v): return String(v); default: return "" } }
    var number: Double { if case .number(let v) = self { return v }; return Double(text) ?? 0 }
    var flag: Bool { if case .bool(let v) = self { return v }; return false }
    var any: Any { switch self { case .object(let v): return v.mapValues(\.any); case .array(let v): return v.map(\.any); case .string(let v): return v; case .number(let v): return v; case .bool(let v): return v; case .null: return NSNull() } }
}
extension Dates {
    static func timestamp(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from:iso) ?? ISO8601DateFormatter().date(from:iso)
    }
    static func date(_ iso: String) -> Date {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier:"en_US_POSIX"); formatter.timeZone = TimeZone(identifier:"America/New_York"); formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from:iso) ?? Date()
    }
}

enum CashDetailKind: String { case income, outflow, balance }
struct CashDetailSelection: Identifiable {
    let id = UUID()
    let title: String
    let start: String
    let end: String
    let kind: CashDetailKind
}
struct CashDetailSummary {
    let days: [CashDay]
    let selection: CashDetailSelection
    init(days: [CashDay],selection: CashDetailSelection) {
        self.selection = selection
        self.days = days.filter { $0.date >= selection.start && $0.date <= selection.end }.sorted { $0.date < $1.date }
    }
    private func cents(_ value: Double) -> Int64 { Int64((value * 100).rounded()) }
    var income: Double { Double(days.flatMap(\.items).filter { $0.amount > 0 }.reduce(Int64(0)) { $0+cents($1.amount) }) / 100 }
    var outflow: Double { Double(days.flatMap(\.items).filter { $0.amount < 0 }.reduce(Int64(0)) { $0-cents($1.amount) }) / 100 }
    var opening: Double { days.first?.beginning ?? 0 }
    var ending: Double { days.last?.ending ?? 0 }
    // Opening-balance resets are intentionally not transaction rows in the mobile API.
    var balanceAdjustments: Double { Double(cents(ending)-cents(opening)-cents(income)+cents(outflow)) / 100 }
    var displayedValue: Double { switch selection.kind { case .income: return income; case .outflow: return outflow; case .balance: return ending } }
    func items(on day: CashDay) -> [Payment] {
        day.items.filter { payment in
            switch selection.kind { case .income: return payment.amount > 0; case .outflow: return payment.amount < 0; case .balance: return true }
        }
    }
    var itemDays: [CashDay] { days.filter { !items(on:$0).isEmpty } }
    var itemCount: Int { itemDays.reduce(0) { $0+items(on:$1).count } }
}
