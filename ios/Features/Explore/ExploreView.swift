//
//  ExploreView.swift
//  SafeRent
//
//  Tenant Explore (Android ExploreScreen + sheets): search with place suggestions, quick chips,
//  near me (our location sheet first), filters, sort, paged verified homes.
//

import SwiftUI
import Observation
import CoreLocation

@Observable
final class ExploreModel {
    var filters = BrowseFilters()
    var items: [Listing] = []
    var total = 0
    var page = 1
    var hasMore = false
    var loading = false
    var loadingMore = false
    var error: String?
    var searchText = ""
    var suggestions: [LocationSuggestion] = []
    var locating = false
    var askLocation = false
    var note: String?
    private var suggestTask: Task<Void, Never>?

    func load(reset: Bool = true) async {
        if reset { page = 1; loading = true; error = nil } else { loadingMore = true }
        let r = await BrowseRepository.shared.browse(filters, page: page)
        loading = false; loadingMore = false
        switch r {
        case .success(let p): items = reset ? p.items : items + p.items; hasMore = p.hasMore; total = p.total
        case .failure(let e): if reset { error = e.shown; items = [] } else { note = Str.explore_load_more_failed }
        }
    }

    func more() async { guard hasMore, !loadingMore else { return }; page += 1; await load(reset: false) }

    func typing(_ q: String) {
        searchText = q
        suggestTask?.cancel()
        guard q.trimmed.count >= 2 else { suggestions = []; return }
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            if case .success(let s) = await BrowseRepository.shared.locations(q.trimmed) { suggestions = s }
        }
    }

    func choose(_ s: LocationSuggestion) {
        filters.place = s.filter; filters.query = ""; filters.nearMe = nil
        searchText = s.label; suggestions = []
        Task { await load() }
    }

    func submitSearch() {
        filters.place = nil; filters.query = searchText; suggestions = []
        Task { await load() }
    }

    func nearMe() async {
        let loc = LocationHelper.shared
        if !loc.isAllowed {
            if loc.needsAsk { askLocation = true } else { note = Str.explore_allow_location }
            return
        }
        locating = true
        let fix = await loc.fix()
        locating = false
        guard let fix else { note = Str.explore_no_location; return }
        filters.nearMe = NearMe(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude, radiusKm: filters.nearMe?.radiusKm ?? 10)
        filters.place = nil; filters.query = ""; searchText = ""
        filters.sort = .nearest
        await load()
    }

    var headline: String {
        if filters.nearMe != nil { return F(Str.explore_homes_near, total) }
        if let p = filters.place { return F(Str.explore_homes_in, total, p.label) }
        return F(Str.explore_homes, total)
    }
}

struct ExploreView: View {
    @State private var model = ExploreModel()
    @State private var showFilters = false
    @State private var started = false
    var userName: String = ""

