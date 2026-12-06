//
//  MyPropertiesView.swift
//  SafeRent
//
//  Landlord "My properties" (Android MyPropertiesScreen): status tabs, search, paged list, add property.
//

import SwiftUI
import Observation

@Observable
final class MyPropertiesModel {
    var filter: PropertyFilter = .all
    var query = ""
    var items: [PropertyListItem] = []
    var summary: PropertySummary?
    var page = 1
    var hasMore = false
    var loading = false
    var loadingMore = false
    var error: String?
    private var searchTask: Task<Void, Never>?

    var filters: [PropertyFilter] { PropertySummaryCounts.visibleFilters(summary, selected: filter) }

    func load(reset: Bool = true) async {
        if reset { page = 1; loading = items.isEmpty; error = nil } else { loadingMore = true }
        if reset, case .success(let s) = await ManageRepository.shared.summary(force: true) { summary = s }
        let r = await ManageRepository.shared.list(filter, query: query, page: page)
        loading = false; loadingMore = false
        switch r {
        case .success(let p):
            items = reset ? p.items : items + p.items
            hasMore = p.hasMore
        case .failure(let e):
            if reset { items = []; error = e.shown }
        }
    }

    func loadMore() async {
        guard hasMore, !loadingMore else { return }
        page += 1
        await load(reset: false)
    }

    func select(_ f: PropertyFilter) {
        guard f != filter else { return }
        filter = f
        items = []
        Task { await load() }
    }

    func search(_ q: String) {
        query = q
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { await load() }
        }
    }
}

func filterLabel(_ f: PropertyFilter) -> String {
    switch f {
    case .all: return Str.filter_all; case .live: return Str.filter_live; case .underVerification: return Str.filter_under_verification
    case .needsChanges: return Str.filter_needs_changes; case .approved: return Str.filter_approved; case .drafts: return Str.filter_drafts
    case .inactive: return Str.filter_inactive; case .archived: return Str.filter_archived; case .availableUnits: return Str.filter_available_units
    }
}

struct MyPropertiesView: View {
    @State private var model = MyPropertiesModel()
    var initialFilter: PropertyFilter = .all
    @State private var addProperty: AddPropertyRequest?
    @State private var started = false

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.filters) { f in
                            Button(filterLabel(f)) { model.select(f) }
                                .buttonStyle(.bordered)
                                .tint(f == model.filter ? AppColors.orange : AppColors.body)
                                .controlSize(.small)
                                .font(.inter(13, .medium))
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if model.loading {
                ForEach(0..<3, id: \.self) { _ in skeletonRow }
            } else if let e = model.error {
                ErrorRetryView(message: e) { Task { await model.load() } }.listRowBackground(Color.clear)
            } else if model.items.isEmpty {
                VStack(spacing: 16) {
                    EmptyStateView(icon: "building.2", title: F(Str.my_properties_empty, filterLabel(model.filter)))
                    PrimaryButton(title: Str.home_add_property, systemImage: "plus") { addProperty = AddPropertyRequest() }
                }
                .listRowBackground(Color.clear)
            } else {
                ForEach(model.items) { item in
                    NavigationLink(value: ManageRoute.property(item.id)) {
                        PropertyCard(item: item) { addProperty = AddPropertyRequest(propertyId: item.id) }
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .onAppear { if item.id == model.items.last?.id { Task { await model.loadMore() } } }
                }
                if model.loadingMore { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .searchable(text: Binding(get: { model.query }, set: { model.search($0) }), prompt: Str.my_properties_search)
        .refreshable { await model.load() }
        .navigationTitle(Str.my_properties_title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { addProperty = AddPropertyRequest() } label: { Image(systemName: "plus") }
                    .accessibilityLabel(Str.home_add_property)
            }
        }
        .task {
            guard !started else { return }
            started = true
            model.filter = initialFilter
            await model.load()
        }
        .fullScreenCover(item: $addProperty) { req in
            AddPropertyView(request: req) { addProperty = nil; Task { await model.load() } }
        }
    }

    private var skeletonRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 12).fill(AppColors.surface).frame(height: 140)
            RoundedRectangle(cornerRadius: 6).fill(AppColors.surface).frame(width: 200, height: 14)
            RoundedRectangle(cornerRadius: 6).fill(AppColors.surface).frame(width: 140, height: 12)
        }
        .cardStyle()
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

struct PropertyCard: View {
    let item: PropertyListItem
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                RemoteImage(url: FileURLs.propertyImage(item.coverImageId))
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 6) {
                    StatusChip(text: propertyStatusText(pub: item.publicationStatus, active: item.activeStatus),
                               tone: propertyTone(pub: item.publicationStatus, active: item.activeStatus))
                    if let b = ChangeBadge.of(item) {
                        StatusChip(text: b == .unsent ? Str.changes_badge_unsent : (b == .inReview ? Str.changes_badge_review : Str.changes_badge_rejected),
                                   tone: b == .rejected ? .red : .amber)
                    }
                }
                .padding(8)
            }
            Text(item.title.isEmpty ? (item.name.isEmpty ? item.propertyTypeLabel : item.name) : item.title)
                .font(.inter(16, .medium)).foregroundStyle(AppColors.ink).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if !item.code.isEmpty { Text(item.code).font(.inter(12, .medium)).foregroundStyle(AppColors.orangeText) }
                Text([item.propertyTypeLabel, item.locality, item.city].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.inter(13)).foregroundStyle(AppColors.body).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !item.rentFrom.isEmpty {
                    Text(item.rentTo.isEmpty || item.rentTo == item.rentFrom ? Money.rupees(item.rentFrom) : "\(Money.rupees(item.rentFrom)) to \(Money.rupees(item.rentTo))")
                        .font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                }
                Spacer()
                if item.publicationStatus.uppercased() != "DRAFT" {
                    Text(F(Str.my_properties_available_occupied, item.availableCount, item.occupiedCount))
                        .font(.inter(12)).foregroundStyle(AppColors.body)
                }
            }
            if item.publicationStatus.uppercased() == "DRAFT" {
                ProgressView(value: Double(item.completenessScore), total: 100).tint(AppColors.orange)
                Button(action: onEdit) {
                    Label(Str.my_properties_edit_draft, systemImage: "pencil").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(AppColors.orangeText)
            }
        }
        .cardStyle(padding: 12)
    }
}

/// Opens the add-property wizard: new (nil id) or an existing draft / live listing (change request).
struct AddPropertyRequest: Identifiable, Equatable {
    var id = UUID()
    var propertyId: String?
    var step: Int?
}

/// Navigation values inside the landlord tabs.
enum ManageRoute: Hashable {
    case property(String)
    case lease(String)
    case feature(FeatureLink, propertyId: String?, leaseId: String?)
}

/// Screens reached from the property / lease pages (built in the later phases).
enum FeatureLink: String, Hashable, CaseIterable {
    case visits, safety, compliance, society, qr, register, inspections, rent, requests, documents, kyc, ownerDetails, comparison, reminders, tenantCheck, qrScan
}
