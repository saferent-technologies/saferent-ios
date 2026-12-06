//
//  PhoneAuth.swift
//  SafeRent
//
//  Firebase phone sign-in (Android FirebaseAuthRepository). Wrapped in `#if canImport`, so the project
//  still builds before the Firebase package is added; until then sign-in shows "Firebase isn't set up".
//

import Foundation
import UIKit
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif

/// Phone sign-in failures, with a message that is safe to show.
enum AuthError: Error, Equatable {
    case invalidPhone, invalidCode, codeExpired, tooManyRequests, network, notConfigured, unknown

    var message: String {
        switch self {
        case .invalidPhone: return "Please enter a valid mobile number."
        case .invalidCode: return "That code is incorrect. Please try again."
        case .codeExpired: return "This code has expired. Please request a new one."
        case .tooManyRequests: return "Too many attempts. Please wait a while and try again."
        case .network: return "No internet connection. Please check your network."
        case .notConfigured: return "Sign-in isn't set up in this build yet (Firebase)."
        case .unknown: return "Something went wrong. Please try again."
        }
    }

    /// Firebase Auth error codes (stable integers across SDK versions).
    static func from(_ error: Error) -> AuthError {
        let ns = error as NSError
        switch ns.code {
        case 17042: return .invalidPhone          // invalidPhoneNumber
        case 17043, 17044: return .invalidCode    // missing / invalidVerificationCode
        case 17051: return .codeExpired           // sessionExpired
        case 17010, 17052: return .tooManyRequests // tooManyRequests / quotaExceeded
        case 17020: return .network               // networkError
        default: return ns.domain == NSURLErrorDomain ? .network : .unknown
        }
    }
}

/// Firebase is used only when the package is added AND GoogleService-Info.plist is in the app.
enum FirebaseSetup {
    static var isConfigured = false

    static func configure() {
        #if canImport(FirebaseCore)
        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
            Log.w("SafeRent-Auth", "GoogleService-Info.plist missing → Firebase off")
            return
        }
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        isConfigured = true
        #endif
    }
}

final class PhoneAuth: IDTokenProvider {
    static let shared = PhoneAuth()
    private let tag = "SafeRent-Auth"

    var isSignedIn: Bool {
        #if canImport(FirebaseAuth)
        guard FirebaseSetup.isConfigured else { return false }
        return Auth.auth().currentUser != nil
        #else
        return false
        #endif
    }

    /// Sends the SMS. Returns the verification id. (iOS reads the code into the box by itself: .oneTimeCode.)
    func sendCode(e164 phone: String) async -> Result<String, AuthError> {
        #if canImport(FirebaseAuth)
        guard FirebaseSetup.isConfigured else { return .failure(.notConfigured) }
        return await withCheckedContinuation { cont in
            PhoneAuthProvider.provider().verifyPhoneNumber(phone, uiDelegate: nil) { id, error in
                if let id { cont.resume(returning: .success(id)) } else {
                    cont.resume(returning: .failure(error.map { AuthError.from($0) } ?? .unknown))
                }
            }
        }
        #else
        return .failure(.notConfigured)
        #endif
    }

    func verify(verificationId: String, code: String) async -> Result<Void, AuthError> {
        #if canImport(FirebaseAuth)
        guard FirebaseSetup.isConfigured else { return .failure(.notConfigured) }
        let credential = PhoneAuthProvider.provider().credential(withVerificationID: verificationId, verificationCode: code)
        do {
            _ = try await Auth.auth().signIn(with: credential)
            Log.d(tag, "Signed in")
            return .success(())
        } catch {
            Log.w(tag, "OTP sign-in failed (code \((error as NSError).code))")
            return .failure(AuthError.from(error))
        }
        #else
        return .failure(.notConfigured)
        #endif
    }

    func signOutLocally() {
        EmergencyCache.clear()
        #if canImport(FirebaseAuth)
        guard FirebaseSetup.isConfigured else { return }
        try? Auth.auth().signOut()
        #endif
    }

    /// Firebase ID token (nil when signed out / unavailable). Never throws.
    func idToken(forceRefresh: Bool) async -> String? {
        #if canImport(FirebaseAuth)
        guard FirebaseSetup.isConfigured, let user = Auth.auth().currentUser else { return nil }
        return await withCheckedContinuation { cont in
            user.getIDTokenForcingRefresh(forceRefresh) { token, _ in cont.resume(returning: token) }
        }
        #else
        return nil
        #endif
    }

    // MARK: APNs hooks (Firebase phone auth needs them on iOS)

    func setAPNSToken(_ token: Data) {
        #if canImport(FirebaseAuth)
        if FirebaseSetup.isConfigured { Auth.auth().setAPNSToken(token, type: .unknown) }
        #endif
        #if canImport(FirebaseMessaging)
        if FirebaseSetup.isConfigured { Messaging.messaging().apnsToken = token }
        #endif
    }

    /// True when the push was Firebase's silent phone-auth check.
    func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        #if canImport(FirebaseAuth)
        if FirebaseSetup.isConfigured, Auth.auth().canHandleNotification(userInfo) { return true }
        #endif
        return false
    }

    /// reCAPTCHA fallback returns to the app through a URL.
    func handleOpenURL(_ url: URL) -> Bool {
        #if canImport(FirebaseAuth)
        if FirebaseSetup.isConfigured, Auth.auth().canHandle(url) { return true }
        #endif
        return false
    }
}

/// FCM token (sent with phone/complete and PUT devices/fcm-token when it changes).
enum PushTokens {
    static func current() async -> String? {
        #if canImport(FirebaseMessaging)
        guard FirebaseSetup.isConfigured else { return nil }
        return try? await Messaging.messaging().token()
        #else
        return nil
        #endif
    }
}
