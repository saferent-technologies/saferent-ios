//
//  Fonts.swift
//  SafeRent
//
//  Inter (regular / medium) and Plus Jakarta Sans ExtraBold, the same files as Android.
//  Registered at launch from the bundle, so no Info.plist "Fonts provided by application" entry is needed.
//

import SwiftUI
import CoreText

enum AppFonts {
    static let interRegular = "Inter24pt-Regular"
    static let interMedium = "Inter24pt-Medium"
    static let jakartaExtraBold = "PlusJakartaSans-ExtraBold"

    /// Call once at launch.
    static func register() {
        for file in ["inter_regular", "inter_medium", "plus_jakarta_sans_extrabold"] {
            guard let url = Bundle.main.url(forResource: file, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension Font {
    /// Inter. `.medium` / `.semibold` / `.bold` use Inter Medium (the only heavier Inter we ship, like Android).
    static func inter(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        let name = weight == .regular || weight == .light ? AppFonts.interRegular : AppFonts.interMedium
        return .custom(name, size: size, relativeTo: style)
    }

    /// Plus Jakarta Sans ExtraBold (titles).
    static func jakarta(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(AppFonts.jakartaExtraBold, size: size, relativeTo: style)
    }
}
