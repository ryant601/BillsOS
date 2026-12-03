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
