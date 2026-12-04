import Foundation
@main struct NavigationTests {
    static func main() {
        precondition(AppTab.allCases == [.thisWeek,.calendar,.spending,.debt,.manage])
        precondition(Set(AppTab.allCases.map(\.rawValue)).count == 5)
        precondition(AppTab.calendar.rawValue == 1,"Notification and widget destinations retain Calendar")
        precondition(AppTab.spending != .manage && AppTab.spending != .debt)
        let days = [CashDay(date:"2026-12-11",beginning:0,ending:0,items:[Payment(id:"fund",name:"Fund Spending Account",amount:-2000,completed:false,canComplete:true)]),CashDay(date:"2026-12-04",beginning:0,ending:0,items:[Payment(id:"today",name:"Fund Spending Account",amount:-2000,completed:false,canComplete:true)])]
        precondition(SpendingFunding.next(in:days,after:"2026-12-04")?.date == "2026-12-11")
        precondition(SpendingFunding.days(from:"2026-03-07",to:"2026-03-09") == 2,"DST must not change the calendar-day count")
        precondition(SpendingFunding.dailyGuide(availableCents:100000,reserve:250,days:7,fresh:true) == 107.14)
        precondition(SpendingFunding.dailyGuide(availableCents:1000,reserve:250,days:7,fresh:true) == 0)
        precondition(SpendingFunding.dailyGuide(availableCents:nil,reserve:0,days:7,fresh:true) == nil)
        precondition(SpendingFunding.dailyGuide(availableCents:100000,reserve:0,days:7,fresh:false) == nil)
        precondition(SpendingFunding.dailyGuide(availableCents:100000,reserve:0,days:0,fresh:true) == nil)
        precondition(SpendingFunding.postedDate("2026-12-04") == "Friday, Dec 4, 2026")
        precondition(SpendingFunding.age(of:"2026-12-04",today:"2026-12-04") == "Today")
        precondition(SpendingFunding.age(of:"2026-12-03",today:"2026-12-04") == "Yesterday")
        precondition(SpendingFunding.age(of:"2026-03-07",today:"2026-03-09") == "2 days ago")
        print("Five-tab navigation identifiers and Calendar routing passed.")
    }
}
