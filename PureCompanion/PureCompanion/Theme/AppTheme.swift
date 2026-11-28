import SwiftUI
import UIKit

enum AppTheme {
    /// Adaptive base canvas (#0D0F12 dark / #F5F6F8 light)
    static let background = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x0D / 255.0, green: 0x0F / 255.0, blue: 0x12 / 255.0, alpha: 1.0)
            : UIColor(red: 0xF5 / 255.0, green: 0xF6 / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)
    })

    /// Primary card surface (#15181E dark / #FFFFFF light)
    static let surface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x15 / 255.0, green: 0x18 / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
            : UIColor.white
    })

    /// Secondary recessed control surface
    static let surfaceElevated = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x1C / 255.0, green: 0x20 / 255.0, blue: 0x28 / 255.0, alpha: 1.0)
            : UIColor(red: 0xEC / 255.0, green: 0xEE / 255.0, blue: 0xF2 / 255.0, alpha: 1.0)
    })

    static let border = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.08)
            : UIColor(white: 0.0, alpha: 0.07)
    })

    static let textPrimary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xF3 / 255.0, green: 0xF5 / 255.0, blue: 0xF7 / 255.0, alpha: 1.0)
            : UIColor(red: 0x11 / 255.0, green: 0x14 / 255.0, blue: 0x18 / 255.0, alpha: 1.0)
    })

    static let textSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x8F / 255.0, green: 0x97 / 255.0, blue: 0xA3 / 255.0, alpha: 1.0)
            : UIColor(red: 0x62 / 255.0, green: 0x6A / 255.0, blue: 0x76 / 255.0, alpha: 1.0)
    })

    /// Emerald/teal semantic accent for Unlocked & Ready
    static let unlockedAccent = Color(red: 0x14 / 255.0, green: 0xB8 / 255.0, blue: 0x8A / 255.0)

    /// Warm amber semantic accent for Locked
    static let lockedAccent = Color(red: 0xE8 / 255.0, green: 0x9B / 255.0, blue: 0x2D / 255.0)

    /// Muted slate when disconnected
    static let disconnectedAccent = Color(red: 0x78 / 255.0, green: 0x81 / 255.0, blue: 0x8F / 255.0)

    static func stateAccent(isConnected: Bool, isLocked: Bool) -> Color {
        guard isConnected else { return disconnectedAccent }
        return isLocked ? lockedAccent : unlockedAccent
    }
}

struct OEMCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AppTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(AppTheme.border, lineWidth: 1)
                    )
            )
    }
}

extension View {
    func oemCard(cornerRadius: CGFloat = 20) -> some View {
        modifier(OEMCardModifier(cornerRadius: cornerRadius))
    }
}
