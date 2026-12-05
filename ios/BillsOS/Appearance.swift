import SwiftUI
#if os(macOS)
import AppKit
private typealias AppearanceColor = NSColor
#else
import UIKit
private typealias AppearanceColor = UIColor
#endif

enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self { case .light: return .light; case .dark: return .dark; case .system: return nil }
    }
}
enum Theme {
    static let navy = Color(red:0.035,green:0.075,blue:0.12)
    static let teal = Color(red:0.025,green:0.23,blue:0.21)
    private static func rgba(_ r: CGFloat,_ g: CGFloat,_ b: CGFloat,_ a: CGFloat = 1) -> AppearanceColor {
        #if os(macOS)
        NSColor(srgbRed:r,green:g,blue:b,alpha:a)
        #else
        UIColor(red:r,green:g,blue:b,alpha:a)
        #endif
    }
    private static func adaptive(light: AppearanceColor,dark: AppearanceColor) -> Color {
        #if os(macOS)
        Color(nsColor:NSColor(name:nil) { appearance in appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light })
        #else
        Color(UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
        #endif
    }
    static let mint = adaptive(light:rgba(0.015,0.37,0.30),dark:rgba(0.43,0.89,0.72))
    static let coral = adaptive(light:rgba(0.66,0.22,0.11),dark:rgba(1,0.55,0.40))
    static let panel = adaptive(light:AppearanceColor.white.withAlphaComponent(0.92),dark:AppearanceColor.white.withAlphaComponent(0.07))
    static let border = adaptive(light:rgba(0.035,0.20,0.18,0.13),dark:AppearanceColor.white.withAlphaComponent(0.12))
    static var background: some View { AppBackground() }
}
private struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors: [Color] = scheme == .dark ? [Theme.navy,Theme.teal] : [Color(red:0.97,green:0.98,blue:0.975),Color(red:0.89,green:0.95,blue:0.925)]
        LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()
    }
}
struct AppearancePicker: View {
    @AppStorage("billsos-appearance") private var appearance = AppAppearance.dark.rawValue
    var body: some View {
        Section {
            Label("Appearance",systemImage:"circle.lefthalf.filled")
            Picker("Appearance",selection:$appearance) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
            }.pickerStyle(.segmented)
            .accessibilityHint("System follows your iPhone’s Light or Dark appearance.")
        } footer: { Text("Choose a look, or follow your iPhone’s appearance.") }
    }
}
