//
//  AccountRepository.swift
//  SafeRent
//
//  auth/phone/complete, auth/me, userProfile, devices/fcm-token, auth/logout (Android AccountRepositoryImpl)
//  plus the post-login decision (ResolvePostLoginUseCase) and sign-out.
//

import Foundation

enum LoginResult {
    case blocked(AccountBlockedInfo)
    case goToUserProfile(PhoneCompletion)
    case goToDashboard(PhoneCompletion)
}

enum SaveProfileResult {
    case saved(user: AccountUser, activeRole: UserRole?)
    /// Local or server (400 / 409) field problems. `.consents` → Terms must be ticked on the login screen again.
    case invalid([UserProfileField: String], message: String?)
    case failed(AppError)
}

final class AccountRepository {
    static let shared = AccountRepository()
    static let consentMessage = "Please accept the Terms of Service and Privacy Policy on the login screen."
    private let api = APIClient.shared
    private let tag = "SafeRent-Auth"

    // MARK: API

    func completePhoneSignIn(fcmToken: String?) async -> Result<PhoneCompletion, AppError> {
        let body: JSON? = fcmToken.map { JSON.body(["fcmToken": $0, "platform": AppInfo.platform, "appVersion": AppInfo.version]) }
        switch await api.send("POST auth/phone/complete", "POST", "api/v1/auth/phone/complete", body: body) {
        case .success(let r): return .success(PhoneCompletion.from(r.data))
        case .failure(let e): return .failure(accountError(e))
        }
    }

    func me() async -> Result<AccountUser, AppError> {
        switch await api.send("GET auth/me", "GET", "api/v1/auth/me", noCache: true) {
        case .success(let r):
            if let user = AccountUser.fromMe(r.data) { return .success(user) }
            return .failure(.parse)
        case .failure(let e): return .failure(accountError(e))
        }
    }

    /// POST userProfile; nil → JSON null. Skip sends only isProfileCompleted + role.
    func saveUserProfile(_ body: JSON) async -> Result<(user: AccountUser, role: UserRole?), AppError> {
        switch await api.send("POST userProfile", "POST", "api/v1/userProfile", body: body) {
        case .success(let r):
            let d = r.data
            let role = UserRole.of(d.textOrNil("role")) ?? UserRole.of(d.obj("user")?.textOrNil("role"))
            var user = d.obj("user").map { AccountUser.from($0) } ?? AccountUser()
            if user.role == nil { user.role = role }
            if user.roles.isEmpty { user.roles = d.strings("roles").compactMap(UserRole.of) }
            user.isProfileCompleted = d.bool("isProfileCompleted")
            user.termsAccepted = d.bool("termsAccepted")
            return .success((user, role))
        case .failure(let e):
            return .failure(accountError(e))
        }
    }

    func registerFcmToken(_ token: String) async -> Bool {
        let body = JSON.body(["fcmToken": token, "platform": AppInfo.platform, "appVersion": AppInfo.version])
        if case .success(let r) = await api.send("PUT devices/fcm-token", "PUT", "api/v1/devices/fcm-token", body: body) {
            return r.data.boolOrNil("fcmTokenSaved") ?? true
        }
        return false
    }

    /// Account-specific server errors: LOGIN_METHOD_DISABLED, 409 EMAIL_IN_USE, 400 VALIDATION_ERROR (details.missingFields).
    private func accountError(_ e: AppError) -> AppError {
        guard case .server(let code, let errorCode, let reason, let message, let details) = e else { return e }
        if errorCode == "LOGIN_METHOD_DISABLED" { return .loginMethodDisabled }
        if errorCode == "EMAIL_IN_USE" || (code == 409 && reason == "EMAIL_IN_USE") {
            return .emailInUse(message: message.hasPrefix("Server error") ? "This email is already used by another account." : message)
        }
        if code == 400 {
            let fields = details?.object != nil ? details!.strings("missingFields") : (details?.array?.map(\.string) ?? [])
            return .validation(message: message, missingFields: fields)
        }
        return e
    }

    // MARK: Post login

    /// After Firebase OTP (and on app start while signed in): phone/complete (+ FCM token) → auth/me → dashboard or profile.
    func resolvePostLogin() async -> Result<PostLoginDestination, AppError> {
        let token = await PushTokens.current()
        let completion: PhoneCompletion
        switch await completePhoneSignIn(fcmToken: token) {
        case .success(let c): completion = c
        case .failure(let e): return .failure(e)
        }
        if let token, completion.fcmTokenSaved { Prefs.lastSentFcmToken = token }
        if completion.accountStatus != .active {
            return .failure(.accountBlocked(AccountBlockedInfo(status: completion.accountStatus)))
        }
        Log.d(tag, "phone/complete → registrationRequired=\(completion.registrationRequired) isProfileCompleted=\(completion.isProfileCompleted)")

        let auth = ConfigStore.shared.current.auth
        if !completion.isProfileCompleted && (completion.registrationRequired || auth.showDemographics) {
            // New account → auth/me has nothing yet; existing → prefill from it.
            var user: AccountUser?
            if !completion.registrationRequired, case .success(let u) = await me() { user = u }
            return .success(.userProfile(user: user, registrationRequired: completion.registrationRequired,
                                         skippable: !completion.registrationRequired && auth.demographicsSkippable))
        }
        switch await me() {
        case .success(let user):
            let role = ActiveRole.resolve(saved: UserRole.of(Prefs.activeRole), user: user)
            if let role { Prefs.activeRole = role.rawValue }
            return .success(.dashboard(user: user, activeRole: role))
        case .failure(let e):
            return .failure(e)
        }
    }

