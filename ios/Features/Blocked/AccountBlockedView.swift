//
//  AccountBlockedView.swift
//  SafeRent
//
//  Deleted / deactivated / suspended account (Android AccountBlockedScreen): status, date, reason,
//  support channels, Try again and Sign out. The app never signs out by itself here.
//

import SwiftUI

struct AccountBlockedView: View {
    let info: AccountBlockedInfo
    let onTryAgain: () -> Void
    let onSignOut: () -> Void
    @State private var retrying = false
    @Environment(\.openURL) private var openURL

    private var title: String {
        if !info.title.isEmpty { return info.title }
        switch info.status {
        case .deleted: return "Account deleted"
        case .suspended: return "Account suspended"
        default: return "Account deactivated"
        }
    }

    private var statusLabel: String {
        switch info.status {
        case .deleted: return "Deleted"
        case .suspended: return "Suspended"
        default: return "Deactivated"
        }
    }

    private var message: String {
        info.message.isEmpty ? "This account can no longer be used. Please contact support if you think this is a mistake." : info.message
    }

    private var support: SupportContact {
        if let s = info.support { return s }
        let c = ConfigStore.shared.current.support
        return SupportContact(email: c.email.nilIfEmpty, phone: c.phone.nilIfEmpty, whatsapp: c.whatsapp.nilIfEmpty, helpCenterUrl: c.helpCenterUrl.nilIfEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: info.status == .suspended ? "pause.circle.fill" : "person.crop.circle.badge.xmark")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(AppColors.error)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(AppColors.error.opacity(0.12)))
                    .padding(.top, 40)
                Text(title).font(.jakarta(26)).foregroundStyle(AppColors.ink).multilineTextAlignment(.center)
                Text(message).font(.inter(15)).foregroundStyle(AppColors.body).multilineTextAlignment(.center).lineSpacing(3)

                VStack(spacing: 0) {
                    row("Status", statusLabel)
                    if let at = info.changedAt {
                        Divider()
                        row("Status changed on", at.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let r = info.reason, !r.isEmpty {
                        Divider()
                        row("Reason", r)
                    }
                }
                .padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.border))

                if !support.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Contact support").font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                        HStack(spacing: 10) {
                            if let e = support.email { channel("Email", "envelope.fill", "mailto:\(e)") }
                            if let p = support.phone { channel("Call", "phone.fill", "tel:\(p.filter { $0.isNumber || $0 == "+" })") }
                            if let w = support.whatsapp { channel("WhatsApp", "message.fill", "https://wa.me/\(w.filter(\.isNumber))") }
                            if let h = support.helpCenterUrl { channel("Help centre", "questionmark.circle.fill", h) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: 12) {
                    PrimaryButton(title: "Try again", systemImage: "arrow.clockwise", loading: retrying) {
                        retrying = true
                        onTryAgain()
                    }
                    SecondaryButton(title: "Sign out", systemImage: "rectangle.portrait.and.arrow.right", action: onSignOut)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .appBackground()
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.inter(14)).foregroundStyle(AppColors.body)
            Spacer(minLength: 16)
            Text(v).font(.inter(14, .medium)).foregroundStyle(AppColors.ink).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 12)
    }

    private func channel(_ title: String, _ icon: String, _ url: String) -> some View {
        Button {
            if let u = URL(string: url) { openURL(u) }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                Text(title).font(.inter(12, .medium))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(AppColors.orangeText)
    }
}

/// Sign-in worked but the server part failed (network / 5xx): retry or sign out.
struct PostLoginErrorView: View {
    let message: String
    let onRetry: () -> Void
    let onSignOut: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(AppColors.orangeText)
                .frame(width: 76, height: 76)
                .background(Circle().fill(AppColors.orangeSoft))
            Text("Couldn't load your account").font(.jakarta(24)).foregroundStyle(AppColors.ink).multilineTextAlignment(.center)
            Text(message).font(.inter(15)).foregroundStyle(AppColors.body).multilineTextAlignment(.center)
            Spacer()
            PrimaryButton(title: "Try again", systemImage: "arrow.clockwise", action: onRetry)
            SecondaryButton(title: "Sign out", action: onSignOut)
        }
        .padding(24)
        .appBackground()
    }
}
