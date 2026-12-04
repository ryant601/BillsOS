import SwiftUI
import LocalAuthentication

struct AppLockView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("billsos-app-lock") private var enabled = false
    @State private var unlocked = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        Group {
            if !enabled || unlocked || store.demo { content() }
            else {
                ZStack {
                    Theme.background.ignoresSafeArea()
                    VStack(spacing:24) {
                        Image(systemName:"lock.shield").font(.system(size:48)).foregroundStyle(Theme.mint)
                        Text("BillsOS is locked").font(.title.bold())
                        Button("Unlock",systemImage:"faceid") { Task { await unlock() } }.buttonStyle(.borderedProminent).disabled(busy)
                        if let message { Text(message).font(.footnote).multilineTextAlignment(.center) }
                        Button("Sign out") { Task { await store.logout() } }
                    }.padding(28)
                }
            }
        }.task { if enabled { await unlock() } }
        .onChange(of:phase) { _, next in
            if next == .background { unlocked = false }
            if next == .active && enabled && !unlocked { Task { await unlock() } }
        }
        .onChange(of:enabled) { unlocked = true }
    }
    @MainActor private func unlock() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { unlocked = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Open your BillsOS plan."); message = nil }
        catch { message = "Use Face ID or your iPhone passcode to unlock." }
    }
}
struct AppLockSettings: View {
    @AppStorage("billsos-app-lock") private var enabled = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Toggle("Require Face ID or passcode",isOn:Binding(get:{enabled},set:{ next in
                guard !busy else { return }; busy = true
                Task { do {
                    if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:next ? "Protect BillsOS when you leave the app." : "Turn off the BillsOS app lock.") { enabled = next; message = nil }
                } catch { message = "The lock setting was not changed." }; busy = false }
            })).disabled(busy)
            Text("Locks when the app enters the background. Widgets and notification previews have separate iPhone settings.").font(.caption).foregroundStyle(.secondary)
            if let message { Text(message).font(.caption) }
        }
    }
}
