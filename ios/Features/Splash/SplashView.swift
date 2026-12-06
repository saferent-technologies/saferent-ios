//
//  SplashView.swift
//  SafeRent
//
//  Brand splash (Android SplashScreen): orange in light, near-black in dark, logo, "SafeRent",
//  description from config, "SAFERENT TECHNOLOGIES" and a small loading animation.
//

import SwiftUI
import Combine

struct SplashView: View {
    let settings: SplashSettings

    var body: some View {
        ZStack {
            SplashColors.background.ignoresSafeArea()
            VStack(spacing: 0) {
                Image("SplashLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 148, height: 148)
                Spacer().frame(height: 28)
                title
                    .font(.jakarta(34))
                    .multilineTextAlignment(.center)
                Spacer().frame(height: 4)
                Text(settings.description)
                    .font(.inter(15))
                    .foregroundStyle(SplashColors.description)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            VStack(spacing: 10) {
                Spacer()
                Text("SAFERENT TECHNOLOGIES")
                    .font(.inter(12, .medium))
                    .tracking(1.2)
                    .foregroundStyle(SplashColors.footer)
                LoadingDots()
            }
            .padding(.bottom, 40)
        }
    }

    /// "SafeRent": dark theme paints the trailing "Rent" in the accent colour.
    private var title: Text {
        let t = settings.title
        if t.hasSuffix("Rent"), t.count > 4 {
            return Text(String(t.dropLast(4))).foregroundColor(SplashColors.title) + Text("Rent").foregroundColor(SplashColors.titleAccent)
        }
        return Text(t).foregroundColor(SplashColors.title)
    }
}

/// Three pulsing dots (the Android Lottie loader, without a library).
struct LoadingDots: View {
    @State private var phase = 0
    private let timer = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(SplashColors.footer)
                    .frame(width: 8, height: 8)
                    .scaleEffect(phase == i ? 1.35 : 0.8)
                    .opacity(phase == i ? 1 : 0.5)
            }
        }
        .frame(height: 24)
        .animation(.easeInOut(duration: 0.3), value: phase)
        .onReceive(timer) { _ in phase = (phase + 1) % 3 }
        .accessibilityHidden(true)
    }
}
