//
//  Session.swift
//  SafeRent
//
//  App-wide session events (Android SessionEvents): 401 expired, blocked account, signed out.
//  Screens listen and reset themselves on .signedOut.
//

import Foundation
import Combine
import os

enum SessionEvent: Equatable {
    /// A fresh token was rejected too with an auth error → sign out.
    case expired
    case accountBlocked(AccountBlockedInfo)
    case signedOut
}

final class SessionEvents {
    static let shared = SessionEvents()
    let events = PassthroughSubject<SessionEvent, Never>()
    func emit(_ e: SessionEvent) { events.send(e) }
}

/// Small persistent values (Android DataStore preferences). Nothing personal is stored here.
enum Prefs {
    private static let d = UserDefaults.standard

    static var onboardingCompleted: Bool {
        get { d.bool(forKey: "onboarding_completed") }
        set { d.set(newValue, forKey: "onboarding_completed") }
    }
    static var onboardingVersion: String? {
        get { d.string(forKey: "onboarding_version") }
        set { d.set(newValue, forKey: "onboarding_version") }
    }
    /// Last chosen dashboard (TENANT / LANDLORD).
    static var activeRole: String? {
        get { d.string(forKey: "active_role") }
        set { d.set(newValue, forKey: "active_role") }
    }
    /// Raw config "data" + its ETag (GET app/config).
    static var configJSON: Data? {
        get { d.data(forKey: "config_json") }
        set { d.set(newValue, forKey: "config_json") }
    }
    static var configETag: String? {
        get { d.string(forKey: "config_etag") }
        set { d.set(newValue, forKey: "config_etag") }
    }
    /// Terms version accepted on this phone (info only; the box still starts unticked).
    static var acceptedTermsVersion: String? {
        get { d.string(forKey: "accepted_terms_version") }
        set { d.set(newValue, forKey: "accepted_terms_version") }
    }
    /// Login-screen consent, sent with POST userProfile and cleared after.
    static var loginConsent: LoginConsent? {
        get {
            guard d.bool(forKey: "consent_terms") else { return nil }
            return LoginConsent(termsAccepted: true, whatsappOptIn: d.bool(forKey: "consent_whatsapp"), consentTimeMillis: Int64(d.double(forKey: "consent_time")))
        }
        set {
            if let c = newValue {
                d.set(c.termsAccepted, forKey: "consent_terms")
                d.set(c.whatsappOptIn, forKey: "consent_whatsapp")
                d.set(Double(c.consentTimeMillis), forKey: "consent_time")
            } else {
                d.removeObject(forKey: "consent_terms"); d.removeObject(forKey: "consent_whatsapp"); d.removeObject(forKey: "consent_time")
            }
        }
    }
    /// FCM token the server already has (send again only when it changes).
    static var lastSentFcmToken: String? {
        get { d.string(forKey: "fcm_last_sent") }
        set { d.set(newValue, forKey: "fcm_last_sent") }
    }

    /// Sign-out: everything account-specific goes (onboarding + config stay).
    static func clearAccount() {
        activeRole = nil
        loginConsent = nil
        lastSentFcmToken = nil
    }
}

/// Debug logs only; never phone numbers, names, addresses, tokens, codes or amounts.
enum Log {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SafeRent", category: "SafeRent")
    static func d(_ tag: String, _ message: String) {
        #if DEBUG
        logger.debug("[\(tag, privacy: .public)] \(message, privacy: .public)")
        #endif
    }
    static func w(_ tag: String, _ message: String) {
        #if DEBUG
        logger.warning("[\(tag, privacy: .public)] \(message, privacy: .public)")
        #endif
    }
}

/// App version for API bodies ("1.0").
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    static let platform = "IOS"
}
