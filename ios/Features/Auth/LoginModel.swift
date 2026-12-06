//
//  LoginModel.swift
//  SafeRent
//
//  Phone + OTP state (Android AuthViewModel). Firebase sends / checks the code; the server
//  part (phone/complete, auth/me) runs in AppModel after sign-in.
//

import Foundation
import Observation

@Observable
final class LoginModel {
    enum Step { case phone, otp }

    var step: Step = .phone
    var phone = "" { didSet { if phone != IndianPhone.sanitize(phone) { phone = IndianPhone.sanitize(phone) } } }
    var termsAccepted = false
    var code = "" { didSet { let c = String(code.filter(\.isNumber).prefix(6)); if c != code { code = c } } }
    var sending = false
    var verifying = false
    var error: String?
    var resendIn = 0
    private var attempts = 0
    private var verificationId: String?
    private var timer: Timer?

    private var auth: AuthSettings { ConfigStore.shared.current.auth }

    var phoneValid: Bool { IndianPhone.isValid(phone) }
    /// Grey (disabled) until the number is valid and Terms is ticked.
    var canContinue: Bool { phoneValid && termsAccepted && !sending }
    var attemptsLeft: Bool { attempts < max(auth.otpMaxAttempts, 1) }
    var canVerify: Bool { code.count == 6 && !verifying && attemptsLeft }
    var formattedPhone: String { "\(IndianPhone.countryCode) \(IndianPhone.format(phone))" }

    func sendCode() async {
        guard canContinue, step == .phone || resendIn == 0 else { return }
        error = nil
        sending = true
        // Consent recorded now, sent with POST userProfile later.
        Prefs.loginConsent = LoginConsent(termsAccepted: true, whatsappOptIn: false,
                                          consentTimeMillis: Int64(Date().timeIntervalSince1970 * 1000))
        let r = await PhoneAuth.shared.sendCode(e164: IndianPhone.e164(phone))
        sending = false
        switch r {
        case .success(let id):
            verificationId = id
            attempts = 0
            code = ""
            step = .otp
            startTimer()
        case .failure(let e):
            error = e.message
        }
    }

    /// True when Firebase signed in.
    func verify() async -> Bool {
        guard canVerify, let id = verificationId else { return false }
        error = nil
        verifying = true
        attempts += 1
        let r = await PhoneAuth.shared.verify(verificationId: id, code: code)
        verifying = false
        switch r {
        case .success:
            timer?.invalidate()
            return true
        case .failure(let e):
            error = attemptsLeft ? e.message : "Too many wrong codes. Please request a new code."
            if e == .invalidCode { code = "" }
            return false
        }
    }

    func editNumber() {
        timer?.invalidate()
        step = .phone
        code = ""
        error = nil
    }

    func reset() {
        timer?.invalidate()
        step = .phone
        code = ""
        error = nil
        sending = false
        verifying = false
        termsAccepted = false
    }

    private func startTimer() {
        timer?.invalidate()
        resendIn = max(auth.otpResendSeconds, 0)
        guard resendIn > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                self.resendIn -= 1
                if self.resendIn <= 0 { self.resendIn = 0; t.invalidate() }
            }
        }
    }
}
