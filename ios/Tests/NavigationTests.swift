import Foundation
@main struct NavigationTests {
    static func main() {
        precondition(AppTab.allCases == [.thisWeek,.calendar,.manage,.debt,.more])
        precondition(Set(AppTab.allCases.map(\.rawValue)).count == 5)
        precondition(AppTab.calendar.rawValue == 1,"Notification and widget destinations retain Calendar")
        precondition(AppTab.more != .manage && AppTab.more != .debt)
        print("Five-tab navigation identifiers and Calendar routing passed.")
    }
}
