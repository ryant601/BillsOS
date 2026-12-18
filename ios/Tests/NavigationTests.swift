import Foundation
@main struct NavigationTests {
    static func main() {
        precondition(AppTab.allCases == [.thisWeek,.calendar,.spending,.reports,.manage])
        precondition(Set(AppTab.allCases.map(\.rawValue)).count == 5)
        precondition(AppTab.calendar.rawValue == 1,"Notification and widget destinations retain Calendar")
        precondition(AppTab.spending != .manage && AppTab.spending != .reports)
        let days = [CashDay(date:"2026-12-11",beginning:0,ending:0,items:[Payment(id:"fund",name:"Fund Spending Account",amount:-2000,completed:false,canComplete:true)]),CashDay(date:"2026-12-04",beginning:0,ending:0,items:[Payment(id:"today",name:"Fund Spending Account",amount:-2000,completed:false,canComplete:true)])]
        precondition(SpendingFunding.next(in:days,after:"2026-12-04")?.date == "2026-12-11")
        precondition(SpendingFunding.days(from:"2026-03-07",to:"2026-03-09") == 2,"DST must not change the calendar-day count")
        precondition(SpendingFunding.rangeLabel("2026-12-11","2026-12-11") == "Dec 11, 2026")
        precondition(SpendingFunding.rangeLabel("2026-11-27","2026-12-10") == "Nov 27 – Dec 10, 2026")
        precondition(SpendingFunding.rangeLabel("2026-12-25","2027-01-07") == "Dec 25, 2026 – Jan 7, 2027")
        testDailyGuide()
        testRequestFeedback()
        precondition(SpendingFunding.postedDate("2026-12-04") == "Friday, Dec 4, 2026")
        precondition(SpendingFunding.age(of:"2026-12-04",today:"2026-12-04") == "Today")
        precondition(SpendingFunding.age(of:"2026-12-03",today:"2026-12-04") == "Yesterday")
        precondition(SpendingFunding.age(of:"2026-03-07",today:"2026-03-09") == "2 days ago")
        print("Five-tab navigation identifiers and Calendar routing passed.")
    }

    static func testRequestFeedback() {
        struct ServiceFailure: LocalizedError {
            var errorDescription: String? { "Reconnect the bank account." }
        }
        let cancellations: [Error] = [CancellationError(), URLError(.cancelled),
                             NSError(domain:NSURLErrorDomain,code:NSURLErrorCancelled)]
        for error in cancellations {
            precondition(RequestFeedback.refresh(error) == nil)
            precondition(RequestFeedback.message(error).contains("interrupted"))
        }
        precondition(RequestFeedback.refresh(ServiceFailure()) == "Reconnect the bank account.")
        precondition(RequestFeedback.refresh(URLError(.timedOut))?.contains("timed out") == true)
        precondition(RequestFeedback.refresh(URLError(.notConnectedToInternet))?.contains("offline") == true)
        precondition(RequestFeedback.refresh(NSError(domain:"other",code:NSURLErrorCancelled)) != nil)
    }

    static func testDailyGuide() {
        let funding = SpendingFunding(date: "2026-12-11", amount: 2000)
        let parser = ISO8601DateFormatter()
        let morning = parser.date(from: "2026-12-08T16:59:59Z")!
        let noon = parser.date(from: "2026-12-08T17:00:00Z")!
        let beforeNoon = funding.dailyGuide(availableCents: 25000, reserve: 100, now: morning, fresh: true)
        precondition(beforeNoon?.isAfternoon == false && beforeNoon?.today == 50 && beforeNoon?.fullDay == 50)
        let afterNoon = funding.dailyGuide(availableCents: 25000, reserve: 100, now: noon, fresh: true)
        precondition(afterNoon?.isAfternoon == true && afterNoon?.today == 30 && afterNoon?.fullDay == 60)

        let oddCents = funding.dailyGuide(availableCents: 103, reserve: 0, now: noon, fresh: true)
        precondition(oddCents?.today == 0.20 && oddCents?.fullDay == 0.41)
        let protectedBalance = funding.dailyGuide(availableCents: 1000, reserve: 250, now: noon, fresh: true)
        precondition(protectedBalance?.today == 0 && protectedBalance?.fullDay == 0)
        precondition(funding.dailyGuide(availableCents: nil, reserve: 0, now: noon, fresh: true) == nil)
        precondition(funding.dailyGuide(availableCents: 100000, reserve: 0, now: noon, fresh: false) == nil)

        let nightBefore = parser.date(from: "2026-12-11T02:00:00Z")!
        let lastDay = funding.dailyGuide(availableCents: 15001, reserve: 0, now: nightBefore, fresh: true)
        precondition(lastDay?.isAfternoon == true && lastDay?.today == 150.01 && lastDay?.fullDay == nil)
        let sameDay = parser.date(from: "2026-12-11T05:00:00Z")!
        precondition(funding.dailyGuide(availableCents: 15000, reserve: 0, now: sameDay, fresh: true) == nil)

        let summerFunding = SpendingFunding(date: "2026-07-17", amount: 2000)
        let summerNoon = parser.date(from: "2026-07-14T16:00:00Z")!
        precondition(summerFunding.dailyGuide(availableCents: 15000, reserve: 0, now: summerNoon, fresh: true)?.today == 30)
    }
}
