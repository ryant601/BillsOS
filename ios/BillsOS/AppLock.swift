import SwiftUI
import LocalAuthentication

struct SparedayOpening: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showing = true
    @State private var settled = false
    var skip = false

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(showing && !skip)
            .overlay {
                if showing && !skip {
                    ZStack {
                        AppBackground()
                        Text("Spareday")
                            .font(.system(size: 44, weight: .semibold, design: .serif))
                            .tracking(settled || reduceMotion ? 0 : 3)
                            .opacity(settled || reduceMotion ? 1 : 0.25)
                            .offset(y: settled || reduceMotion ? 0 : 9)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .transition(.opacity)
                }
            }
            .task {
                guard showing, !skip else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.85)) { settled = true }
                do { try await Task.sleep(for: .milliseconds(reduceMotion ? 2000 : 1750)) }
                catch { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { showing = false }
            }
    }
}

struct AppLockView<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var store: BillsStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("billsos-app-lock") private var enabled = false
    @State private var unlocked = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        Group {
            if !enabled || unlocked || store.demo { unlockedContent }
            else {
                ZStack {
                    AppBackground().ignoresSafeArea()
                    VStack(spacing:24) {
                        Image("SparedayMark").resizable().frame(width:82,height:82).clipShape(RoundedRectangle(cornerRadius:18,style:.continuous)).accessibilityHidden(true)
                        Text("Spareday is locked").font(.sparedayHeading(.title))
                        Button("Unlock",systemImage:PlatformPrivacy.unlockIcon) { Task { await unlock() } }.buttonStyle(.borderedProminent).disabled(busy)
                        if let message { Text(message).font(.footnote).multilineTextAlignment(.center) }
                        Button("Sign out") { Task { await store.logout() } }
                    }.padding(28)
                }
            }
        }.task {
            #if os(macOS)
            let verified = store.justVerifiedLogin
            store.justVerifiedLogin = false
            if verified && phase == .active { unlocked = true; return }
            guard phase == .active else { return }
            #endif
            if enabled { await unlock() }
        }
        .onChange(of:phase) { _, next in
            if next == .background || (PlatformPrivacy.lockOnInactive && next == .inactive && !busy) { unlocked = false }
            if next == .active && enabled && !unlocked { Task { await unlock() } }
        }
        .onChange(of:enabled) { unlocked = true }
    }
    @ViewBuilder private var unlockedContent: some View {
        content().task(id: phase) {
            guard phase == .active, !store.demo else { return }
            store.refreshLinkedAccounts()
            #if os(macOS)
            guard !store.loading else { return }
            // Give the workspace time to render before an activation refresh.
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            await store.refresh()
            #endif
        }
    }

    @MainActor private func unlock() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { unlocked = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Open your Spareday plan."); message = nil }
        catch { message = "Use \(PlatformPrivacy.unlockMethod) to unlock." }
    }
}
#if os(macOS)
struct ForgetMacLogin: View {
    @AppStorage("macSavedLogin") private var savedLogin = false
    @EnvironmentObject private var store: BillsStore
    @State private var failed = false
    @State private var removing = false

    var body: some View {
        if savedLogin {
            Button("Forget saved login", role: .destructive) {
                removing = true
                Task {
                    failed = !(await store.forgetLogin())
                    removing = false
                }
            }.disabled(removing || store.readingLogin || store.loading)
            if failed { Text("Keychain couldn’t remove the login. Try again.").foregroundStyle(Theme.coral) }
        }
    }
}
#endif

struct AppLockSettings: View {
    @AppStorage("billsos-app-lock") private var enabled = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Toggle("Require \(PlatformPrivacy.unlockMethod)",isOn:Binding(get:{enabled},set:{ next in
                guard !busy else { return }; busy = true
                Task { do {
                    if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:next ? "Protect Spareday when you leave the app." : "Turn off the Spareday app lock.") { enabled = next; message = nil }
                } catch { message = "The lock setting was not changed." }; busy = false }
            })).disabled(busy)
            Text("Locks when you leave the app. Notification previews have separate system settings.").font(.caption).foregroundStyle(.secondary)
            #if os(macOS)
            ForgetMacLogin()
            #endif
            if let message { Text(message).font(.caption) }
        }
    }
}

enum PlatformPrivacy {
    static var unlockIcon: String {
        #if os(macOS)
        "touchid"
        #else
        "faceid"
        #endif
    }
    static var unlockMethod: String {
        #if os(macOS)
        "Touch ID or your Mac password"
        #else
        "Face ID or your iPhone passcode"
        #endif
    }
    static var lockOnInactive: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
}
