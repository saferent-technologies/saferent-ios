//
//  AppColors.swift
//  SafeRent
//
//  Same palette as Android (AuthColors): light = the design, dark = the same layout on a dark canvas.
//  Every colour follows the system light / dark setting by itself.
//

import SwiftUI
import UIKit

extension Color {
    /// Light / dark pair (hex 0xRRGGBB).
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// Android `AuthColors` (AuthPalette) one to one.
enum AppColors {
    static let background = Color(light: 0xFFFFFF, dark: 0x0F1115)
    /// Raised surfaces: selected role card, phone input, active OTP box.
    static let card = Color(light: 0xFFFFFF, dark: 0x1C2028)
    static let ink = Color(light: 0x0F172A, dark: 0xF1F5F9)
    static let body = Color(light: 0x64748B, dark: 0x94A3B8)
    static let muted = Color(light: 0x94A3B8, dark: 0x64748B)
    static let orange = Color(light: 0xE2622B, dark: 0xE2622B)
    static let orangeText = Color(light: 0xE8622A, dark: 0xF0874F)
    static let orangeSoft = Color(light: 0xFDEBDD, dark: 0x3A2216)
    static let surface = Color(light: 0xF1F3F6, dark: 0x171A20)
    static let field = Color(light: 0xF8FAFC, dark: 0x161920)
    static let border = Color(light: 0xE2E8F0, dark: 0x2A2F38)
    static let divider = Color(light: 0xEEF0F3, dark: 0x1F232A)
    static let green = Color(light: 0x15803D, dark: 0x4ADE80)
    static let greenText = Color(light: 0x166534, dark: 0x86EFAC)
    static let greenBg = Color(light: 0xF0FDF4, dark: 0x0F2A1C)
    static let greenBorder = Color(light: 0xBBF7D0, dark: 0x1E4D33)
    static let greenDot = Color(light: 0x22C55E, dark: 0x22C55E)
    static let cream = Color(light: 0xFFFBF5, dark: 0x161920)
    static let creamBorder = Color(light: 0xF5E6D3, dark: 0x2A2F38)
    static let otpFilled = Color(light: 0xFFF7ED, dark: 0x2A1A10)
    static let otpFilledBorder = Color(light: 0xF9D5B4, dark: 0x5C3418)
    static let error = Color(light: 0xDC2626, dark: 0xF87171)
    /// Small dark pills / banners ("You're offline", "Finding your location…") and their text.
    static let toast = Color(light: 0x0F172A, dark: 0x2B313B)
    static let onToast = Color(light: 0xFFFFFF, dark: 0xF1F5F9)
    /// Explore "Amber" (warnings, pending).
    static let amber = Color(hex: 0xB45309)
    static let infoBlue = Color(hex: 0x2563EB)
}

/// Splash design colours (light = orange, dark = near-black).
enum SplashColors {
    static let background = Color(light: 0xE97B36, dark: 0x111317)
    static let title = Color.white
    static let titleAccent = Color(light: 0xFFFFFF, dark: 0xEE9150)
    static let description = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xB4B8BF) : UIColor.white.withAlphaComponent(0.92) })
    static let footer = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x8A8F98) : UIColor.white.withAlphaComponent(0.78) })
}
