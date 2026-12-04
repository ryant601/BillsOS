import Foundation
@main struct BankLinkValidationTests {
    static func main() {
        precondition(BankLinkValidation.hostedURL("https://secure.plaid.com/hl/example") != nil)
        for url in ["http://secure.plaid.com/hl/x","https://secure.plaid.com.evil.test/x","https://user@secure.plaid.com/x","https://secure.plaid.com:8443/x","javascript:alert(1)"] { precondition(BankLinkValidation.hostedURL(url) == nil,url) }
        let good = URL(string:"billsos://bank-link-complete?session=session-one&state=random-state")!
        precondition(BankLinkValidation.matches(good,session:"session-one",state:"random-state"))
        for url in ["billsos://calendar?session=session-one&state=random-state","billsos://bank-link-complete?session=session-one&state=wrong","billsos://bank-link-complete?session=session-one&state=random-state&state=random-state","billsos://bank-link-complete?state=random-state","https://bank-link-complete?session=session-one&state=random-state"] { precondition(!BankLinkValidation.matches(URL(string:url)!,session:"session-one",state:"random-state"),url) }
        print("Bank hosted URL and callback origin/state validation passed.")
    }
}
