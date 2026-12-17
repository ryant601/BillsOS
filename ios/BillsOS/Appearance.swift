import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum SparedayLayout {
    static let tight: CGFloat = 4
    static let compact: CGFloat = 8
    static let gap: CGFloat = 12
    static let section: CGFloat = 16
    static let panelInset: CGFloat = 16
    static let panelRadius: CGFloat = 17
    static let fieldRadius: CGFloat = 12
    static let highlightRadius: CGFloat = 16
}

/// Keep a description and its value together without squeezing either into an ellipsis.
struct SparedayValueRow<Description: View, Value: View>: View {
    @ViewBuilder let description: () -> Description
    @ViewBuilder let value: () -> Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: SparedayLayout.compact) {
                description().fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                value().fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: SparedayLayout.tight) {
                description()
                value()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    static let storageKey = "billsos-appearance"

    case light, dark, system
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self { case .light: return .light; case .dark: return .dark; case .system: return nil }
    }
}

enum AppPalette: String, CaseIterable, Identifiable {
    static let storageKey = "billsos-palette"

    case midnight, coastal, plum, sepia

    var id: String { rawValue }
    var title: String { self == .midnight ? "Evergreen" : rawValue.capitalized }

    func colors(for scheme: ColorScheme) -> PaletteColors {
        switch (self, scheme) {
        case (.midnight, .dark): PaletteColors(start: 0x081A15, end: 0x102B22, accent: 0xA9DFBE, surface: 0xFFF3DB)
        case (.midnight, _):     PaletteColors(start: 0xFFFBF4, end: 0xF5EFE4, accent: 0x104533, surface: 0xFFFCF7)
        case (.coastal, .dark):  PaletteColors(start: 0x0D182A, end: 0x193654, accent: 0x94CAFF, surface: 0xCBEDFF)
        case (.coastal, _):      PaletteColors(start: 0xF6FAFF, end: 0xDFECFC, accent: 0x21568E, surface: 0xF9FCFF)
        case (.plum, .dark):     PaletteColors(start: 0x1D1427, end: 0x3C284C, accent: 0xDDB5FC, surface: 0xF4D6FF)
        case (.plum, _):         PaletteColors(start: 0xFBF7FF, end: 0xEFE3F8, accent: 0x754094, surface: 0xFEFBFF)
        case (.sepia, .dark):    PaletteColors(start: 0x1E1814, end: 0x413124, accent: 0xFFD396, surface: 0xFFE1AF)
        case (.sepia, _):        PaletteColors(start: 0xFFF9EE, end: 0xF4E7D2, accent: 0x804C15, surface: 0xFFFCF5)
        }
    }
}

struct PaletteColors {
    let start: UInt32
    let end: UInt32
    let accent: UInt32
    let surface: UInt32

    var gradient: LinearGradient {
        LinearGradient(colors: [Color(rgb: start), Color(rgb: end)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private extension Color {
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: opacity)
    }

    static func adaptive(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) -> Color {
        #if os(macOS)
        func nativeColor(_ rgb: UInt32, alpha: Double) -> NSColor {
            NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }
        let lightColor = nativeColor(light, alpha: lightOpacity)
        let darkColor = nativeColor(dark, alpha: darkOpacity)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkColor : lightColor
        })
        #else
        func nativeColor(_ rgb: UInt32, alpha: Double) -> UIColor {
            UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }
        let lightColor = nativeColor(light, alpha: lightOpacity)
        let darkColor = nativeColor(dark, alpha: darkOpacity)
        return Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? darkColor : lightColor
        })
        #endif
    }
}

struct Theme {
    static let positive = Color.adaptive(light: 0x07663D, dark: 0x9DE1B4)
    static let coral = Color.adaptive(light: 0xA8381C, dark: 0xFF9B79)

    let palette: AppPalette
    let accent: Color
    let panel: Color
    let border: Color

    init(palette: AppPalette) {
        self.palette = palette
        let light = palette.colors(for: .light)
        let dark = palette.colors(for: .dark)
        accent = .adaptive(light: light.accent, dark: dark.accent)
        panel = .adaptive(light: light.surface, dark: dark.surface, lightOpacity: 0.92, darkOpacity: 0.07)
        border = .adaptive(light: palette == .midnight ? 0x09332E : light.accent, dark: dark.surface,
                           lightOpacity: 0.13, darkOpacity: 0.12)
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(palette: .midnight)
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

struct AppBackground: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        theme.palette.colors(for: scheme).gradient.ignoresSafeArea()
    }
}