    var body: some View {
        List {
            if !model.suggestions.isEmpty {
                Section {
                    ForEach(model.suggestions) { s in
                        Button { model.choose(s) } label: {
                            HStack {
                                Image(systemName: s.kind == "CITY" ? "building.2" : "mappin.and.ellipse").foregroundStyle(AppColors.orangeText)
                                VStack(alignment: .leading) {
                                    Text(s.label).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                                    Text(s.subLabel).font(.inter(12)).foregroundStyle(AppColors.body)
                                }
                                Spacer()
                                if s.listingCount > 0 { Text(F(Str.explore_n_homes, s.listingCount)).font(.inter(12)).foregroundStyle(AppColors.body) }
                            }
                        }
                    }
                    Button(F(Str.explore_search_for, model.searchText)) { model.submitSearch() }
                }
            } else {
                Section {
                    chips
                    HStack {
                        Text(model.loading ? Str.explore_searching : model.headline).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                        Spacer()
                        Menu {
                            Picker(Str.explore_sort_by, selection: Binding(get: { model.filters.sort }, set: { model.filters.sort = $0; Task { await model.load() } })) {
                                Text(Str.explore_sort_newest).tag(BrowseSort.newest)
                                Text(Str.explore_sort_rent_asc).tag(BrowseSort.rentAsc)
                                Text(Str.explore_sort_rent_desc).tag(BrowseSort.rentDesc)
                                Text(Str.explore_sort_completeness).tag(BrowseSort.completeness)
                                if model.filters.nearMe != nil { Text(Str.explore_sort_nearest).tag(BrowseSort.nearest) }
                            }
                        } label: { Label(Str.explore_sort, systemImage: "arrow.up.arrow.down").font(.inter(13, .medium)) }
                        Button { showFilters = true } label: {
                            Label(model.filters.activeCount > 0 ? "\(Str.explore_filters) (\(model.filters.activeCount))" : Str.explore_filters, systemImage: "line.3.horizontal.decrease.circle")
                                .font(.inter(13, .medium))
                        }
                    }
                    .tint(AppColors.orangeText)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                if model.loading {
                    ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 16).fill(AppColors.surface).frame(height: 240).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                } else if let e = model.error {
                    ErrorRetryView(message: e) { Task { await model.load() } }.listRowBackground(Color.clear)
                } else if model.items.isEmpty {
                    VStack(spacing: 12) {
                        EmptyStateView(icon: "house", title: Str.explore_empty_title)
                        if model.filters.activeCount > 0 || model.filters.place != nil || model.filters.nearMe != nil {
                            SecondaryButton(title: Str.explore_clear_filters, fullWidth: false) { model.filters = BrowseFilters(); model.searchText = ""; Task { await model.load() } }
                        }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(model.items) { l in
                        NavigationLink(value: TenantRoute.listing(l.id)) { ListingCard(listing: l) }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .onAppear { if l.id == model.items.last?.id { Task { await model.more() } } }
                    }
                    if model.loadingMore { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                    else if !model.hasMore { Text(Str.explore_end).font(.inter(12)).foregroundStyle(AppColors.body).frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(Str.explore_subtitle)
        .searchable(text: Binding(get: { model.searchText }, set: { model.typing($0) }), prompt: Str.explore_search_hint)
        .onSubmit(of: .search) { model.submitSearch() }
        .refreshable { await model.load() }
        .snackbar($model.note)
        .task { if !started { started = true; await model.load() } }
        .sheet(isPresented: $showFilters) { FiltersSheet(filters: model.filters) { f in model.filters = f; showFilters = false; Task { await model.load() } } }
        .sheet(isPresented: $model.askLocation) {
            PermissionSheet.location(onAllow: {
                model.askLocation = false
                Task { if await LocationHelper.shared.requestPermission() { await model.nearMe() } }
            }, onNotNow: { model.askLocation = false })
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(Str.explore_chip_near_me, "location.fill", on: model.filters.nearMe != nil, loading: model.locating) {
                    if model.filters.nearMe != nil { model.filters.nearMe = nil; if model.filters.sort == .nearest { model.filters.sort = .newest }; Task { await model.load() } }
                    else { Task { await model.nearMe() } }
                }
                chip(Str.explore_chip_apartment, nil, on: model.filters.propertyType == "APARTMENT") { toggleType("APARTMENT") }
                chip(Str.explore_chip_house, nil, on: model.filters.propertyType == "INDEPENDENT_HOUSE") { toggleType("INDEPENDENT_HOUSE") }
                chip(Str.explore_chip_pg, nil, on: model.filters.propertyType == "PG") { toggleType("PG") }
                chip(Str.explore_chip_under_10k, nil, on: model.filters.maxRent == 10_000) { model.filters.maxRent = model.filters.maxRent == 10_000 ? nil : 10_000; Task { await model.load() } }
                chip(Str.explore_chip_under_20k, nil, on: model.filters.maxRent == 20_000) { model.filters.maxRent = model.filters.maxRent == 20_000 ? nil : 20_000; Task { await model.load() } }
                chip(Str.explore_chip_furnished, nil, on: model.filters.furnishing == "FULLY_FURNISHED") { model.filters.furnishing = model.filters.furnishing == "FULLY_FURNISHED" ? nil : "FULLY_FURNISHED"; Task { await model.load() } }
                chip(Str.explore_chip_2bhk, nil, on: model.filters.bedrooms == 2) { model.filters.bedrooms = model.filters.bedrooms == 2 ? nil : 2; Task { await model.load() } }
            }
        }
    }

    private func toggleType(_ t: String) {
        model.filters.propertyType = model.filters.propertyType == t ? nil : t
        Task { await model.load() }
    }

    private func chip(_ title: String, _ icon: String?, on: Bool, loading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if loading { ProgressView().controlSize(.mini) } else if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.inter(13, .medium))
        }
        .buttonStyle(.bordered)
        .tint(on ? AppColors.orange : AppColors.body)
        .controlSize(.small)
    }
}

struct ListingCard: View {
    let listing: Listing
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(url: FileURLs.propertyImage(listing.coverImageId))
                .frame(height: 170).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 6) {
                        if listing.verified { StatusChip(text: Str.explore_verified, tone: .green) }
                        if listing.ownerVerified { StatusChip(text: Str.explore_owner_verified, tone: .blue) }
                    }
                    .padding(8)
                }
            HStack(alignment: .firstTextBaseline) {
                Text(listing.rentFrom.isEmpty ? Str.listing_not_disclosed : Money.rupees(listing.rentFrom))
                    .font(.jakarta(20)).foregroundStyle(AppColors.ink)
                Text(Str.explore_per_month).font(.inter(13)).foregroundStyle(AppColors.body)
                Spacer()
                if let d = listing.distanceKm { Text(F(Str.explore_km_away, String(format: "%.1f km", d))).font(.inter(12)).foregroundStyle(AppColors.body) }
            }
            Text(listing.title).font(.inter(15, .medium)).foregroundStyle(AppColors.ink).fixedSize(horizontal: false, vertical: true)
            Text([listing.propertyTypeLabel, listing.locality, listing.city].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(13)).foregroundStyle(AppColors.body).fixedSize(horizontal: false, vertical: true)
            HStack {
                if listing.availableCount > 0 { StatusChip(text: F(Str.explore_available_n, listing.availableCount), tone: .green) }
                StatusChip(text: F(Str.explore_transparency, listing.completenessScore), tone: .grey)
            }
        }
        .cardStyle(padding: 12)
    }
}

