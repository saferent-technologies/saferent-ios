//
//  LandlordDashboard.swift
//  SafeRent
//
//  Landlord dashboard pieces, same look as Android HomeScreen: number boxes (FigureCard / RentFigure),
//  shortcut boxes (ActionBox), the owner verification card (KycDashboardCard) and
//  "Complete owner details" (CompleteOwnerDetailsCard).
//

import SwiftUI

/// Red count on a bell / box icon: 1 to 9 a circle, "9+" a pill.
struct CountBadge: View {
    let count: Int
    var ring: Color = AppColors.card

    var body: some View {
        let text = count > 9 ? "9+" : "\(count)"
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, text.count == 1 ? 0 : 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(AppColors.error))
            .overlay(Capsule().stroke(ring, lineWidth: 1.5))
            .accessibilityLabel("\(count)")
    }
}

/// A grey card with a small title and number boxes, three per row (a short last row keeps the size).
struct FigureCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.inter(12)).foregroundStyle(AppColors.body).padding(.leading, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 8) {
                content
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.surface))
    }
}

/// One tappable number box.
struct FigureBox: View {
    let label: String
    let value: String
    var color: Color = AppColors.ink
    let action: () -> Void

    var body: some View {
        Button(action: action) { FigureBoxLabel(label: label, value: value, color: color) }
            .buttonStyle(.plain)
    }
}

/// The box itself (for NavigationLink labels): big number, small label, own border.
struct FigureBoxLabel: View {
    let label: String
    let value: String
    var color: Color = AppColors.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Big amounts ("₹12,45,000") shrink to fit instead of wrapping.
            Text(value).font(.jakarta(15)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.inter(11)).foregroundStyle(AppColors.body).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(AppColors.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppColors.border))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Dashboard shortcut: icon tile, title, one line. Primary = orange (Add property).
struct ActionBox: View {
    let icon: String
    let title: String
    let bodyText: String
    var primary = false
    var badge = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(primary ? Color.white : AppColors.orangeText)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12).fill(primary ? AppColors.orange : AppColors.card))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 { CountBadge(count: badge, ring: primary ? AppColors.orangeSoft : AppColors.surface).offset(x: 6, y: -6) }
                }
            Text(title).font(.jakarta(15)).foregroundStyle(AppColors.ink).padding(.top, 12)
            Text(bodyText).font(.inter(12)).foregroundStyle(AppColors.body).padding(.top, 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16).fill(primary ? AppColors.orangeSoft : AppColors.surface))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// Owner verification: a small green "Owner verified" pill, otherwise a card with "Verify now" / "View".
struct KycDashboardCard: View {
    let status: KycStatus

    var body: some View {
        NavigationLink(value: MoneyRoute.kyc) {
            if status.isApproved {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill").font(.system(size: 14))
                    Text(Str.kyc_verified).font(.inter(13, .medium))
                }
                .foregroundStyle(AppColors.greenText)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(AppColors.greenBg))
            } else {
                let color: Color = status.isSubmitted ? AppColors.infoBlue : (status.isRejected ? AppColors.error : AppColors.orangeText)
                let title = status.isSubmitted ? Str.kyc_under_review : (status.isRejected ? Str.kyc_rejected : Str.kyc_not_verified)
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield").font(.system(size: 18)).foregroundStyle(color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                        Text(status.isSubmitted ? Str.kyc_review_time : Str.kyc_card_body).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(status.isSubmitted ? Str.kyc_view : Str.kyc_verify_now)
                        .font(.inter(12, .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(AppColors.orange))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(color.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(color.opacity(0.35)))
            }
        }
        .buttonStyle(.plain)
    }
}

/// "Complete owner details" while language, contact method or emergency phone is missing.
struct CompleteOwnerDetailsCard: View {
    var body: some View {
        NavigationLink(value: MoneyRoute.ownerDetails) {
            HStack(spacing: 12) {
                Image(systemName: "person.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(AppColors.orange))
                VStack(alignment: .leading, spacing: 2) {
                    Text(Str.owner_card_title).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                    Text(Str.owner_card_body).font(.inter(12)).foregroundStyle(AppColors.body)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 14)).foregroundStyle(AppColors.body)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.orangeSoft))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.orange.opacity(0.4)))
        }
        .buttonStyle(.plain)
    }
}

/// While GET properties/summary loads: same blocks and gaps as the loaded dashboard
/// (7 number boxes, 3 rent boxes, 6 shortcut boxes).
struct DashboardSkeleton: View {
    @State private var on = false

    var body: some View {
        VStack(spacing: 10) {
            block(7)
            block(3)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: 16).fill(AppColors.surface).frame(height: 120) }
            }
            .padding(.top, 6)
        }
        .opacity(on ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: on)
        .onAppear { on = true }
        .accessibilityHidden(true)
    }

    private func block(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 4).fill(AppColors.border).frame(width: 110, height: 10)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(0..<n, id: \.self) { _ in RoundedRectangle(cornerRadius: 12).fill(AppColors.card).frame(height: 52) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.surface))
    }
}
