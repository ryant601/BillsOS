import WidgetKit
import SwiftUI
import AppIntents
import Security
import CryptoKit

struct CalendarWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Spareday calendar"
    static var description = IntentDescription("Connect a read-only summary from Spareday → Manage → Settings → Home Screen widget.")
    @Parameter(title:"Connection code",default:"") var connectionCode: String
}
private enum WidgetVault {
    static func query(_ code: String) -> [String:Any] {
        let account = SHA256.hash(data:Data(code.utf8)).map { String(format:"%02x",$0) }.joined()
        return [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"BillsOS.widget",kSecAttrAccount as String:account]
    }
    static func read(_ code: String) -> String? {
        var q = query(code); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    static func save(_ token: String,code: String) -> Bool {
        let q = query(code); SecItemDelete(q as CFDictionary)
        var value = q; value[kSecValueData as String] = Data(token.utf8); value[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(value as CFDictionary,nil) == errSecSuccess
    }
}
struct WidgetSummary: Decodable {
    struct Payment: Decodable { let name: String; let amount: Double; let date: String }
    let updatedAt: String
    let next: Payment?
    let weekEnding: Double?
    let lowest: Double?
}
struct CalendarWidgetEntry: TimelineEntry {
    let date: Date
    let summary: WidgetSummary?
    let message: String
}
struct CalendarWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CalendarWidgetEntry { CalendarWidgetEntry(date:Date(),summary:nil,message:"Next payment & this week’s outlook") }
    func snapshot(for configuration: CalendarWidgetIntent,in context: Context) async -> CalendarWidgetEntry {
        if context.isPreview { return placeholder(in:context) }
        return await load(configuration)
    }
    func timeline(for configuration: CalendarWidgetIntent,in context: Context) async -> Timeline<CalendarWidgetEntry> {
        let entry = await load(configuration)
        let expires = CalendarWidgetEntry(date:Date().addingTimeInterval(3600),summary:nil,message:"Open Spareday for the latest forecast")
        return Timeline(entries:[entry,expires],policy:.after(Date().addingTimeInterval(1800)))
    }
    private func load(_ configuration: CalendarWidgetIntent) async -> CalendarWidgetEntry {
        let code = configuration.connectionCode.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !code.isEmpty else { return CalendarWidgetEntry(date:Date(),summary:nil,message:"Connect in Spareday → Manage → Settings → Home Screen widget") }
        let config = URLSessionConfiguration.ephemeral; config.urlCache = nil; config.httpShouldSetCookies = false; config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        do {
            var token = WidgetVault.read(code)
            if token == nil {
                var request = URLRequest(url:URL(string:"https://billsos-production.up.railway.app/api/widget/connect")!)
                request.httpMethod = "POST"; request.setValue("application/json",forHTTPHeaderField:"Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject:["code":code])
                let (data,response) = try await session.data(for:request)
                guard (response as? HTTPURLResponse)?.statusCode == 200, let object = try JSONSerialization.jsonObject(with:data) as? [String:String], let issued = object["token"], WidgetVault.save(issued,code:code) else { throw URLError(.userAuthenticationRequired) }
                token = issued
            }
            var request = URLRequest(url:URL(string:"https://billsos-production.up.railway.app/api/widget/summary")!)
            request.setValue("Bearer "+(token ?? ""),forHTTPHeaderField:"Authorization")
            let (data,response) = try await session.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.userAuthenticationRequired) }
            let summary = try JSONDecoder().decode(WidgetSummary.self,from:data)
            return CalendarWidgetEntry(date:Date(),summary:summary,message:"")
        } catch {
            return CalendarWidgetEntry(date:Date(),summary:nil,message:"Open Spareday to check your connection or create a new widget code")
        }
    }
}
struct CalendarWidgetView: View {
    let entry: CalendarWidgetEntry
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Spareday").font(.system(.subheadline,design:.serif,weight:.bold)).foregroundStyle(Color(red:1,green:0.95,blue:0.83))
            if let summary = entry.summary {
                if let next = summary.next {
                    Text(next.name).font(.headline).lineLimit(2)
                    Text(next.amount,format:.currency(code:"USD")).bold()
                    Text(next.date).font(.caption).foregroundStyle(.secondary)
                } else { Text("No upcoming unpaid payments").font(.headline) }
                if let ending = summary.weekEnding { Text("Week-end: "+ending.formatted(.currency(code:"USD"))).font(.caption) }
                if let low = summary.lowest { Text("Week’s low: "+low.formatted(.currency(code:"USD"))).font(.caption).foregroundStyle(low < 0 ? .orange : .mint) }
                Text("Updated "+entry.date.formatted(date:.omitted,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
            } else { Text(entry.message).font(.subheadline) }
        }.frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(.white).privacySensitive()
        .containerBackground(for:.widget) { LinearGradient(colors:[Color(red:0.07,green:0.27,blue:0.2),Color(red:0.03,green:0.1,blue:0.08)],startPoint:.topLeading,endPoint:.bottomTrailing) }
        .widgetURL(URL(string:"billsos://calendar"))
    }
}
@main struct BillsOSCalendarWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind:"BillsOSCalendar",intent:CalendarWidgetIntent.self,provider:CalendarWidgetProvider()) { CalendarWidgetView(entry:$0) }
            .configurationDisplayName("Spareday outlook")
            .description("Your next unpaid payment and this week’s projected cash.")
            .supportedFamilies([.systemSmall,.systemMedium])
    }
}
