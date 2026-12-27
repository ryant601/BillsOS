import Foundation

enum AppTab: Int, CaseIterable { case thisWeek = 0, calendar = 1, spending = 4, reports = 3, manage = 2 }

struct Payment: Codable, Identifiable {
    let id: String
    let name: String
    let amount: Double
    let completed: Bool
    let canComplete: Bool
    var notes: String? = nil
    var date: String? = nil
    var sourceId: String? = nil
    var incomeSource: Bool? = nil
    var canDeleteOccurrence: Bool? = nil
    var isReconciliation: Bool { sourceId?.hasPrefix("balance-intraday-") == true || sourceId == "balance-ending-" + (date ?? String(id.prefix(10))) }
}
struct CashDay: Codable, Identifiable {
    var id: String { date }
    let date: String
    var reconciledIDs: [String]? = nil
    var openingReviewed: Bool? = nil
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
    var sourceVersion: String? = nil
}
struct SessionInfo: Decodable {
    let sharedMember: Bool?
    let authenticated: Bool
    let role: String
}
struct APIMessage: Decodable { let error: String }

extension Double {
    var dollars: String { formatted(.currency(code: "USD")) }
}
enum Dates {
    static let timeZone = TimeZone(identifier:"America/New_York")!
    static var today: String { iso(Date()) }
    static func iso(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.calendar = Calendar(identifier:.gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from:date)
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


struct WeekWindow {
    let start: String
    let end: String
    init(containing date: Date = Date()) {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"America/New_York")!
        let day = calendar.startOfDay(for:date)
        let sunday = calendar.date(byAdding:.day,value:1-calendar.component(.weekday,from:day),to:day)!
        let saturday = calendar.date(byAdding:.day,value:6,to:sunday)!
        start = Dates.iso(sunday)
        end = Dates.iso(saturday)
    }
    func contains(_ date: String) -> Bool { date >= start && date <= end }
    var label: String { "\(Dates.label(start)) – \(Dates.label(end))" }
}

struct SpendingFunding {
    struct DailyGuide {
        let today: Double
        let fullDay: Double?
        let isAfternoon: Bool
    }

    let date: String
    let amount: Double
    static func next(in days: [CashDay],after today: String) -> SpendingFunding? {
        for day in days.filter({ $0.date > today }).sorted(by:{ $0.date < $1.date }) {
            let funding = day.items.filter { !$0.completed && $0.amount < 0 && $0.name.localizedCaseInsensitiveContains("fund") && $0.name.localizedCaseInsensitiveContains("spending") }
            if !funding.isEmpty { return SpendingFunding(date:day.date,amount:funding.reduce(0) { $0 + abs($1.amount) }) }
        }
        return nil
    }
    static func days(from start: String,to end: String) -> Int {
        let parser = ISO8601DateFormatter()
        guard let a = parser.date(from:start+"T12:00:00Z"), let b = parser.date(from:end+"T12:00:00Z") else { return 0 }
        return Int((b.timeIntervalSince(a)/86400).rounded())
    }
    static func rangeLabel(_ start: String,_ end: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let first = formatter.date(from:start), let last = formatter.date(from:end) else {
            return start + " – " + end
        }
        formatter.dateFormat = "MMM d, yyyy"
        let finish = formatter.string(from:last)
        if start == end { return finish }
        if start.prefix(4) == end.prefix(4) { formatter.dateFormat = "MMM d" }
        return formatter.string(from:first) + " – " + finish
    }
    static func postedDate(_ value: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from:value) else { return value }
        formatter.dateFormat = "EEEE, MMM d, yyyy"
        return formatter.string(from:date)
    }
    static func age(of date: String,today: String) -> String {
        let elapsed = days(from:date,to:today)
        return elapsed == 0 ? "Today" : elapsed == 1 ? "Yesterday" : elapsed > 1 ? "\(elapsed) days ago" : "Bank-reported date"
    }
    func dailyGuide(availableCents: Double?, reserve: Double, now: Date, fresh: Bool) -> DailyGuide? {
        let days = Self.days(from: Dates.iso(now), to: date)
        guard fresh, let availableCents, availableCents.isFinite, reserve.isFinite, days > 0 else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Dates.timeZone
        let isAfternoon = calendar.component(.hour, from: now) >= 12
        let todayWeight = isAfternoon ? 0.5 : 1.0
        let spendableCents = max(0, availableCents - max(0, reserve) * 100)
        let fullDayCents = spendableCents / (Double(days - 1) + todayWeight)
        return DailyGuide(today: floor(fullDayCents * todayWeight) / 100,
                          fullDay: days > 1 ? floor(fullDayCents) / 100 : nil,
                          isAfternoon: isAfternoon)
    }
}

// A cancelled read leaves the last successful snapshot intact. A write may
// already have reached the server, so never imply that retrying it is safe.
enum RequestFeedback {
    static func cancelled(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let failure = error as NSError
        return failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled
    }

    static func refresh(_ error: Error) -> String? {
        guard !Task.isCancelled, !cancelled(error) else { return nil }
        return message(error)
    }

    static func message(_ error: Error) -> String {
        if cancelled(error) { return "The request was interrupted. Check for changes before trying again." }
        if let url = error as? URLError {
            switch url.code {
            case .timedOut: return "The request timed out. Refresh to check the latest information."
            case .notConnectedToInternet: return "You’re offline. Reconnect and refresh."
            default: return "Couldn’t reach Spareday. Check your connection and refresh."
            }
        }
        if let description = (error as? LocalizedError)?.errorDescription, !description.isEmpty {
            return description
        }
        if let explanation = (error as NSError).userInfo[NSLocalizedDescriptionKey] as? String,
           !explanation.isEmpty, !explanation.contains("Swift.") { return explanation }
        return "Spareday couldn’t complete the request. Refresh and try again."
    }
}

extension Payment {
    var adjustmentCategory: String? {
        guard sourceId?.hasPrefix("balance-intraday-bank-") == true else { return nil }
        if amount < 0 { return "Other charges" }
        return name.hasPrefix("Delivery income ·") ? "Delivery income" : "Other income"
    }

    var isDailyGroup: Bool { sourceId == "balance-intraday-group" }
    func matchesCalendarSearch(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) ||
            (isDailyGroup && notes?.localizedCaseInsensitiveContains(query) == true)
    }
}

extension CashDay {
    // Only group the display rows. Forecast and reconciliation always use the original items.
    var calendarItems: [Payment] {
        var result = items.filter { $0.adjustmentCategory == nil }
        for category in ["Delivery income", "Other income", "Other charges"] {
            let members = items.filter { $0.adjustmentCategory == category }
            guard !members.isEmpty else { continue }
            let cents = members.reduce(0) { $0 + Int(($1.amount * 100).rounded()) }
            result.append(Payment(id:date+"|group|"+category,name:"\(category) (\(members.count))",
                amount:Double(cents)/100,completed:false,canComplete:false,
                notes:members.map(\.name).joined(separator:"\n"),date:date,sourceId:"balance-intraday-group"))
        }
        return result
    }
}