private struct EntryFieldSurface: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let colors = theme.palette.colors(for: scheme)
        let shape = RoundedRectangle(cornerRadius: SparedayLayout.fieldRadius, style: .continuous)
        let base = Color(rgb: scheme == .dark ? colors.end : colors.surface)
        let apricot = Color(rgb: 0xD5B77C)
        content
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background {
                shape.fill(base)
                shape.fill(LinearGradient(
                    colors: [theme.accent.opacity(scheme == .dark ? 0.19 : 0.10),
                             apricot.opacity(scheme == .dark ? 0.09 : 0.15)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(theme.accent.opacity(focused || contrast == .increased ? 1 : 0.65),
                                   lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .opacity(enabled ? 1 : 0.65)
    }
}

extension View {
    func sparedayEntryField() -> some View { modifier(EntryFieldSurface()) }
}

extension Font {
    #if os(macOS)
    static func spareday(_ size: CGFloat) -> Font {
        .custom("DMSans-Regular", size: size, relativeTo: .body)
    }
    #endif

    static func sparedayHeading(_ style: Font.TextStyle) -> Font {
        #if os(macOS)
        let size: CGFloat
        switch style {
        case .largeTitle: size = 32
        case .title: size = 28
        case .title2: size = 23
        case .title3: size = 20
        default: size = 16
        }
        return .custom("DMSans-Regular", size: size, relativeTo: style)
        #else
        return .system(style, design: .serif, weight: .semibold)
        #endif
    }
}

#if os(macOS)
extension Notification.Name {
    static let sparedayAppearanceChanged = Notification.Name("Spareday.effectiveAppearanceChanged")
}
#endif

struct AppAppearanceStyle: ViewModifier {
    #if os(macOS)
    @State private var systemScheme: ColorScheme = .light

    @MainActor private func readAppearance() {
        systemScheme = NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? .dark : .light
    }

    @MainActor private func applyAppearance(_ mode: AppAppearance) {
        // Restore AppKit's automatic tracking when leaving an explicit override.
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named:.aqua)
        case .dark: NSApp.appearance = NSAppearance(named:.darkAqua)
        }
        readAppearance()
    }
    #endif
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(AppPalette.storageKey) private var palette = AppPalette.midnight

    func body(content: Content) -> some View {
        let theme = Theme(palette: palette)
        content
            #if os(macOS)
            .font(.spareday(14))
            .formStyle(.grouped)
            #endif
            .environment(\.theme, theme)
            .tint(theme.accent)
            #if os(macOS)
            .environment(\.colorScheme, appearance.colorScheme ?? systemScheme)
            .onChange(of:appearance,initial:true) { _, mode in applyAppearance(mode) }
            .onReceive(NotificationCenter.default.publisher(for:.sparedayAppearanceChanged)) { _ in readAppearance() }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in readAppearance() }
            #else
            .preferredColorScheme(appearance.colorScheme)
            #endif
    }
}

#if os(macOS)
extension Theme {
    // The toolbar, account and weekly summary use the same ink and paper pairing.
    var paper: Color { Color(rgb: palette.colors(for: .dark).surface) }
    var ink: Color { Color(rgb: palette.colors(for: .dark).end) }
    var highlight: Color { Color(rgb: palette.colors(for: .dark).accent) }
    var cover: LinearGradient {
        LinearGradient(colors: [ink, Color(rgb: palette.colors(for: .dark).start)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// A popover can be anchored to a dark summary in a light window. Resolve its
// text, controls and opaque background together, outside the label's styling.
private struct MacPopoverSurface: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let colors = theme.palette.colors(for: scheme)
        let background = Color(rgb: scheme == .dark ? colors.end : colors.surface)
        let detail = Color(rgb: scheme == .dark ? 0xCAD3D7 : 0x475560)
        content
            .foregroundStyle(Color.primary, detail)
            .tint(Color(rgb: colors.accent))
            .background(background.ignoresSafeArea())
    }
}

extension View {
    func sparedayPopoverSurface() -> some View { modifier(MacPopoverSurface()) }
}

struct MacLedgerRowStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected || configuration.isPressed ? theme.accent.opacity(0.15) : theme.panel, in: shape)
            .overlay { shape.strokeBorder(selected ? theme.accent.opacity(0.6) : theme.border).allowsHitTesting(false) }
            .contentShape(shape)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif

struct AppearancePicker: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(AppPalette.storageKey) private var palette = AppPalette.midnight
    @Environment(\.dynamicTypeSize) private var typeSize

