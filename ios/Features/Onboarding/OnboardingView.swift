//
//  OnboardingView.swift
//  SafeRent
//
//  Onboarding (Android OnboardingScreen + GetOnboardingUseCase): server screens from the config
//  (image / video), or the built-in three pages. "Skip" when allowed; finished or skipped → never again
//  while showOnce is on.
//

import SwiftUI
import AVKit

struct OnboardingPage: Identifiable, Equatable {
    let id: String
    let title: String
    let description: String
    let buttonText: String
    /// IMAGE / VIDEO from the server; nil → the built-in artwork.
    let imageUrl: String?
    let videoUrl: String?
}

struct OnboardingContent: Equatable {
    let version: String
    let skippable: Bool
    let skipButtonText: String
    let pages: [OnboardingPage]
}

enum OnboardingRules {
    static let bundledVersion = "bundled"

    static let defaultPages: [OnboardingPage] = [
        OnboardingPage(id: "default-verified", title: "Verified owners",
                       description: "Every owner is verified with DigiLocker before their home goes live.",
                       buttonText: "Next", imageUrl: nil, videoUrl: nil),
        OnboardingPage(id: "default-rental", title: "Your rental in one place",
                       description: "Lease, rent and receipts, all online, for tenants and owners.",
                       buttonText: "Next", imageUrl: nil, videoUrl: nil),
        OnboardingPage(id: "default-charges", title: "Every charge upfront",
                       description: "Rent, deposit and maintenance are shown before you apply. No surprises.",
                       buttonText: "Get started", imageUrl: nil, videoUrl: nil),
    ]

    /// nil = don't show (disabled, or showOnce and already done).
    static func content(_ s: OnboardingSettings) -> OnboardingContent? {
        if !s.enabled { return nil }
        if s.showOnce && Prefs.onboardingCompleted { return nil }
        let pages = s.screens.enumerated().map { i, sc in
            OnboardingPage(
                id: sc.id.isEmpty ? "screen-\(i)" : sc.id,
                title: sc.title,
                description: sc.description,
                buttonText: sc.buttonText.isEmpty ? (i == s.screens.count - 1 ? "Get started" : "Next") : sc.buttonText,
                imageUrl: sc.mediaType == "IMAGE" && !sc.imageUrl.isEmpty ? sc.imageUrl : nil,
                videoUrl: sc.mediaType == "VIDEO" && !sc.videoUrl.isEmpty ? sc.videoUrl : nil
            )
        }
        return OnboardingContent(
            version: pages.isEmpty ? bundledVersion : s.version,
            skippable: s.skippable,
            skipButtonText: s.skipButtonText.isEmpty ? "Skip" : s.skipButtonText,
            pages: pages.isEmpty ? defaultPages : pages
        )
    }

    static func markCompleted(_ version: String) {
        Prefs.onboardingCompleted = true
        Prefs.onboardingVersion = version
    }
}

struct OnboardingView: View {
    let content: OnboardingContent
    let onFinish: () -> Void

    @State private var page = 0
    @State private var muted = true

    private var isLast: Bool { page >= content.pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BrandTitle(size: 20)
                Spacer()
                if content.skippable && !isLast {
                    Button(content.skipButtonText) { finish() }
                        .font(.inter(15, .medium))
                        .tint(AppColors.body)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .frame(height: 44)

            TabView(selection: $page) {
                ForEach(Array(content.pages.enumerated()), id: \.element.id) { i, p in
                    pageView(p, index: i).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // Page dots
            HStack(spacing: 6) {
                ForEach(0..<content.pages.count, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AppColors.orange : AppColors.border)
                        .frame(width: i == page ? 22 : 8, height: 8)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: page)
            .padding(.bottom, 20)

            PrimaryButton(title: content.pages[safe: page]?.buttonText ?? "Next",
                          trailingImage: isLast ? nil : "arrow.right") { next() }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .appBackground()
    }

    @ViewBuilder
    private func pageView(_ p: OnboardingPage, index: Int) -> some View {
        VStack(spacing: 0) {
            media(p, index: index)
                .frame(maxWidth: .infinity)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .padding(.horizontal, 24)
                .padding(.top, 16)
            Spacer().frame(height: 28)
            Text("STEP \(index + 1) OF \(content.pages.count)")
                .font(.inter(12, .medium))
                .tracking(1.2)
                .foregroundStyle(AppColors.orangeText)
            Spacer().frame(height: 10)
            Text(p.title)
                .font(.jakarta(26))
                .foregroundStyle(AppColors.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer().frame(height: 10)
            Text(p.description)
                .font(.inter(15))
                .foregroundStyle(AppColors.body)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 32)
            Spacer()
        }
    }

    @ViewBuilder
    private func media(_ p: OnboardingPage, index: Int) -> some View {
        if let video = p.videoUrl, let url = URL(string: video) {
            OnboardingVideo(url: url, muted: muted, active: index == page)
                .overlay(alignment: .bottomTrailing) {
                    Button { muted.toggle() } label: {
                        Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .padding(10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.black.opacity(0.5))
                    .clipShape(Circle())
                    .padding(12)
                    .accessibilityLabel(muted ? "Unmute video" : "Mute video")
                }
        } else if let image = p.imageUrl, let url = URL(string: image) {
            AsyncImage(url: url) { phase in
                if let img = phase.image { img.resizable().scaledToFill() } else { bundledArt(index) }
            }
        } else {
            bundledArt(index)
        }
    }

    /// Built-in artwork: brand logo on a soft orange card with an icon per page.
    private func bundledArt(_ index: Int) -> some View {
        let icons = ["checkmark.shield.fill", "doc.text.fill", "indianrupeesign.circle.fill"]
        return ZStack {
            AppColors.orangeSoft
            VStack(spacing: 18) {
                Image("AppLogo").resizable().scaledToFit().frame(width: 110, height: 110)
                Image(systemName: icons[index % icons.count])
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(AppColors.orangeText)
            }
        }
    }

    private func next() {
        if isLast { finish() } else { withAnimation { page += 1 } }
    }

    private func finish() {
        OnboardingRules.markCompleted(content.version)
        onFinish()
    }
}

/// Muted looping video for an onboarding page; plays only while its page is shown.
private struct OnboardingVideo: View {
    let url: URL
    let muted: Bool
    let active: Bool
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        VideoPlayer(player: player)
            .disabled(true)
            .onAppear {
                if player == nil {
                    let p = AVQueuePlayer()
                    looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: url))
                    player = p
                }
                player?.isMuted = muted
                if active { player?.play() }
            }
            .onChange(of: muted) { _, m in player?.isMuted = m }
            .onChange(of: active) { _, a in if a { player?.play() } else { player?.pause() } }
            .onDisappear { player?.pause() }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
