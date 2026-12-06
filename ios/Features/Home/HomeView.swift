//
//  HomeView.swift
//  SafeRent
//
//  Dashboard shell (Android HomeScreen + bottom bar): native TabView per role.
//  Landlord: Home, Properties, Requests, Profile (Tenants opens from the dashboard and Profile).
//  Tenant: Home, Explore, Requests (only with an active lease), Documents, Profile.
//  Tabs other than Home / Profile get their screens in the next phases.
//

import SwiftUI
import Observation

struct PropertySummary: Equatable {
    var total = 0
    var byStatus: [String: Int] = [:]
    var unitsAvailable = 0
    var unitsOccupied = 0
    var rentPeriod = ""
    var rentExpected = "0"
    var rentCollected = "0"
    var rentOverdue = "0"
    var overdueCount = 0
    var unreadNotifications = 0
    /// Live listings whose changes are not sent yet / were rejected.
    var changesDraftOrRejected = 0

    func count(_ status: String) -> Int { byStatus[status] ?? 0 }

    static func from(_ o: JSON) -> PropertySummary {
        let props = o.obj("properties"), units = o.obj("units"), rent = o.obj("rent")
        var by: [String: Int] = [:]
        for (k, v) in props?.object ?? [:] where k != "total" { by[k] = v.int ?? 0 }
        func amount(_ k: String) -> String { rent?.textOrNil(k) ?? "0" }
        return PropertySummary(
            total: props?.int("total", 0) ?? 0,
            byStatus: by,
            unitsAvailable: units?.int("available", 0) ?? 0,
            unitsOccupied: units?.int("occupied", 0) ?? 0,
            rentPeriod: rent?.text("period") ?? "",
            rentExpected: amount("expected"),
            rentCollected: amount("collected"),
            rentOverdue: amount("overdue"),
            overdueCount: rent?.int("overdueCount", 0) ?? 0,
            unreadNotifications: o.int("unreadNotifications", 0),
            changesDraftOrRejected: o.obj("changes")?.int("draftOrRejected", 0) ?? 0
        )
    }
}

enum HomeTab: Hashable { case home, properties, tenants, explore, requests, documents, profile }

@Observable
final class HomeModel {
    var summary: PropertySummary?
    var loading = false
    var error: String?
    /// Landlord top cards (Android landlordTop): owner verification + "Complete owner details".
    var kyc: KycStatus?
    var ownerIncomplete = false
    /// Requests box badge (GET requests/summary → needsAction).
    var requestsNeedAction = 0

    func loadSummary(force: Bool = false) async {
        if loading { return }
        loading = summary == nil
        error = nil
        let r = await APIClient.shared.send("GET properties/summary", "GET", "api/v1/properties/summary", noCache: force)
        loading = false
        switch r {
        case .success(let resp): summary = PropertySummary.from(resp.data)
        case .failure(let e): if summary == nil { error = e.shown }
        }
    }

    /// Everything around the numbers; each part fails quietly (the card just stays hidden).
    func loadLandlordExtras() async {
        async let k = KycRepository.shared.status()
        async let o = OwnerRepository.shared.ownerDetails()
        async let q = APIClient.shared.send("GET requests/summary", "GET", "api/v1/requests/summary", noCache: true)
        if case .success(let v) = await k { kyc = v }
        if case .success(let v) = await o { ownerIncomplete = v.incomplete }
        if case .success(let v) = await q { requestsNeedAction = v.data.int("needsAction", 0) }
    }
}

struct HomeView: View {
    let user: AccountUser
    let role: UserRole
    let onSwitchRole: (UserRole) -> Void
    let onUserUpdated: (AccountUser) -> Void
    let onSignOut: () -> Void

