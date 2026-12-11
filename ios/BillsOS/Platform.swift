import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum BillsKeyboard: Equatable { case decimalPad, URL }
enum BillsCapitalization: Equatable { case never, words }
extension View {
    @ViewBuilder func billsTitleStyle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    @ViewBuilder func billsKeyboard(_ kind: BillsKeyboard) -> some View {
        #if os(iOS)
        keyboardType(kind == .URL ? .URL : .decimalPad)
        #else
        self
        #endif
    }
    @ViewBuilder func billsCapitalization(_ mode: BillsCapitalization) -> some View {
        #if os(iOS)
        textInputAutocapitalization(mode == .words ? .words : .never)
        #else
        self
        #endif
    }
    @ViewBuilder func billsSheetSize(_ enabled: Bool = true) -> some View {
        #if os(macOS)
        if enabled { frame(minWidth:560,idealWidth:680,minHeight:460,idealHeight:640) } else { self }
        #else
        self
        #endif
    }
}
extension ToolbarItemPlacement {
    static var billsTrailing: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .topBarTrailing
        #endif
    }
}
@MainActor enum PlatformBrowser {
    static var returnPlatform: String {
        #if os(macOS)
        "mac"
        #else
        "ios"
        #endif
    }
    static func open(_ url: URL) async -> Bool {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        await UIApplication.shared.open(url)
        #endif
    }
}

// Navigation rows displayed in dashboard panels, outside a native List.
struct PanelNavigationLink<Destination: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 10) {
                Label(title, systemImage: systemImage)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
