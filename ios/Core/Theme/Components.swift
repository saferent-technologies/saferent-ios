//
//  Components.swift
//  SafeRent
//
//  Small shared pieces. Buttons are native iOS buttons (borderedProminent / bordered) in the brand orange.
//

import SwiftUI

/// Main action: native filled button, full width, large. Unmet conditions → system disabled (grey), never faded orange.
struct PrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var trailingImage: String? = nil
    var enabled: Bool = true
    var loading: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if loading {
                    ProgressView().tint(.white)
                } else {
                    if let systemImage { Image(systemName: systemImage) }
                    Text(title).font(.inter(17, .medium))
                    if let trailingImage { Image(systemName: trailingImage) }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(AppColors.orange)
        .disabled(!enabled || loading)
        // Loading keeps the orange (with the spinner); only unmet conditions turn grey.
        .opacity(1)
    }
}

/// Secondary action: native bordered button.
struct SecondaryButton: View {
    let title: String
    var systemImage: String? = nil
    var enabled: Bool = true
    var fullWidth: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(title).font(.inter(15, .medium))
            } icon: {
                if let systemImage { Image(systemName: systemImage) }
            }
            .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .tint(AppColors.orangeText)
        .disabled(!enabled)
    }
}

/// "SafeRent" with "Rent" in the brand orange.
struct BrandTitle: View {
    var size: CGFloat = 20
    var body: some View {
        (Text("Safe").foregroundStyle(AppColors.ink) + Text("Rent").foregroundStyle(AppColors.orangeText))
            .font(.jakarta(size))
    }
}

/// Grey skeleton blocks while the first load runs (Android shimmer).
struct SkeletonList: View {
    var rows: Int = 4
    @State private var on = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<rows, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).fill(AppColors.surface).frame(height: 14)
                    RoundedRectangle(cornerRadius: 6).fill(AppColors.surface).frame(width: 180, height: 12)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).stroke(AppColors.border))
            }
        }
        .opacity(on ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: on)
        .onAppear { on = true }
        .padding(16)
    }
}

/// Error text + native Retry.
struct ErrorRetryView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Text(message).font(.inter(14)).foregroundStyle(AppColors.body).multilineTextAlignment(.center)
            SecondaryButton(title: "Retry", systemImage: "arrow.clockwise", fullWidth: false, action: retry)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Brand background everywhere (Android screens draw AuthColors.Background).
    func appBackground() -> some View {
        background(AppColors.background.ignoresSafeArea())
    }
}


/// Tabs that always show the full label: a grey track with a white selected pill (segmented look),
/// scrolls sideways when the labels don't fit, never cuts text with "...".
struct SegmentTabs<T: Hashable>: View {
    @Binding var selection: T
    let items: [(T, String)]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                        let on = item.0 == selection
                        Button { withAnimation(.easeOut(duration: 0.15)) { selection = item.0 } } label: {
                            Text(item.1)
                                .font(.inter(13, on ? .medium : .regular))
                                .foregroundStyle(on ? AppColors.ink : AppColors.body)
                                .fixedSize()
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(Capsule().fill(on ? AppColors.card : Color.clear).shadow(color: .black.opacity(on ? 0.08 : 0), radius: 2, y: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
                    }
                }
                .padding(3)
                .frame(minWidth: 0)
            }
            .background(Capsule().fill(AppColors.surface))
            .clipShape(Capsule())
            .onAppear { if let i = items.firstIndex(where: { $0.0 == selection }) { proxy.scrollTo(i, anchor: .center) } }
        }
    }
}