private struct FiltersSheet: View {
    @State var filters: BrowseFilters
    let onApply: (BrowseFilters) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(Str.explore_looking_for) {
                    Picker(Str.explore_looking_for, selection: Binding(get: { filters.listingType ?? "" }, set: { filters.listingType = $0.isEmpty ? nil : $0 })) {
                        Text(Str.explore_any).tag(""); Text(Str.explore_rent).tag("RENT"); Text(Str.explore_lease).tag("LEASE")
                    }
                    .pickerStyle(.segmented)
                }
                Section(Str.explore_category) {
                    Picker(Str.explore_category, selection: Binding(get: { filters.category ?? "" }, set: { filters.category = $0.isEmpty ? nil : $0 })) {
                        Text(Str.explore_any).tag(""); Text(Str.explore_residential).tag("RESIDENTIAL"); Text(Str.explore_commercial).tag("COMMERCIAL")
                    }
                    .pickerStyle(.segmented)
                    Picker(Str.explore_property_type, selection: Binding(get: { filters.propertyType ?? "" }, set: { filters.propertyType = $0.isEmpty ? nil : $0 })) {
                        Text(Str.explore_any).tag("")
                        Text(Str.explore_chip_apartment).tag("APARTMENT")
                        Text(Str.explore_chip_house).tag("INDEPENDENT_HOUSE")
                        Text(Str.explore_chip_villa).tag("VILLA")
                        Text(Str.explore_chip_pg).tag("PG")
                        Text(Str.explore_chip_commercial).tag("COMMERCIAL_COMPLEX")
                    }
                }
                Section(Str.explore_budget) {
                    Stepper("\(Str.explore_min): \(filters.minRent.map { Money.rupees(String($0)) } ?? Str.explore_any)",
                            value: Binding(get: { filters.minRent ?? 0 }, set: { filters.minRent = $0 == 0 ? nil : $0 }), in: 0...BrowseFilters.budgetMax, step: BrowseFilters.budgetStep)
                    Stepper("\(Str.explore_max): \(filters.maxRent.map { Money.rupees(String($0)) } ?? Str.explore_any)",
                            value: Binding(get: { filters.maxRent ?? BrowseFilters.budgetMax }, set: { filters.maxRent = $0 >= BrowseFilters.budgetMax ? nil : $0 }), in: BrowseFilters.budgetStep...BrowseFilters.budgetMax, step: BrowseFilters.budgetStep)
                }
                Section(Str.explore_bedrooms) {
                    Picker(Str.explore_bedrooms, selection: Binding(get: { filters.bedrooms ?? 0 }, set: { filters.bedrooms = $0 == 0 ? nil : $0 })) {
                        Text(Str.explore_any).tag(0); ForEach(1...4, id: \.self) { Text("\($0)+").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section(Str.explore_furnishing) {
                    Picker(Str.explore_furnishing, selection: Binding(get: { filters.furnishing ?? "" }, set: { filters.furnishing = $0.isEmpty ? nil : $0 })) {
                        Text(Str.explore_any).tag(""); Text(Str.explore_unfurnished).tag("UNFURNISHED"); Text(Str.explore_semi_furnished).tag("SEMI_FURNISHED"); Text(Str.explore_fully_furnished).tag("FULLY_FURNISHED")
                    }
                    Toggle(Str.explore_available_only, isOn: $filters.availableOnly)
                }
                if filters.nearMe != nil {
                    Section(Str.explore_distance) {
                        Picker(Str.explore_distance, selection: Binding(get: { filters.nearMe?.radiusKm ?? 10 }, set: { filters.nearMe?.radiusKm = $0 })) {
                            ForEach([2, 5, 10, 20, 50], id: \.self) { Text(F(Str.explore_within_km, $0)).tag($0) }
                        }
                    }
                }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.explore_filters)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.explore_reset) { let s = filters.sort; filters = BrowseFilters(); filters.sort = s } }
                ToolbarItem(placement: .confirmationAction) { Button(Str.explore_show_homes) { onApply(filters) } }
            }
        }
    }
}

/// Navigation values in the tenant tabs.
enum TenantRoute: Hashable {
    case listing(String)
    case invitation(String)
    case applications
    case leases
    case lease(String)
}
