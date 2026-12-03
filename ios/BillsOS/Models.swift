import Foundation

struct Payment: Codable, Identifiable {
    let id: String
    let name: String
    let amount: Double
    let completed: Bool
    let canComplete: Bool
}
struct CashDay: Codable, Identifiable {
    var id: String { date }
    let date: String
    let beginning: Double
    let ending: Double
    let items: [Payment]
}
struct CalendarSnapshot: Codable {
    let revision: Int
    let generatedAt: String
    let through: String
    let days: [CashDay]
    let viewOnly: Bool
}
struct SessionInfo: Decodable {
    let authenticated: Bool
    let role: String
}
struct APIMessage: Decodable { let error: String }

extension Double {
    var dollars: String { formatted(.currency(code: "USD")) }
}
enum Dates {
    static var today: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
    static func label(_ iso: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: iso) else { return iso }
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date)
    }
    static func monthLabel(_ iso: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: iso + "-01") else { return iso }
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date)
    }
}
extension CalendarSnapshot {
    static let demo = CalendarSnapshot(revision: 0, generatedAt: "Demo", through: "2027-03-31", days: [
        CashDay(date: "2027-03-10", beginning: 2400, ending: 1700, items: [Payment(id: "demo-1", name: "Card payment", amount: -700, completed: false, canComplete: true)]),
        CashDay(date: "2027-03-11", beginning: 1700, ending: 1700, items: []),
        CashDay(date: "2027-03-12", beginning: 1700, ending: 4700, items: [Payment(id: "demo-2", name: "Payday", amount: 3000, completed: false, canComplete: false)]),
        CashDay(date: "2027-03-31", beginning: 4700, ending: 3200, items: [Payment(id: "demo-3", name: "Household bills", amount: -1500, completed: false, canComplete: true)])
    ], viewOnly: true)
}

struct NewItemInput: Encodable {
    let requestId: String
    let kind: String
    let name: String
    let amount: Double
    let date: String
    let category: String
    let payMethod: String
    let notes: String
    var revision: Int = 0
}
