//
//  LoginView.swift
//  SafeRent
//
//  Mobile number entry + OTP (Android MobileEntryScreen / OtpScreen) with native iOS controls.
//  The WhatsApp opt-in stays hidden (same as Android).
//

import SwiftUI

struct LoginView: View {
    @Bindable var model: LoginModel
    /// A message from outside (session expired, sign-in error) shown once on the phone step.
    var notice: String?
    let onSignedIn: () -> Void

    var body: some View {
        Group {
            switch model.step {
            case .phone: MobileEntryView(model: model, notice: notice)
            case .otp: OtpView(model: model, onSignedIn: onSignedIn)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.step)
        .appBackground()
    }
}

// MARK: - Mobile number

private struct MobileEntryView: View {
    @Bindable var model: LoginModel
    var notice: String?
    @State private var phoneText = ""
    @FocusState private var focused: Bool

    private var legal: LegalSettings { ConfigStore.shared.current.legal }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image("AppLogo").resizable().scaledToFit().frame(width: 34, height: 34)
                    BrandTitle(size: 20)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("India").font(.inter(13, .medium))
                        // Flag in the system font: Inter has no emoji glyphs, so it showed as "?" boxes.
                        Text("\u{1F1EE}\u{1F1F3}").font(.system(size: 13))
                    }
                        .foregroundStyle(AppColors.body)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(AppColors.surface))
                }
                .padding(.top, 8)

                Spacer().frame(height: 36)

                HStack(spacing: 6) {
                    Circle().fill(AppColors.greenDot).frame(width: 8, height: 8)
                    Text("100% Direct Landlords & Verified Tenants")
                        .font(.inter(12, .medium))
                        .foregroundStyle(AppColors.greenText)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(AppColors.greenBg))
                .overlay(Capsule().stroke(AppColors.greenBorder))

                Spacer().frame(height: 18)
                (Text("Get Started with\n").foregroundStyle(AppColors.ink)
                 + Text("Safe").foregroundStyle(AppColors.ink)
                 + Text("Rent").foregroundStyle(AppColors.orangeText))
                    .font(.jakarta(32))
                Spacer().frame(height: 10)
                Text("Enter your mobile number to sign in or create your verified rental account.")
                    .font(.inter(15))
                    .foregroundStyle(AppColors.body)
                    .lineSpacing(3)

                Spacer().frame(height: 32)
                HStack {
                    Text("MOBILE NUMBER").font(.inter(12, .medium)).tracking(1).foregroundStyle(AppColors.body)
                    Spacer()
                    if model.phoneValid {
                        Label("Valid number", systemImage: "checkmark.circle.fill")
                            .font(.inter(12, .medium))
                            .foregroundStyle(AppColors.green)
                    }
                }
                Spacer().frame(height: 8)
                HStack(spacing: 12) {
                    Text(IndianPhone.countryCode).font(.inter(17, .medium)).foregroundStyle(AppColors.ink)
                    Divider().frame(height: 24)
                    TextField("98765 43210", text: $phoneText)
                        .onChange(of: phoneText) { _, typed in
                            // Same as Android: digits only, stops at 10, shown as "98765 43210".
                            let digits = IndianPhone.sanitize(typed)
                            let shown = IndianPhone.format(digits)
                            if shown != typed { phoneText = shown }
                            if model.phone != digits { model.phone = digits }
                        }
                        .font(.inter(17, .medium))
                        .foregroundStyle(AppColors.ink)
                        .keyboardType(.numberPad)
                        .textContentType(.telephoneNumber)
                        .focused($focused)
                        .accessibilityLabel("Mobile number")
                }
                .padding(.horizontal, 16)
                .frame(height: 56)
                .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(focused ? AppColors.orange : AppColors.border, lineWidth: focused ? 1.5 : 1))

                Spacer().frame(height: 18)
                termsRow

                if let message = model.error ?? notice {
                    Text(message)
                        .font(.inter(13))
                        .foregroundStyle(AppColors.error)
                        .padding(.top, 14)
                }

                Spacer().frame(height: 28)
                PrimaryButton(title: "Continue with OTP", trailingImage: "arrow.right",
                              enabled: model.canContinue, loading: model.sending) {
                    focused = false
                    Task { await model.sendCode() }
                }

                Spacer().frame(height: 18)
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 12))
                    Text("We never share your number with unauthorized brokers.")
                        .font(.inter(12))
                }
                .foregroundStyle(AppColors.muted)
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { phoneText = IndianPhone.format(model.phone); focused = model.phone.isEmpty }
    }

    /// Checkbox + "I agree to the Terms of Service and Privacy Policy" (links open in the browser).
    private var termsRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                model.termsAccepted.toggle()
            } label: {
                Image(systemName: model.termsAccepted ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(model.termsAccepted ? AppColors.orange : AppColors.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Agree to the Terms of Service and Privacy Policy")
            .accessibilityAddTraits(model.termsAccepted ? .isSelected : [])

            Text(termsText)
                .font(.inter(14))
                .foregroundStyle(AppColors.body)
                .tint(AppColors.orangeText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var termsText: AttributedString {
        var s = AttributedString("I agree to the ")
        s += link("Terms of Service", legal.termsUrl)
        s += AttributedString(" and ")
        s += link("Privacy Policy", legal.privacyPolicyUrl)
        return s
    }

    private func link(_ title: String, _ url: String) -> AttributedString {
        var a = AttributedString(title)
        a.swiftUI.font = .inter(14, .medium)
        a.swiftUI.foregroundColor = AppColors.orangeText
        if let u = URL(string: url), !url.isEmpty { a.link = u }
        return a
    }
}

// MARK: - OTP

private struct OtpView: View {
    @Bindable var model: LoginModel
    let onSignedIn: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    model.editNumber()
                } label: {
                    Label("Back", systemImage: "chevron.left").font(.inter(15, .medium))
                }
                .tint(AppColors.ink)
                .padding(.top, 8)

                Spacer().frame(height: 28)
                Text("VERIFICATION").font(.inter(12, .medium)).tracking(1.2).foregroundStyle(AppColors.orangeText)
                Spacer().frame(height: 8)
                Text("Verify your mobile").font(.jakarta(30)).foregroundStyle(AppColors.ink)
                Spacer().frame(height: 10)
                Text("We've sent a 6-digit verification code via SMS to")
                    .font(.inter(15)).foregroundStyle(AppColors.body)
                HStack(spacing: 10) {
                    Text(model.formattedPhone).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                    Button("Edit") { model.editNumber() }
                        .font(.inter(15, .medium))
                        .tint(AppColors.orangeText)
                }
                .padding(.top, 4)

                Spacer().frame(height: 32)
                otpBoxes

                if let error = model.error {
                    Text(error).font(.inter(13)).foregroundStyle(AppColors.error).padding(.top, 14)
                }

                Spacer().frame(height: 20)
                HStack {
                    Spacer()
                    if model.resendIn > 0 {
                        Text("Resend code in \(model.resendIn)s")
                            .font(.inter(14))
                            .foregroundStyle(AppColors.body)
                            .monospacedDigit()
                    } else {
                        Button("Resend code") { Task { await model.sendCode() } }
                            .font(.inter(14, .medium))
                            .tint(AppColors.orangeText)
                            .disabled(model.sending)
                    }
                    Spacer()
                }

                Spacer().frame(height: 28)
                PrimaryButton(title: "Verify & Continue", enabled: model.canVerify, loading: model.verifying) {
                    Task { if await model.verify() { onSignedIn() } }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.never)
        .onAppear { focused = true }
    }

    /// Six boxes over one hidden field (keeps iOS SMS code auto-fill working).
    private var otpBoxes: some View {
        ZStack {
            TextField("", text: $model.code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .accessibilityLabel("Verification code")
            HStack(spacing: 10) {
                ForEach(0..<6, id: \.self) { i in
                    let chars = Array(model.code)
                    let filled = i < chars.count
                    let active = focused && i == min(chars.count, 5)
                    Text(filled ? String(chars[i]) : "")
                        .font(.jakarta(24, relativeTo: .title2))
                        .foregroundStyle(AppColors.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(RoundedRectangle(cornerRadius: 12).fill(filled ? AppColors.otpFilled : AppColors.card))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(
                            active ? AppColors.orange : (filled ? AppColors.otpFilledBorder : AppColors.border),
                            lineWidth: active ? 1.5 : 1))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}
