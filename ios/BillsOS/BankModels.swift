import Foundation

enum BankLinkValidation {
    static func hostedURL(_ raw: String) -> URL? {
        guard let url = URL(string:raw), url.scheme == "https", url.host == "secure.plaid.com", url.user == nil, url.password == nil, url.port == nil, url.fragment == nil else { return nil }
        return url
    }
    static func matches(_ url: URL,session: String,state: String) -> Bool {
        guard url.scheme == "billsos", url.host == "bank-link-complete", url.path.isEmpty, url.user == nil, url.password == nil, url.port == nil, url.fragment == nil, let parts = URLComponents(url:url,resolvingAgainstBaseURL:false), let query = parts.queryItems, query.count == 2 else { return false }
        return query.filter { $0.name == "session" && $0.value == session }.count == 1 && query.filter { $0.name == "state" && $0.value == state }.count == 1
    }
}