    // MARK: Profile

    func saveProfile(form: UserProfileForm, registrationRequired: Bool, today: SimpleDate = .today()) async -> SaveProfileResult {
        let errors = UserProfileValidator.validate(form, today: today)
        if !errors.isEmpty { return .invalid(errors, message: nil) }
        let consent = Prefs.loginConsent.flatMap { $0.termsAccepted ? $0 : nil }
        // The server refuses a new account without TERMS + PRIVACY → never send it.
        if registrationRequired && consent == nil { return .invalid([.consents: Self.consentMessage], message: Self.consentMessage) }

        let legal = ConfigStore.shared.current.legal
        var dict: [String: Any?] = [
            "isProfileCompleted": true,
            "role": form.role?.rawValue,
            "fullName": form.fullName.trimmed,
            "gender": form.gender?.rawValue,
            "dateOfBirth": form.dateOfBirth.trimmed,
            "city": form.city.trimmed,
            "state": form.state.trimmed,
            "email": form.email.trimmed.nilIfEmpty,
            "occupation": form.role == .tenant ? form.occupation.trimmed.nilIfEmpty : nil,
            "referralCode": registrationRequired ? form.referralCode.trimmed.nilIfEmpty : nil,
            "source": AppInfo.platform,
            "appVersion": AppInfo.version,
        ]
        if let consent {
            dict["consents"] = [
                ["type": "TERMS", "version": legal.termsVersion, "granted": true],
                ["type": "PRIVACY", "version": legal.privacyVersion, "granted": true],
                ["type": "WHATSAPP", "version": "", "granted": consent.whatsappOptIn],
            ]
            dict["clientAcceptedAt"] = consent.consentTimeMillis
        }
        switch await saveUserProfile(JSON.body(dict)) {
        case .success(let r):
            let role = r.role ?? r.user.role ?? form.role
            if let role { Prefs.activeRole = role.rawValue }
            Prefs.loginConsent = nil // recorded on the server now
            Prefs.acceptedTermsVersion = legal.termsVersion
            return .saved(user: r.user, activeRole: role)
        case .failure(let e):
            switch e {
            case .validation(let message, let missing):
                let fields = missing.compactMap(UserProfileField.fromServer)
                var map: [UserProfileField: String] = [:]
                for f in fields { map[f] = f == .consents ? Self.consentMessage : "Required" }
                return .invalid(map, message: fields.contains(.consents) ? Self.consentMessage : message)
            case .emailInUse(let m):
                return .invalid([.email: m], message: nil)
            default:
                return .failed(e)
            }
        }
    }

    /// Skip (existing account only): { isProfileCompleted:false, role } → dashboard.
    func skipProfile(user: AccountUser?, role: UserRole?) async -> Result<PostLoginDestination, AppError> {
        let r = role ?? user?.role
        switch await saveUserProfile(JSON.body(["isProfileCompleted": false, "role": r?.rawValue])) {
        case .success(let saved):
            let u = saved.user.id.isEmpty ? (user ?? saved.user) : saved.user
            let active = saved.role ?? r ?? ActiveRole.resolve(saved: UserRole.of(Prefs.activeRole), user: u)
            if let active { Prefs.activeRole = active.rawValue }
            return .success(.dashboard(user: u, activeRole: active))
        case .failure(let e):
            return .failure(e)
        }
    }

    // MARK: Sign out / token

    /// POST auth/logout { fcmToken } (best effort) → Firebase sign-out → everyone resets.
    func signOut(remote: Bool = true) async {
        if remote {
            let token = await PushTokens.current()
            _ = await api.send("POST auth/logout", "POST", "api/v1/auth/logout", body: JSON.body(["fcmToken": token]), timeout: 10)
        }
        PhoneAuth.shared.signOutLocally()
        Prefs.clearAccount()
        ApiCache.clear()
        SessionEvents.shared.emit(.signedOut)
    }

    /// Dashboard shown: the server gets this phone's current FCM token only when it changed.
    func syncFcmToken() async {
        guard PhoneAuth.shared.isSignedIn, let token = await PushTokens.current(), token != Prefs.lastSentFcmToken else { return }
        if await registerFcmToken(token) { Prefs.lastSentFcmToken = token }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
