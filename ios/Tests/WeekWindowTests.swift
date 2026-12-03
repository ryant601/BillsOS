import Foundation

@main struct WeekWindowTests {
    static func main() {
        let cases = [
            ("2026-12-03T14:00:00Z", "2026-11-29", "2026-12-05"),
            ("2026-12-06T04:59:00Z", "2026-11-29", "2026-12-05"),
            ("2026-12-06T05:00:00Z", "2026-12-06", "2026-12-12"),
            ("2026-12-31T17:00:00Z", "2026-12-27", "2027-01-02"),
            ("2026-03-08T07:01:00Z", "2026-03-08", "2026-03-14"),
            ("2026-11-01T06:01:00Z", "2026-11-01", "2026-11-07"),
            ("2028-02-29T17:00:00Z", "2028-02-27", "2028-03-04")
        ]
        for (instant,start,end) in cases {
            let window = WeekWindow(containing:ISO8601DateFormatter().date(from:instant)!)
            precondition(window.start == start && window.end == end,"Incorrect week for \(instant): \(window.start)–\(window.end)")
            precondition(window.contains(start) && window.contains(end))
            precondition(!window.contains("2025-01-01") && !window.contains("2029-01-01"))
        }
        let window = WeekWindow(containing:ISO8601DateFormatter().date(from:"2026-12-03T14:00:00Z")!)
        precondition(!window.contains("2026-12-06"),"Next week must be excluded")
        precondition(!window.contains("2026-11-28"),"Previous week must be excluded")
        print("Weekly date-window checks passed, including NY midnight, DST, month/year transitions and leap day.")
    }
}