    private var appearancePicker: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityHint("System follows this device’s Light or Dark appearance.")
    }

    var body: some View {
        Section {
            if typeSize.isAccessibilitySize {
                appearancePicker.pickerStyle(.menu).labelsHidden().accessibilityLabel("Appearance")
            } else {
                appearancePicker.pickerStyle(.segmented)
            }
        } header: {
            Label("Appearance", systemImage: "circle.lefthalf.filled")
        }

        Section {
            ForEach(AppPalette.allCases) { option in
                Button { palette = option } label: {
                    HStack(spacing: 10) {
                        Text(option.title).foregroundStyle(.primary)
                        Spacer(minLength: 6)
                        PaletteSwatch(colors: option.colors(for: .light))
                        PaletteSwatch(colors: option.colors(for: .dark))
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                            .opacity(palette == option ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(palette == option ? [.isSelected] : [])
            }
        } header: {
            Label("Color palette", systemImage: "paintpalette")
        } footer: {
            Text("Each palette includes a light and dark version.")
        }
    }
}

private struct PaletteSwatch: View {
    let colors: PaletteColors

    var body: some View {
        Capsule()
            .fill(colors.gradient)
            .overlay(alignment: .trailing) {
                Circle().fill(Color(rgb: colors.accent)).frame(width: 11, height: 11).padding(.trailing, 4)
            }
            .overlay(Capsule().strokeBorder(Color(rgb: colors.accent, opacity: 0.3)))
            .frame(width: 30, height: 19)
            .accessibilityHidden(true)
    }
}

struct SparedayBalance: View {
    @Environment(\.theme) private var theme
    let amount: Double
    let date: String

    var low: CashDay? = nil
    var expanded = false
    var showDetails: (() -> Void)? = nil
    var toggleChart: (() -> Void)? = nil

    private var primaryBalance: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Projected balance").font(.headline)
            Text(amount.dollars)
                .font(.sparedayHeading(.largeTitle))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(amount < 0 ? Color(rgb: 0xFFB59F) : Color(rgb: 0xFFF7E9))
            Text("As of " + Dates.label(date)).font(.subheadline)
        }
    }

    private func metric(_ title: String, value: Double, day: String, chart: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Image(systemName: chart ? (expanded ? "chevron.up" : "chevron.down") : "chevron.right")
                    .font(.caption2.bold()).accessibilityHidden(true)
            }
            Text(value.dollars)
                .font(.sparedayHeading(chart ? .title2 : .title))
                .monospacedDigit()
                .foregroundStyle(value < 0 ? Color(rgb: 0xFFB59F) : Color(rgb: 0xFFF7E9))
            Text(Dates.label(day)).font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    var body: some View {
        let dark = theme.palette.colors(for: .dark)
        VStack(alignment: .leading, spacing: 0) {
            if let low, let showDetails, let toggleChart {
                let ending = Button(action: showDetails) {
                    metric("Month-end", value: amount, day: date, chart: false)
                }
                .accessibilityHint("Show month-end cash details")
                let lowest = Button(action: toggleChart) {
                    metric("Monthly low", value: low.ending, day: low.date, chart: true)
                }
                .accessibilityHint(expanded ? "Hide cash outlook chart" : "Show cash outlook chart")
                Text("Projected balances").font(.headline).padding(.bottom, 12)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ending
                        Rectangle().fill(Color.white.opacity(0.22)).frame(width: 1, height: 68)
                        lowest
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        ending
                        Rectangle().fill(Color.white.opacity(0.22)).frame(height: 1)
                        lowest
                    }
                }
                .buttonStyle(.plain)
            } else {
                primaryBalance.accessibilityElement(children: .combine)
            }
        }
        .foregroundStyle(Color(rgb: 0xFFF7E9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(alignment: .trailing) {
            Text("Sp").font(.system(size: 96, weight: .semibold, design: .serif))
                .tracking(-8).foregroundStyle(Color.white.opacity(0.065))
                .padding(.trailing, 22).accessibilityHidden(true)
        }
        .background(LinearGradient(colors: [Color(rgb: theme.palette == .midnight ? 0x124936 : dark.end),
                                            Color(rgb: dark.start)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
