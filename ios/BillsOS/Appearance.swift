import SwiftUI
import UIKit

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
    private static func adaptive(light: UIColor,dark: UIColor) -> Color {
        Color(UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
    static let mint = adaptive(light:UIColor(red:0.015,green:0.37,blue:0.30,alpha:1),dark:UIColor(red:0.43,green:0.89,blue:0.72,alpha:1))
    static let coral = adaptive(light:UIColor(red:0.66,green:0.22,blue:0.11,alpha:1),dark:UIColor(red:1,green:0.55,blue:0.40,alpha:1))
    static let panel = adaptive(light:UIColor.white.withAlphaComponent(0.92),dark:UIColor.white.withAlphaComponent(0.07))
    static let border = adaptive(light:UIColor(red:0.035,green:0.20,blue:0.18,alpha:0.13),dark:UIColor.white.withAlphaComponent(0.12))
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
