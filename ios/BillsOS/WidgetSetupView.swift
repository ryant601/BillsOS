import SwiftUI
import UIKit

struct WidgetSetupView: View {
    @EnvironmentObject private var store: BillsStore
    @State private var code = ""
    @State private var message: String?
    var body: some View {
        List {
            Section("Your calendar at a glance") {
                Label("Next payment & this week’s outlook",systemImage:"rectangle.on.rectangle")
                Text("Add the Spareday widget to your Home Screen, then connect it using a short-lived code. The widget can read its summary only; it cannot edit bills or mark payments paid.")
                Text("Widget values may be visible to anyone who can see your Home Screen. Refresh timing is controlled by iOS.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Connect a widget") {
                AsyncAction(title:"Create connection code",disabled:store.demo || store.snapshot?.viewOnly != false) {
                    let answer = try await store.json("api/mobile/widget-link",body:[:]); code = answer["code"].text; message = nil
                }
                if !code.isEmpty {
                    Text(code).font(.body.monospaced()).textSelection(.enabled)
                    Button("Copy code",systemImage:"doc.on.doc") { UIPasteboard.general.setItems([["public.utf8-plain-text":code]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(600)]); message = "Code copied. It expires in 10 minutes." }
                }
                Text("1. Add Spareday from the Home Screen widget gallery.\n2. Hold the widget and choose Edit Widget.\n3. Paste the code into Connection code.\n4. Close the editor and allow time for the summary to load.").font(.footnote)
            }
            Section {
                AsyncAction(title:"Disconnect all widgets",disabled:store.demo || store.snapshot?.viewOnly != false,role:.destructive) { _ = try await store.json("api/mobile/widget-revoke",body:[:]); code = ""; message = "Widget access revoked. Cached summaries disappear when iOS next refreshes them." }
                if let message { Text(message).font(.footnote) }
                Text("Connections expire after 90 days. Create a new code to reconnect. Signing out of the app does not disconnect a separately paired widget.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("Home Screen widget")
    }
}