    @State private var tab: HomeTab = .home
    @State private var model = HomeModel()
    @State private var propertiesFilter: PropertyFilter = .all
    @State private var addProperty: AddPropertyRequest?
    @State private var tenant = TenantHomeModel()
    @State private var gateDone = false

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { homeTab.manageDestinations() }
                .tabItem { Label(Str.tab_home, systemImage: "house.fill") }.tag(HomeTab.home)
            if role == .landlord {
                NavigationStack { MyPropertiesView(initialFilter: propertiesFilter).manageDestinations() }
                    .id(propertiesFilter)
                    .tabItem { Label(Str.tab_properties, systemImage: "building.2") }.tag(HomeTab.properties)
                NavigationStack { RequestsView(landlord: true).manageDestinations() }
                    .tabItem { Label(Str.tab_requests, systemImage: "wrench.and.screwdriver") }.tag(HomeTab.requests)
            } else {
                NavigationStack { ExploreView().manageDestinations() }
                    .tabItem { Label(Str.tab_explore, systemImage: "magnifyingglass") }.tag(HomeTab.explore)
                if let l = tenant.lease {
                    NavigationStack { RequestsView(landlord: false, leaseId: l.id).manageDestinations() }
                        .tabItem { Label(Str.tab_requests, systemImage: "wrench.and.screwdriver") }.tag(HomeTab.requests)
                }
                placeholder(Str.tab_documents, "doc.text").tag(HomeTab.documents)
            }
            NavigationStack {
                ProfileTabView(user: user, role: role, onUserUpdated: onUserUpdated, onSignOut: onSignOut).manageDestinations()
            }
            .tabItem { Label("Profile", systemImage: "person.crop.circle") }.tag(HomeTab.profile)
        }
        .tint(AppColors.orange)
        .onChange(of: role) { _, _ in tab = .home }
        .fullScreenCover(isPresented: Binding(get: { role == .tenant && !gateDone && !tenant.pending.isEmpty }, set: { if !$0 { gateDone = true } })) {
            ReviewGateView(pending: tenant.pending) { gateDone = true; Task { await tenant.load() } }
        }
        .fullScreenCover(item: $addProperty) { req in
            AddPropertyView(request: req) { addProperty = nil; Task { await model.loadSummary(force: true) } }
                .billingHost()
        }
        // 402 plan sheet + Plans and billing (the add property cover hosts its own while it is open).
        .billingHost()
        .task { await AccountRepository.shared.syncFcmToken() }
    }

    // MARK: Home tab (Android HomeScreen: greeting + Scan QR + bell, role pills, dashboard)

    private var homeTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if user.allRoles.count > 1 { rolePills }
                if role == .landlord { landlordDashboard } else { tenantHome }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
        }
        .refreshable {
            if role == .landlord {
                async let a: Void = model.loadSummary(force: true)
                async let b: Void = model.loadLandlordExtras()
                _ = await (a, b)
            } else { await tenant.load() }
        }
        .appBackground()
        .toolbar(.hidden, for: .navigationBar)
        .task(id: role) {
            if role == .landlord {
                async let a: Void = model.loadSummary()
                async let b: Void = model.loadLandlordExtras()
                _ = await (a, b)
            } else { await tenant.load() }
        }
    }

    /// Small "Good morning" + full name, then Scan QR and the bell (round grey buttons).
    private var header: some View {
        let h = Calendar.current.component(.hour, from: Date())
        let hello = (5...11).contains(h) ? Str.greeting_morning : ((12...16).contains(h) ? Str.greeting_afternoon : Str.greeting_evening)
        let name = user.fullName.trimmed
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(hello).font(.inter(13, .medium)).foregroundStyle(AppColors.body)
                Text(name.isEmpty ? Str.greeting_welcome : name).font(.jakarta(19)).foregroundStyle(AppColors.ink).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            NavigationLink(value: ManageRoute.feature(.qrScan, propertyId: nil, leaseId: nil)) {
                topIcon("qrcode.viewfinder")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Str.qr_scan)
            NavigationLink(value: MoneyRoute.notifications) {
                topIcon("bell").overlay(alignment: .topTrailing) {
                    let n = role == .landlord ? (model.summary?.unreadNotifications ?? 0) : 0
                    if n > 0 { CountBadge(count: n, ring: AppColors.background).offset(x: 3, y: -3) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Str.notifications_title)
        }
    }

    private func topIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18))
            .foregroundStyle(AppColors.ink)
            .frame(width: 42, height: 42)
            .background(Circle().fill(AppColors.surface))
    }

    /// Landlord | Tenant pills (only for accounts with both roles).
    private var rolePills: some View {
        HStack(spacing: 0) {
            ForEach(user.allRoles) { r in
                let on = r == role
                Button { if !on { onSwitchRole(r) } } label: {
                    Text(r == .landlord ? "Landlord" : "Tenant")
                        .font(.inter(14, .medium))
                        .foregroundStyle(on ? Color.white : AppColors.body)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(on ? AppColors.orange : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12).fill(AppColors.surface))
    }

    @ViewBuilder
    private var landlordDashboard: some View {
        if model.summary == nil && model.loading {
            DashboardSkeleton()
        } else if model.summary == nil, let e = model.error {
            ErrorRetryView(message: e) { Task { await model.loadSummary(force: true) } }
        } else {
            let s = model.summary ?? PropertySummary()
            VStack(alignment: .leading, spacing: 0) {
                if let k = model.kyc { KycDashboardCard(status: k).padding(.bottom, 12) }
                if model.ownerIncomplete { CompleteOwnerDetailsCard().padding(.bottom, 12) }
                landlordSummary(s)
                landlordActions(s).padding(.top, 16)
            }
        }
    }

    private func openProperties(_ f: PropertyFilter) { propertiesFilter = f; tab = .properties }

    /// "Your properties" (7 number boxes), the changes notice, and this month's rent (3 boxes).
    private func landlordSummary(_ s: PropertySummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FigureCard(title: Str.home_card_properties) {
                FigureBox(label: Str.home_card_total, value: "\(s.total)") { openProperties(.all) }
                FigureBox(label: Str.filter_live, value: "\(s.count("PUBLISHED"))") { openProperties(.live) }
                FigureBox(label: Str.filter_under_verification, value: "\(s.count("PENDING_VERIFICATION"))") { openProperties(.underVerification) }
                FigureBox(label: Str.filter_needs_changes, value: "\(s.count("REJECTED"))") { openProperties(.needsChanges) }
                FigureBox(label: Str.filter_drafts, value: "\(s.count("DRAFT"))") { openProperties(.drafts) }
                FigureBox(label: Str.home_card_available, value: "\(s.unitsAvailable)") { openProperties(.availableUnits) }
                NavigationLink { TenantsView() } label: { FigureBoxLabel(label: Str.home_card_occupied, value: "\(s.unitsOccupied)") }
                    .buttonStyle(.plain)
            }
            if s.changesDraftOrRejected > 0 {
                Button { openProperties(.all) } label: {
                    Text(Plural.changes_dashboard(s.changesDraftOrRejected))
                        .font(.inter(13, .medium))
                        .foregroundStyle(AppColors.amber)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.amber.opacity(0.1)))
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(F(Str.home_card_rent, s.rentPeriod)).font(.inter(12)).foregroundStyle(AppColors.body).padding(.leading, 2)
                HStack(spacing: 8) {
                    NavigationLink(value: MoneyRoute.rentOf(.expected, s.rentPeriod)) {
                        FigureBoxLabel(label: Str.home_rent_expected, value: Money.rupees(s.rentExpected))
                    }
                    NavigationLink(value: MoneyRoute.rentOf(.collected, s.rentPeriod)) {
                        FigureBoxLabel(label: Str.home_rent_collected, value: Money.rupees(s.rentCollected), color: AppColors.green)
                    }
                    NavigationLink(value: MoneyRoute.rentOf(.overdue, s.rentPeriod)) {
                        FigureBoxLabel(label: F(Str.home_rent_overdue, s.overdueCount), value: Money.rupees(s.rentOverdue), color: AppColors.error)
                    }
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(AppColors.surface))
        }
    }

    /// Six boxes, two per row: Add property, Tenants, Requests, Transactions, Announcements, Check tenant.
    private func landlordActions(_ s: PropertySummary) -> some View {
        let need = model.requestsNeedAction
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { addProperty = AddPropertyRequest() } label: {
                    ActionBox(icon: "plus", title: Str.home_add_property, bodyText: Str.home_add_property_short, primary: true)
                }
                NavigationLink { TenantsView() } label: {
                    ActionBox(icon: "house", title: Str.home_tenants, bodyText: Plural.home_tenants_count(s.unitsOccupied))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { tab = .requests } label: {
                    ActionBox(icon: "square.and.pencil", title: Str.req_title_landlord,
                              bodyText: need > 0 ? Plural.req_box_needs_action(need) : Str.req_box_landlord_body, badge: need)
                }
                NavigationLink(value: MoneyRoute.transactions) {
                    ActionBox(icon: "doc.text", title: Str.transactions_title, bodyText: Str.transactions_box)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                NavigationLink(value: MoneyRoute.announcements) {
                    ActionBox(icon: "megaphone", title: Str.ann_title, bodyText: Str.ann_box_landlord)
                }
                NavigationLink(value: ManageRoute.feature(.tenantCheck, propertyId: nil, leaseId: nil)) {
                    ActionBox(icon: "person.2", title: Str.tc_box_title, bodyText: Str.tc_box_body)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
    }

    private var tenantHome: some View {
        TenantHomeSection(model: tenant) { tab = .explore }
    }

    private func placeholder(_ title: String, _ icon: String) -> some View {
        NavigationStack {
            ContentUnavailableView(title, systemImage: icon, description: Text("Coming soon."))
                .appBackground()
                .navigationTitle(title)
        }
        .tabItem { Label(title, systemImage: icon) }
    }
}

// MARK: - Profile tab

struct ProfileTabView: View {
    let user: AccountUser
    let role: UserRole
    let onUserUpdated: (AccountUser) -> Void
    let onSignOut: () -> Void

    @State private var editing: UserProfileModel?
    @State private var confirmSignOut = false
    @State private var signingOut = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Text(initials)
                        .font(.jakarta(20))
                        .foregroundStyle(AppColors.orangeText)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(AppColors.orangeSoft))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(user.fullName.isEmpty ? "Your profile" : user.fullName).font(.inter(17, .medium)).foregroundStyle(AppColors.ink)
                        Text(role == .landlord ? "Landlord" : "Tenant").font(.inter(13)).foregroundStyle(AppColors.body)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Details") {
                if let p = user.phone, !p.isEmpty { detail("Mobile", p) }
                if !user.email.isEmpty { detail("Email", user.email) }
                if let g = user.gender { detail("Gender", g.label) }
                if let d = SimpleDate.parse(user.dateOfBirth) { detail("Date of birth", d.pretty) }
                if !user.city.isEmpty || !user.state.isEmpty {
                    detail("City", [user.city, user.state].filter { !$0.isEmpty }.joined(separator: ", "))
                }
                if role == .tenant && !user.occupation.isEmpty { detail("Occupation", user.occupation) }
            }
            Section(Str.account_shortcuts) {
                if role == .landlord {
                    Button { BillingRouter.shared.open(.home) } label: { Label(Str.billing_title, systemImage: "star.circle") }
                    NavigationLink { TenantsView() } label: { Label(Str.tab_tenants, systemImage: "person.2") }
                    NavigationLink(value: MoneyRoute.rent) { Label(Str.rent_title, systemImage: "indianrupeesign.circle") }
                    NavigationLink(value: MoneyRoute.kyc) { Label(Str.kyc_title, systemImage: "checkmark.shield") }
                    NavigationLink(value: MoneyRoute.ownerDetails) { Label(Str.owner_title, systemImage: "person.text.rectangle") }
                } else {
                    NavigationLink(value: TenantRoute.leases) { Label(Str.tenant_my_leases, systemImage: "doc.text") }
                    NavigationLink(value: MoneyRoute.documents) { Label(Str.docs_title, systemImage: "lock.doc") }
                    NavigationLink(value: TenantRoute.applications) { Label(Str.explore_my_applications, systemImage: "tray.full") }
                }
                NavigationLink(value: MoneyRoute.transactions) { Label(Str.transactions_title, systemImage: "list.bullet.rectangle") }
                NavigationLink(value: MoneyRoute.announcements) { Label(Str.ann_title, systemImage: "megaphone") }
                if role == .tenant {
                    NavigationLink(value: MoneyRoute.myVisits) { Label(Str.visit_my_title, systemImage: "calendar") }
                    NavigationLink(value: MoneyRoute.homeAlerts) { Label(Str.alert_title, systemImage: "bell.badge") }
                }
                NavigationLink { SupportView(userId: user.id) } label: { Label(Str.sup_title, systemImage: "questionmark.bubble") }
            }
            Section {
                Button {
                    editing = UserProfileModel(user: user, registrationRequired: false, skippable: false, editing: true)
                } label: { Label("Edit profile", systemImage: "pencil") }
                Button(role: .destructive) { confirmSignOut = true } label: {
                    if signingOut { ProgressView() } else { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                }
                .disabled(signingOut)
            }
        }
        .navigationTitle("Profile")
        .tint(AppColors.orangeText)
        .confirmationDialog("Sign out of SafeRent?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { signingOut = true; onSignOut() }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $editing) { m in
            UserProfileView(model: m,
                            onSaved: { saved, _ in
                                onUserUpdated(apply(m.form, saved: saved, to: user))
                                editing = nil
                            },
                            onSkipped: { _ in editing = nil },
                            onBackToLogin: { editing = nil },
                            onCancel: { editing = nil })
        }
    }

    private var initials: String {
        let parts = user.fullName.split(separator: " ").prefix(2).compactMap(\.first)
        return parts.isEmpty ? "SR" : String(parts).uppercased()
    }

    private func detail(_ k: String, _ v: String) -> some View {
        LabeledContent(k) { Text(v).foregroundStyle(AppColors.ink) }.font(.inter(15))
    }

    /// What was just saved (the form), plus anything new the server sent back.
    private func apply(_ f: UserProfileForm, saved: AccountUser, to old: AccountUser) -> AccountUser {
        var u = old
        u.fullName = f.fullName.trimmed
        u.gender = f.gender
        u.dateOfBirth = f.dateOfBirth
        u.city = f.city.trimmed
        u.state = f.state.trimmed
        u.email = f.email.trimmed
        u.occupation = f.occupation.trimmed
        if !saved.roles.isEmpty { u.roles = saved.roles }
        u.isProfileCompleted = true
        return u
    }
}

extension UserProfileModel: Identifiable {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
}
