//
//  LocationHelper.swift
//  SafeRent
//
//  One-shot "Use my location": CoreLocation fix → device geocoder (CLGeocoder) → city / state.
//  Coordinates are never logged or sent anywhere from here.
//  The system permission prompt is shown only after our own sheet (PermissionSheet) says Continue.
//

import Foundation
import CoreLocation
import SwiftUI

struct PlaceGuess: Equatable {
    var city = ""
    var state = ""
    var locality = ""
    var postalCode = ""
    var street = ""
}

enum LocationError: Error {
    case denied, unavailable, notFound
    var message: String {
        switch self {
        case .denied: return "Location is off for SafeRent. You can turn it on in Settings."
        case .unavailable: return "Couldn't find your location. Please try again."
        case .notFound: return "Couldn't work out the address here. Please type it in."
        }
    }
}

final class LocationHelper: NSObject, CLLocationManagerDelegate {
    static let shared = LocationHelper()
    private let manager = CLLocationManager()
    private var authCont: CheckedContinuation<CLAuthorizationStatus, Never>?
    private var fixCont: CheckedContinuation<CLLocation?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isAllowed: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }
    /// Our sheet first, then the system prompt (only when iOS hasn't asked yet).
    var needsAsk: Bool { status == .notDetermined }
    var isDenied: Bool { status == .denied || status == .restricted }

    func requestPermission() async -> Bool {
        if isAllowed { return true }
        guard needsAsk else { return false }
        let s = await withCheckedContinuation { c in
            authCont = c
            manager.requestWhenInUseAuthorization()
        }
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    /// One GPS fix (nil when not allowed / failed). Coordinates are never logged.
    func fix(accuracy: CLLocationAccuracy = kCLLocationAccuracyHundredMeters) async -> CLLocation? {
        guard isAllowed else { return nil }
        manager.desiredAccuracy = accuracy
        return await withCheckedContinuation { c in
            fixCont?.resume(returning: nil)
            fixCont = c
            manager.requestLocation()
        }
    }

    func currentPlace() async -> Result<PlaceGuess, LocationError> {
        guard isAllowed else { return .failure(.denied) }
        guard let loc = await fix() else { return .failure(.unavailable) }
        return await place(for: loc)
    }

    /// Device geocoder only.
    func place(for loc: CLLocation) async -> Result<PlaceGuess, LocationError> {
        do {
            let marks = try await CLGeocoder().reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "en_IN"))
            guard let p = marks.first else { return .failure(.notFound) }
            let g = PlaceGuess(
                city: p.locality ?? p.subAdministrativeArea ?? "",
                state: p.administrativeArea ?? "",
                locality: p.subLocality ?? "",
                postalCode: p.postalCode ?? "",
                street: [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
            )
            return g.city.isEmpty && g.state.isEmpty ? .failure(.notFound) : .success(g)
        } catch {
            return .failure(.notFound)
        }
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        guard s != .notDetermined else { return }
        Task { @MainActor in
            self.authCont?.resume(returning: s)
            self.authCont = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in
            self.fixCont?.resume(returning: l)
            self.fixCont = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.fixCont?.resume(returning: nil)
            self.fixCont = nil
        }
    }
}

/// Our explanation sheet shown before any system permission prompt (Android PermissionSheet).
struct PermissionSheet: View {
    let systemImage: String
    let title: String
    let message: String
    var allowTitle = "Continue"
    let onAllow: () -> Void
    let onNotNow: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(AppColors.orangeText)
                .frame(width: 64, height: 64)
                .background(Circle().fill(AppColors.orangeSoft))
                .padding(.top, 24)
            Text(title).font(.jakarta(22)).foregroundStyle(AppColors.ink).multilineTextAlignment(.center)
            Text(message).font(.inter(15)).foregroundStyle(AppColors.body).multilineTextAlignment(.center).lineSpacing(3)
            Spacer(minLength: 8)
            PrimaryButton(title: allowTitle, action: onAllow)
            Button("Not now", action: onNotNow)
                .font(.inter(15, .medium))
                .tint(AppColors.body)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .presentationDetents([.height(380)])
        .presentationDragIndicator(.visible)
        .appBackground()
    }
}

extension PermissionSheet {
    static func location(onAllow: @escaping () -> Void, onNotNow: @escaping () -> Void) -> PermissionSheet {
        PermissionSheet(
            systemImage: "location.fill",
            title: "Allow location access",
            message: "SafeRent uses your location to fill in your property's address automatically and to show homes near you. We only use it while you're using the app.",
            onAllow: onAllow, onNotNow: onNotNow)
    }
}
