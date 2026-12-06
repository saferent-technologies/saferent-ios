//
//  ManageRouter.swift
//  SafeRent
//
//  Where every in-app link inside the tabs goes (Android MainActivity routing).
//

import SwiftUI

struct RouteView: View {
    let route: ManageRoute

    var body: some View {
        switch route {
        case .property(let id):
            PropertyDetailView(propertyId: id)
        case .lease(let id):
            LeaseDetailView(id: id, isLandlord: Prefs.activeRole == UserRole.landlord.rawValue)
        case .feature(let f, let pid, let lid):
            FeatureDestination(feature: f, propertyId: pid, leaseId: lid)
        }
    }
}

/// Tools reached from a property / lease page.
struct FeatureDestination: View {
    let feature: FeatureLink
    let propertyId: String?
    let leaseId: String?

    private var isLandlord: Bool { Prefs.activeRole == UserRole.landlord.rawValue }

    var body: some View {
        switch feature {
        case .rent:
            if let l = leaseId { TenantPaymentsView(leaseId: l, isLandlord: isLandlord) } else { RentView() }
        case .documents:
            if let l = leaseId, isLandlord { SharedDocumentsView(leaseId: l) } else { DocumentsView() }
        case .kyc: KycView()
        case .ownerDetails: OwnerDetailsView()
        case .requests: RequestsView(landlord: isLandlord, leaseId: leaseId)
        case .visits: HostVisitsView(propertyId: propertyId)
        case .inspections: if let p = propertyId { InspectionsView(propertyId: p) }
        case .register:
            if let p = propertyId { if isLandlord { RegisterView(propertyId: p) } else { TenantFurnitureView(propertyId: p, unitId: nil, roomId: nil) } }
        case .safety:
            if let l = leaseId, !isLandlord { EmergencyView(leaseId: l) } else if let p = propertyId { SafetyFormView(propertyId: p) }
        case .compliance:
            if let l = leaseId { LeaseComplianceView(leaseId: l, propertyId: propertyId) } else if let p = propertyId { ComplianceView(propertyId: p) }
        case .society:
            if let l = leaseId { LeaseSocietyView(leaseId: l) } else if let p = propertyId { SocietyView(propertyId: p) }
        case .qr: if let p = propertyId { QrCodesView(propertyId: p) }
        case .qrScan: QrScanView()
        case .comparison: if let l = leaseId { ComparisonView(leaseId: l) }
        case .reminders: ReminderSettingsView()
        case .tenantCheck: TenantCheckView()
        }
    }
}

struct MoneyRouteView: View {
    let route: MoneyRoute
    var body: some View {
        switch route {
        case .transactions: TransactionsView()
        case .rent: RentView()
        case .rentOf(let b, let p): RentView(bucket: b, period: p)
        case .payments(let l): TenantPaymentsView(leaseId: l, isLandlord: Prefs.activeRole == UserRole.landlord.rawValue)
        case .documents: DocumentsView()
        case .kyc: KycView()
        case .ownerDetails: OwnerDetailsView()
        case .announcements: AnnouncementsView(landlord: Prefs.activeRole == UserRole.landlord.rawValue)
        case .notifications: NotificationsView { _ in }
        case .support: SupportView(userId: "")
        case .myVisits: MyVisitsView()
        case .homeAlerts: HomeAlertView()
        }
    }
}

struct TenantRouteView: View {
    let route: TenantRoute
    var body: some View {
        switch route {
        case .listing(let id): ListingDetailView(id: id)
        case .invitation(let token): InvitationView(token: token)
        case .applications: MyApplicationsView()
        case .leases: TenantLeasesView()
        case .lease(let id): LeaseDetailView(id: id, isLandlord: false)
        }
    }
}

extension View {
    /// Adds the shared destinations to a NavigationStack.
    func manageDestinations() -> some View {
        navigationDestination(for: ManageRoute.self) { RouteView(route: $0) }
            .navigationDestination(for: TenantRoute.self) { TenantRouteView(route: $0) }
            .navigationDestination(for: MoneyRoute.self) { MoneyRouteView(route: $0) }
    }
}
