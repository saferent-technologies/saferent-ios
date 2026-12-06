//
//  AppModel.swift
//  SafeRent
//
//  App flow (Android MainActivity routing): splash → onboarding → login → profile / dashboard,
//  plus blocked account and session events. Never signs out on 403 / 412.
//

import Foundation
import Observation
import Combine

@Observable
final class AppModel {
    enum Route: Equatable {
        case splash
        case onboarding(OnboardingContent)
        case login
        /// Firebase signed in; server part running.
        case resolving
        case userProfile(user: AccountUser?, registrationRequired: Bool, skippable: Bool)
        case dashboard(user: AccountUser, role: UserRole)
        case blocked(AccountBlockedInfo)
        case postLoginError(String)
    }

    var route: Route = .splash
    var loginNotice: String?
    let login = LoginModel()
    private(set) var profileModel: UserProfileModel?
    private var started = false
    private var bag = Set<AnyCancellable>()
    private let tag = "SafeRent-App"

    init() {
        APIClient.shared.tokens = PhoneAuth.shared
        SessionEvents.shared.events
            .receive(on: DispatchQueue.main)
            .sink { [weak self] e in self?.handle(e) }
            .store(in: &bag)
    }

    var splash: SplashSettings { ConfigStore.shared.current.splash }

    // MARK: Start

    func start() async {
        guard !started else { return }
        started = true
        let began = Date()
        let config = ConfigStore.shared
        if config.hasServerConfig {
            Task { await config.refresh() }
        } else {
            _ = await config.awaitInitial(maxWait: 20)
        }
        let minMs = max(config.current.splash.minDurationMs, 0)
        let left = Double(minMs) / 1000 - Date().timeIntervalSince(began)
        if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }

        if PhoneAuth.shared.isSignedIn {
            await resolve()
        } else if let content = OnboardingRules.content(config.current.onboarding) {
            route = .onboarding(content)
        } else {
            route = .login
        }
    }

    func onboardingFinished() {
        route = PhoneAuth.shared.isSignedIn ? .resolving : .login
        if route == .resolving { Task { await resolve() } }
    }

    // MARK: Sign in

    func signedIn() {
        loginNotice = nil
        route = .resolving
        Task { await resolve() }
    }

    func resolve() async {
        route = .resolving
        switch await AccountRepository.shared.resolvePostLogin() {
        case .success(let d): go(d)
        case .failure(.accountBlocked(let info)): route = .blocked(info)
        case .failure(.loginMethodDisabled):
            await AccountRepository.shared.signOut(remote: false)
            loginNotice = AppError.loginMethodDisabled.message
        case .failure(let e):
            route = .postLoginError(e.message)
        }
    }

    func go(_ d: PostLoginDestination) {
        switch d {
        case .userProfile(let user, let reg, let skippable):
            profileModel = UserProfileModel(user: user, registrationRequired: reg, skippable: skippable)
            route = .userProfile(user: user, registrationRequired: reg, skippable: skippable)
        case .dashboard(let user, let role):
            profileModel = nil
            route = .dashboard(user: user, role: role ?? user.allRoles.first ?? .tenant)
        }
    }

    /// Profile saved → auth/me for the full account, then the dashboard.
    func profileSaved(_ user: AccountUser, _ role: UserRole?) {
        Task {
            route = .resolving
            switch await AccountRepository.shared.me() {
            case .success(let full):
                let r = role ?? ActiveRole.resolve(saved: UserRole.of(Prefs.activeRole), user: full)
                go(.dashboard(user: full, activeRole: r))
            case .failure(.accountBlocked(let info)):
                route = .blocked(info)
            case .failure:
                go(.dashboard(user: user, activeRole: role))
            }
        }
    }

    // MARK: Dashboard

    func switchRole(_ r: UserRole) {
        guard case .dashboard(let user, let current) = route, r != current, user.allRoles.contains(r) else { return }
        Prefs.activeRole = r.rawValue
        route = .dashboard(user: user, role: r)
    }

    func userUpdated(_ u: AccountUser) {
        guard case .dashboard(_, let role) = route else { return }
        route = .dashboard(user: u, role: role)
    }

    func signOut() {
        Task { await AccountRepository.shared.signOut() }
    }

    /// Terms missing for a new account → back to the phone screen to tick it.
    func backToLogin() {
        Task {
            await AccountRepository.shared.signOut(remote: false)
            loginNotice = AccountRepository.consentMessage
        }
    }

    // MARK: Session events

    private func handle(_ e: SessionEvent) {
        switch e {
        case .signedOut:
            login.reset()
            profileModel = nil
            route = .login
        case .expired:
            Log.d(tag, "Session expired → sign in again")
            Task {
                await AccountRepository.shared.signOut(remote: false)
                loginNotice = "Your session has expired. Please sign in again."
            }
        case .accountBlocked(let info):
            if case .login = route { return }
            route = .blocked(info)
        }
    }
}
