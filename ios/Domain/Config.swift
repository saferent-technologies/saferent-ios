//
//  Config.swift
//  SafeRent
//
//  GET api/v1/app/config (public, ETag). Saved on the phone and read from there; the network only
//  refreshes it. Every field has a default, so a missing field never breaks anything (Android ConfigDtos).
//

import Foundation

struct AuthSettings {
    var otpResendSeconds = 60
    var otpMaxAttempts = 5
    /// Ask for demographics (name, etc.) after sign-in.
    var showDemographics = true
    /// User may skip the demographics step.
    var demographicsSkippable = true
}

struct LegalSettings {
    var privacyPolicyUrl = ""
    var termsUrl = ""
    var termsVersion = "2026-11-01"
    var privacyVersion = "2026-11-01"
}

struct SplashSettings {
    var version = "1.0"
    var enabled = true
    var title = "SafeRent"
    var description = "Verified homes. Honest renting."
    var lightLogoUrl = ""
    var darkLogoUrl = ""
    var minDurationMs = 1500
}

struct OnboardingScreenSettings {
    var id = ""
    var title = ""
    var description = ""
    var buttonText = "Next"
    /// NONE | IMAGE | VIDEO | LOTTIE
    var mediaType = "NONE"
    var imageUrl = ""
    var videoUrl = ""
    var lottieUrl = ""
}

struct OnboardingSettings {
    var version = "1.0"
    var enabled = true
    var showOnce = true
    var skippable = true
    var skipButtonText = "Skip"
    var screens: [OnboardingScreenSettings] = []
}

struct SupportSettings {
    var email = "support@saferenttechnologies.com"
    var phone = ""
    var whatsapp = ""
    var helpCenterUrl = ""
}

struct AppConfig {
    var auth = AuthSettings()
    var legal = LegalSettings()
    var splash = SplashSettings()
    var onboarding = OnboardingSettings()
    var support = SupportSettings()

    static func from(_ d: JSON) -> AppConfig {
        var c = AppConfig()
        if let a = d.obj("auth") {
            c.auth.otpResendSeconds = a.int("otpResendSeconds", 60)
            c.auth.otpMaxAttempts = a.int("otpMaxAttempts", 5)
            c.auth.showDemographics = a.boolOrNil("showDemographics") ?? true
            c.auth.demographicsSkippable = a.boolOrNil("demographicsSkippable") ?? true
        }
        if let l = d.obj("legal") {
            c.legal.privacyPolicyUrl = l.text("privacyPolicyUrl")
            c.legal.termsUrl = l.text("termsUrl")
            c.legal.termsVersion = l.textOrNil("termsVersion") ?? c.legal.termsVersion
            c.legal.privacyVersion = l.textOrNil("privacyVersion") ?? c.legal.privacyVersion
        }
        if let s = d.obj("splash") {
            c.splash.version = s.textOrNil("version") ?? "1.0"
            c.splash.enabled = s.boolOrNil("enabled") ?? true
            c.splash.title = s.textOrNil("title") ?? "SafeRent"
            c.splash.description = s.textOrNil("description") ?? c.splash.description
            c.splash.lightLogoUrl = s.text("lightLogoUrl")
            c.splash.darkLogoUrl = s.text("darkLogoUrl")
            c.splash.minDurationMs = s.int("minDurationMs", 1500)
        }
        if let o = d.obj("onboarding") {
            c.onboarding.version = o.textOrNil("version") ?? "1.0"
            c.onboarding.enabled = o.boolOrNil("enabled") ?? true
            c.onboarding.showOnce = o.boolOrNil("showOnce") ?? true
            c.onboarding.skippable = o.boolOrNil("skippable") ?? true
            c.onboarding.skipButtonText = o.textOrNil("skipButtonText") ?? "Skip"
            c.onboarding.screens = o.arrayAt("screens").map {
                OnboardingScreenSettings(
                    id: $0.text("id"), title: $0.text("title"), description: $0.text("description"),
                    buttonText: $0.text("buttonText"), mediaType: $0.text("mediaType").uppercased(),
                    imageUrl: $0.text("imageUrl"), videoUrl: $0.text("videoUrl"), lottieUrl: $0.text("lottieUrl")
                )
            }
        }
        if let s = d.obj("support") {
            c.support.email = s.textOrNil("email") ?? c.support.email
            c.support.phone = s.text("phone")
            c.support.whatsapp = s.text("whatsapp")
            c.support.helpCenterUrl = s.text("helpCenterUrl")
        }
        return c
    }
}

/// Saved config + refresh with ETag (Android ConfigRepository).
final class ConfigStore {
    static let shared = ConfigStore()

    private(set) var current: AppConfig
    /// True once a config came from the server (now or on an earlier launch).
    private(set) var hasServerConfig: Bool

    private init() {
        if let raw = Prefs.configJSON, let j = JSON.parse(raw) {
            current = AppConfig.from(j)
            hasServerConfig = true
        } else {
            current = AppConfig()
            hasServerConfig = false
        }
    }

    /// GET app/config with the saved ETag; 304 keeps the saved copy. True when a config is available.
    @discardableResult
    func refresh() async -> Bool {
        let etag = hasServerConfig ? Prefs.configETag : nil
        let r = await APIClient.shared.send("GET app/config", "GET", "api/v1/app/config",
                                            headers: etag.map { ["If-None-Match": $0] } ?? [:], noCache: true, timeout: 15)
        switch r {
        case .success(let resp):
            if resp.code == 304 { return true }
            guard resp.data.object != nil else { return hasServerConfig }
            Prefs.configJSON = resp.data.data()
            Prefs.configETag = resp.etag
            current = AppConfig.from(resp.data)
            hasServerConfig = true
            return true
        case .failure:
            return hasServerConfig
        }
    }

    /// First launch: wait for the config (max 20 s) so onboarding etc. start with the server's settings.
    func awaitInitial(maxWait: TimeInterval = 20) async -> Bool {
        if hasServerConfig { Task { await refresh() }; return true }
        let deadline = Date().addingTimeInterval(maxWait)
        while Date() < deadline {
            if await refresh() { return true }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return false
    }
}
