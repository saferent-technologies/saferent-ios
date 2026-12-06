//
//  ContentView.swift
//  SafeRent
//
//  Root: shows the screen for the current AppModel route.
//

import SwiftUI

struct ContentView: View {
    @Bindable var app: AppModel

    var body: some View {
        ZStack {
            switch app.route {
            case .splash:
                SplashView(settings: app.splash)
            case .onboarding(let content):
                OnboardingView(content: content) { app.onboardingFinished() }
            case .login:
                LoginView(model: app.login, notice: app.loginNotice) { app.signedIn() }
            case .resolving:
                ProgressView()
                    .controlSize(.large)
                    .tint(AppColors.orange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appBackground()
            case .userProfile:
                if let m = app.profileModel {
                    UserProfileView(model: m,
                                    onSaved: { u, r in app.profileSaved(u, r) },
                                    onSkipped: { app.go($0) },
                                    onBackToLogin: { app.backToLogin() })
                }
            case .dashboard(let user, let role):
                HomeView(user: user, role: role,
                         onSwitchRole: { app.switchRole($0) },
                         onUserUpdated: { app.userUpdated($0) },
                         onSignOut: { app.signOut() })
            case .blocked(let info):
                AccountBlockedView(info: info,
                                   onTryAgain: { Task { await app.resolve() } },
                                   onSignOut: { app.signOut() })
            case .postLoginError(let message):
                PostLoginErrorView(message: message,
                                   onRetry: { Task { await app.resolve() } },
                                   onSignOut: { app.signOut() })
            }
        }
        .task { await app.start() }
    }
}

#Preview {
    ContentView(app: AppModel())
}
