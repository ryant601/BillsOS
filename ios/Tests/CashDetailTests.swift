import Foundation

@main struct CashDetailTests {
    static func main() {
        let grouped = CashDay(date:"2026-12-26",beginning:100,ending:110,items:[
            Payment(id:"a",name:"Bank activity · Fuel",amount:-4.25,completed:false,canComplete:false,sourceId:"balance-intraday-bank-a"),
            Payment(id:"b",name:"Bank activity · Store",amount:-5.75,completed:false,canComplete:false,sourceId:"balance-intraday-bank-b"),
            Payment(id:"c",name:"Bank activity · Refund",amount:5,completed:false,canComplete:false,sourceId:"balance-intraday-bank-c"),
            Payment(id:"d",name:"Delivery income · Shipt",amount:15,completed:false,canComplete:false,sourceId:"balance-intraday-bank-d")
        ])
        precondition(grouped.calendarItems.map(\.name) == ["Delivery income (1)", "Other income (1)", "Other charges (2)"])
        precondition(grouped.calendarItems.map(\.amount) == [15,5,-10])
        precondition(grouped.calendarItems.last?.matchesCalendarSearch("fuel") == true)
        precondition(grouped.items.count == 4)
        let first = CashDay(date:"2026-12-03",beginning:2000,ending:3899.99,items:[
            Payment(id:"paid",name:"Paid bill",amount:-500.01,completed:true,canComplete:true),
            Payment(id:"pay",name:"Salary",amount:2400,completed:false,canComplete:true)
        ])
        let second = CashDay(date:"2026-12-04",beginning:3899.99,ending:3299.97,items:[
            Payment(id:"unpaid",name:"Unpaid bill",amount:-600.02,completed:false,canComplete:true)
        ])
        let outside = CashDay(date:"2026-12-06",beginning:3299.97,ending:2299.97,items:[Payment(id:"later",name:"Next week",amount:-1000,completed:false,canComplete:true)])
        let outflow = CashDetailSummary(days:[outside,second,first],selection:CashDetailSelection(title:"Outflows",start:"2026-12-03",end:"2026-12-05",kind:.outflow))
        precondition(outflow.displayedValue == 1100.03)
        precondition(outflow.itemCount == 2)
        precondition(outflow.itemDays.map(\.date) == ["2026-12-03","2026-12-04"])
        precondition(outflow.items(on:first).first?.completed == true,"Paid items still count toward projected cash")
        let income = CashDetailSummary(days:[first,second,outside],selection:CashDetailSelection(title:"Income",start:"2026-12-03",end:"2026-12-05",kind:.income))
        precondition(income.displayedValue == 2400 && income.itemCount == 1)
        let balance = CashDetailSummary(days:[first,second],selection:CashDetailSelection(title:"Balance",start:"2026-12-03",end:"2026-12-04",kind:.balance))
        precondition(balance.displayedValue == 3299.97 && balance.balanceAdjustments == 0)
        let reset = CashDay(date:"2026-12-04",beginning:5000,ending:4399.98,items:second.items)
        let adjusted = CashDetailSummary(days:[first,reset],selection:CashDetailSelection(title:"Balance",start:"2026-12-03",end:"2026-12-04",kind:.balance))
        precondition(adjusted.balanceAdjustments == 1100.01,"Balance resets must be disclosed rather than attributed to transactions")
        let empty = CashDetailSummary(days:[first],selection:CashDetailSelection(title:"Empty",start:"2027-01-01",end:"2027-01-02",kind:.outflow))
        precondition(empty.itemCount == 0 && empty.displayedValue == 0)
        print("Cash detail windows, cents, paid items, and balance reconciliation passed.")
    }
}
