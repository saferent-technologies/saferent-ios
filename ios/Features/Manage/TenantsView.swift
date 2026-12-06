//
//  TenantsView.swift
//  SafeRent
//
//  Landlord Tenants tab (Android TenantsScreen): current / past tenants across all homes, type tabs,
//  search, call / WhatsApp, open the lease.
//

import SwiftUI
import Observation

@Observable
final class TenantsModel {
    var current = true
    var leases: [Lease] = []
    var loading = false
    var error: String?
    var query = ""
    var typeFilter = ""

    var types: [(String, String)] {
        var seen: [String: String] = [:]
        var order: [String] = []
        for l in leases where !l.propertyType.isEmpty {
            if seen[l.propertyType] == nil { order.append(l.propertyType); seen[l.propertyType] = l.propertyTypeLabel.isEmpty ? humanize(l.propertyType) : l.propertyTypeLabel }
        }
        return order.map { ($0, seen[$0]!) }
    }

    var shown: [Lease] {
        let q = query.trimmed.lowercased()
        return leases.filter { l in
            (typeFilter.isEmpty || l.propertyType == typeFilter) &&
            (q.isEmpty || [l.tenantName, l.propertyTitle, l.place, l.placeCode, l.tenantPhone ?? ""].contains { $0.lowercased().contains(q) })
        }
    }

    func load() async {
        loading = leases.isEmpty
        error = nil
        let r = await ManageRepository.shared.leases(propertyId: nil, active: current)
        loading = false
        switch r {
        case .success(let l): leases = l
        case .failure(let e): error = e.shown
        }
    }
}

struct TenantsView: View {
    @State private var model = TenantsModel()
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                Picker("", selection: Binding(get: { model.current }, set: { model.current = $0; model.leases = []; Task { await model.load() } })) {
                    Text(Str.manage_current_tenants).tag(true)
                    Text(Str.manage_past_tenants).tag(false)
                }
                .pickerStyle(.segmented)
                if model.types.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            Button(Str.filter_all) { model.typeFilter = "" }.buttonStyle(.bordered).tint(model.typeFilter.isEmpty ? AppColors.orange : AppColors.body)
                            ForEach(model.types, id: \.0) { t in
                                Button(t.1) { model.typeFilter = t.0 }.buttonStyle(.bordered).tint(model.typeFilter == t.0 ? AppColors.orange : AppColors.body)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .listRowBackground(Color.clear)

            Section {
                NavigationLink(value: ManageRoute.feature(.tenantCheck, propertyId: nil, leaseId: nil)) {
                    HStack(spacing: 12) {
                        Image(systemName: "person.text.rectangle").foregroundStyle(AppColors.orangeText).frame(width: 32, height: 32).background(Circle().fill(AppColors.orangeSoft))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Str.tc_box_title).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                            Text(Str.tc_box_body).font(.inter(12)).foregroundStyle(AppColors.body)
                        }
                    }
                }
            }

            if model.loading { SkeletonList(rows: 3).listRowBackground(Color.clear) }
            else if let e = model.error { ErrorRetryView(message: e) { Task { await model.load() } }.listRowBackground(Color.clear) }
            else if model.shown.isEmpty {
                EmptyStateView(icon: "person.2", title: model.query.isEmpty ? (model.current ? Str.tenants_empty_current : Str.tenants_empty_past) : F(Str.tenants_no_match, model.query))
                    .listRowBackground(Color.clear)
            } else {
                ForEach(model.shown) { l in
                    NavigationLink(value: ManageRoute.lease(l.id)) { row(l) }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .appBackground()
        .searchable(text: $model.query, prompt: Str.tenants_search)
        .refreshable { await model.load() }
        .navigationTitle(Str.home_tenants)
        .task { if model.leases.isEmpty { await model.load() } }
    }

    private func row(_ l: Lease) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(l.tenantName.isEmpty ? Str.word_tenant : l.tenantName).font(.inter(16, .medium)).foregroundStyle(AppColors.ink)
                Spacer()
                if let x = l.exitDate, !x.isEmpty, model.current { StatusChip(text: Str.tenants_moving_out, tone: .amber) }
                else { StatusChip(text: model.current ? Str.tenants_current_tenant : Str.tenants_past_tenant, tone: model.current ? .green : .grey) }
            }
            Text([l.propertyTitle, l.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(13)).foregroundStyle(AppColors.body)
            HStack(spacing: 12) {
                if !l.monthlyRent.isEmpty { Text(Money.rupees(l.monthlyRent)).font(.inter(14, .medium)).foregroundStyle(AppColors.ink) }
                if let d = l.rentDueDay { Text(F(Str.manage_due_day, d)).font(.inter(12)).foregroundStyle(AppColors.body) }
                if !l.startDate.isEmpty { Text(F(Str.manage_since, DateText.pretty(l.startDate))).font(.inter(12)).foregroundStyle(AppColors.body) }
            }
            if let x = l.exitDate, !x.isEmpty, model.current { Text(F(Str.manage_move_out_requested, DateText.pretty(x))).font(.inter(12)).foregroundStyle(AppColors.amber) }
            if let phone = l.tenantPhone, model.current {
                HStack {
                    Button { if let u = Links.call(phone) { openURL(u) } } label: { Label(Str.account_blocked_channel_call, systemImage: "phone.fill") }
                    Button { if let u = Links.whatsapp(phone) { openURL(u) } } label: { Label(Str.account_blocked_channel_whatsapp, systemImage: "message.fill") }
                }
                .buttonStyle(.bordered).controlSize(.small).tint(AppColors.orangeText)
            }
        }
        .cardStyle(padding: 12)
    }
}
