import SwiftUI

public extension Color {
    /// The running timer and the one colored stroke in each chalk drawing.
    static let tallyAccent = Color(light: 0x1B5FBF, dark: 0x6DAAFF)
    static let tallyOnAccent = Color(light: 0xFFFFFF, dark: 0x04122A)
    static let tallyBackground = Color(light: 0xFFFFFF, dark: 0x0C121B)
    static let tallySidebar = Color(light: 0xF5F8FC, dark: 0x070B12)
    static let tallyGrouped = Color(light: 0xEBF0F7, dark: 0x070B12)
    static let tallySurface = Color(light: 0xFFFFFF, dark: 0x131B27)
    static let tallyText = Color(light: 0x111C2B, dark: 0xEDF3FA)
    static let tallySecondary = Color(light: 0x506073, dark: 0x95A4B7)
    static let tallyTertiary = Color(light: 0x5E6E82, dark: 0x8796AA)
    static let tallySeparator = Color(light: 0xD7DFE9, dark: 0x2A3647)
    static let tallyButton = Color(light: 0x14263D, dark: 0xEDF3FA)
    static let tallyOnButton = Color(light: 0xFFFFFF, dark: 0x0C121B)
    static let tallyDisabledButton = Color(light: 0xC9D2DD, dark: 0x3A475A)
    /// The chosen part of a control that offers a few choices.
    static let tallyChoice = Color(light: 0xFFFFFF, dark: 0x3A475A)
    static let tallySelected = Color(light: 0xE5ECF5, dark: 0x1E2A3B)
    static let tallyRunning = Color(light: 0xEFF5FD, dark: 0x101E33)
    static let tallyRaised = Color(light: 0xFFFFFF, dark: 0x1D2838)
    static let tallySuccess = Color(light: 0x1A7A48, dark: 0x45C486)
    static let tallyDanger = Color(light: 0xB42318, dark: 0xFF8577)

    /// Stripes and form groups.
    static let tallyRow = Color(light: 0x111C2B, dark: 0xEDF3FA, lightOpacity: 0.04, darkOpacity: 0.055)
    /// Secondary buttons and resting controls.
    static let tallyFill = Color(light: 0x111C2B, dark: 0xEDF3FA, lightOpacity: 0.075, darkOpacity: 0.11)

    internal init(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        #if os(macOS)
            self.init(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(rgb: dark, alpha: darkOpacity)
                    : NSColor(rgb: light, alpha: lightOpacity)
            })
        #else
            self.init(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(rgb: dark, alpha: darkOpacity)
                    : UIColor(rgb: light, alpha: lightOpacity)
            })
        #endif
    }
}

#if os(macOS)
    private typealias PlatformColor = NSColor
#else
    private typealias PlatformColor = UIColor
#endif

private extension PlatformColor {
    convenience init(rgb: UInt32, alpha: Double) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}
