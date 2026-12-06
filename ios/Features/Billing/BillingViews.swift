//
//  BillingViews.swift
//  SafeRent
//
//  Plans and billing for landlords (Android presentation/billing) + the one sheet for every
//  HTTP 402 PLAN_REQUIRED. iOS: plans, status, history, invoices, coupons, referral, GSTIN,
//  cancel / resume. No purchase in the iOS app (App Store rules).
//

import SwiftUI

// MARK: - Router (402 events + "open billing" from anywhere)

enum BillingPage: Hashable { case home, plans(group: String?, highlight: String?), history, referral }

@Observable
final class BillingRouter {
    static let shared = BillingRouter()
    /// The plan sheet (402 or the Add property check).
    var planRequired: PlanRequiredInfo?
    /// Plans and billing screen (full screen).
    var screen: BillingOpen?
    /// Hosts on screen; only the top one presents (a full screen cover can't present from below it).
    private(set) var hosts: [UUID] = []

    struct BillingOpen: Identifiable, Equatable { let id = UUID(); var page: BillingPage }

    func open(_ page: BillingPage) { planRequired = nil; screen = BillingOpen(page: page) }
    func show(_ info: PlanRequiredInfo) { if planRequired == nil && screen == nil { planRequired = info } }
    func register(_ id: UUID) { hosts.removeAll { $0 == id }; hosts.append(id) }
    func unregister(_ id: UUID) { hosts.removeAll { $0 == id } }
}

private struct BillingHost: ViewModifier {
    @State private var id = UUID()
    @State private var router = BillingRouter.shared
    private var top: Bool { router.hosts.last == id }

    func body(content: Content) -> some View {
        content
            .onAppear { router.register(id) }
            .onDisappear { router.unregister(id) }
            .sheet(item: Binding(get: { top ? router.planRequired : nil }, set: { router.planRequired = $0 })) { info in
                PlanRequiredSheet(info: info)
            }
            .fullScreenCover(item: Binding(get: { top ? router.screen : nil }, set: { router.screen = $0 })) { o in
                BillingView(start: o.page)
            }
    }
}

extension View {
    /// Shows the 402 plan sheet and Plans and billing above this view.
    func billingHost() -> some View { modifier(BillingHost()) }
}

// MARK: - 402 sheet

struct PlanRequiredSheet: View {
    let info: PlanRequiredInfo
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        switch info.reason {
        case "UNIT_LIMIT": return Str.plan_req_unit_limit
        case "TYPE_NOT_COVERED": return Str.plan_req_type
        case "PLAN_NEEDED": return Str.plan_req_needed
        case "FREE_USED_UP": return Str.plan_req_free_used
        case "EXPIRED": return Str.plan_req_expired
        default: return Str.plan_req_feature
        }
    }
    private var body_: String {
        if !info.message.isEmpty { return info.message }
        if info.reason == "PLAN_NEEDED" {
            return F(Str.plan_req_needed_body, info.typeLabel ?? Str.plan_req_this_property, (info.groupLabel ?? Str.plan_req_this_type).lowercased())
        }
        return Str.plan_req_default
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.jakarta(22)).foregroundStyle(AppColors.ink).multilineTextAlignment(.center).padding(.top, 24)
            Text(body_).font(.inter(15)).foregroundStyle(AppColors.body).multilineTextAlignment(.center)
            Spacer(minLength: 4)
            // Plans on the tab of suggestedPlan's group (looked up in /billing/plans), that plan highlighted.
            PrimaryButton(title: info.reason == "UNIT_LIMIT" ? Str.plan_req_upgrade : Str.billing_see_plans) {
                BillingRouter.shared.open(.plans(group: info.group, highlight: info.suggestedPlan))
            }
            if info.reason == "TYPE_NOT_COVERED" || info.reason == "PLAN_NEEDED" {
                Button(Str.plan_req_complete) { BillingRouter.shared.open(.plans(group: BillingGroups.all, highlight: "COMPLETE")) }
                    .buttonStyle(.bordered).tint(AppColors.orangeText).frame(maxWidth: .infinity)
            }
            Button(Str.billing_not_now) { dismiss() }.tint(AppColors.body).padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .presentationDetents([.height(info.reason == "TYPE_NOT_COVERED" || info.reason == "PLAN_NEEDED" ? 380 : 320)])
        .presentationDragIndicator(.visible)
        .appBackground()
    }
}

// MARK: - Billing (full screen)

struct BillingView: View {
    let start: BillingPage
    @State private var path: [BillingPage] = []
    @State private var me: BillingMe?
    @State private var error: String?
    @State private var busy = false
    @State private var snack: String?
    @State private var askCancel: BillingOwnedPlan?
    @State private var redeemOpen = false
    @State private var gstinOpen = false
    @State private var success: BillingRedeemResult?
    @State private var redeemText = ""
    @State private var gstinText = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let me { home(me) }
                else if let error { ErrorRetryView(message: error) { Task { await load() } }.listRowBackground(Color.clear) }
                else { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            }
            .navigationTitle(Str.billing_title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Str.billing_done) { dismiss() } } }
            .refreshable { await load() }
            .navigationDestination(for: BillingPage.self) { page in
                switch page {
                case .plans(let g, let h): BillingPlansView(group: g, highlight: h, me: me)
                case .history: BillingHistoryView()
                case .referral: BillingReferralView(paidBefore: me?.plans.contains { $0.source == "PAID" } ?? false)
                case .home: EmptyView()
                }
            }
        }
        .tint(AppColors.orangeText)
        .task {
            if start != .home { path = [start] }
            await load()
        }
        .snackbar($snack)
        .confirmationDialog(Str.billing_cancel_title, isPresented: Binding(get: { askCancel != nil }, set: { if !$0 { askCancel = nil } }), titleVisibility: .visible) {
            Button(Str.billing_cancel_at_end, role: .destructive) { if let p = askCancel { Task { await act { await BillingRepository.shared.cancel(p.family) } } } }
            Button(Str.billing_keep, role: .cancel) {}
        } message: { Text(F(Str.billing_cancel_body, BillingText.date(askCancel?.endsAt))) }
        .alert(Str.billing_redeem, isPresented: $redeemOpen) {
            TextField(Str.billing_coupon, text: $redeemText).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(Str.billing_redeem_go) { let c = redeemText; redeemText = ""; Task { await redeem(c) } }
            Button(Str.billing_cancel, role: .cancel) { redeemText = "" }
        }
        .alert(Str.billing_gstin, isPresented: $gstinOpen) {
            TextField("GSTIN", text: $gstinText).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(Str.billing_save) { let c = gstinText; Task { await saveGstin(c) } }
            if me?.billingGstin != nil { Button(Str.billing_remove, role: .destructive) { Task { await saveGstin(nil) } } }
            Button(Str.billing_cancel, role: .cancel) {}
        } message: { Text(Str.billing_gstin_body) }
        .alert(Str.billing_success_title, isPresented: Binding(get: { success != nil }, set: { if !$0 { success = nil } })) {
            Button(Str.billing_done) {}
        } message: {
            Text([success?.title ?? "", success?.endsAt.map { F(Str.billing_success_till, BillingText.date($0)) } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }

    @ViewBuilder
    private func home(_ me: BillingMe) -> some View {
        if let b = me.banner {
            Text(b.message).font(.inter(13, .medium))
                .foregroundStyle(b.type == "GRACE" ? AppColors.error : (b.type == "EXPIRED" ? AppColors.body : AppColors.amber))
        }
        if !me.uncovered.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(F(Str.billing_uncovered, me.uncovered.map { $0.count > 0 ? "\($0.label.isEmpty ? $0.typeKey : $0.label) (\($0.count))" : $0.label }.joined(separator: ", ")))
                        .font(.inter(13, .medium)).foregroundStyle(AppColors.amber)
                    let have = me.plans.filter(\.live).map { $0.groupLabel.isEmpty ? $0.family : $0.groupLabel }.joined(separator: ", ")
                    if !have.isEmpty { Text(F(Str.billing_uncovered_have, have.lowercased())).font(.inter(12)).foregroundStyle(AppColors.body) }
                    Button(Str.billing_choose_plan) { path.append(.plans(group: me.uncovered.first?.group, highlight: nil)) }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        if me.plans.isEmpty {
            Section {
                Text(Str.billing_no_plan_body).font(.inter(13)).foregroundStyle(AppColors.body)
                NavigationLink(Str.billing_see_plans, value: BillingPage.plans(group: nil, highlight: nil))
            }
        }
        ForEach(me.plans) { p in planSection(p) }
        // Free card only while it matters: the free property is in use, or no plan yet.
        if let f = me.free, f.status == "IN_USE" || me.plans.isEmpty { freeSection(f) }
        let reports = me.balances.filter { $0.0 == "TENANT_REPORT" }.reduce(0) { $0 + $1.1 }
        let boosts = me.balances.filter { $0.0.hasPrefix("LISTING_BOOST") }.reduce(0) { $0 + $1.1 }
        if reports > 0 || boosts > 0 {
            Section(Str.billing_included) {
                if reports > 0 { Text(F(Str.billing_tenant_reports_left, reports)) }
                if boosts > 0 { Text(F(Str.billing_boosts_left, boosts)) }
            }
        }
        Section {
            NavigationLink(value: BillingPage.plans(group: nil, highlight: nil)) { Label(Str.billing_see_plans, systemImage: "square.grid.2x2") }
            NavigationLink(value: BillingPage.history) { Label(Str.billing_history, systemImage: "doc.text") }
            Button { redeemOpen = true } label: { Label(Str.billing_redeem, systemImage: "star") }
            NavigationLink(value: BillingPage.referral) { Label(Str.billing_refer, systemImage: "square.and.arrow.up") }
            Button { gstinText = me.billingGstin ?? ""; gstinOpen = true } label: {
                LabeledContent { Text(me.billingGstin ?? Str.billing_gstin_none).foregroundStyle(AppColors.body) } label: { Label(Str.billing_gstin, systemImage: "pencil") }
            }
        }
    }

    private func planSection(_ p: BillingOwnedPlan) -> some View {
        Section(p.groupLabel.isEmpty ? BillingStrings.groupName(p.family) : p.groupLabel) {
            HStack {
                Text(p.planName ?? Str.billing_status_none).font(.jakarta(18)).foregroundStyle(AppColors.ink)
                Spacer()
                if p.hasPlan { StatusChip(text: BillingStrings.status(p.status), tone: p.status == "ACTIVE" ? .green : (p.status == "GRACE" ? .red : .grey)) }
            }
            let end = BillingText.date(p.endsAt)
            if !end.isEmpty {
                Text(p.status == "GRACE" ? F(Str.billing_grace_until, BillingText.date(p.graceEndsAt))
                     : (p.status == "EXPIRED" || p.status == "CANCELLED") ? F(Str.billing_ended_on, end)
                     : p.cancelAtPeriodEnd ? F(Str.billing_cancels_on, end) : F(Str.billing_ends_on, end))
                    .font(.inter(13)).foregroundStyle(p.status == "GRACE" ? AppColors.error : AppColors.body)
            }
            Text(BillingStrings.covers(p.family, p.groupLabel, p.propertyTypes)).font(.inter(12)).foregroundStyle(AppColors.body)
            let word = p.family == BillingGroups.pg ? Str.billing_word_beds : Str.billing_word_units
            if let limit = p.unitLimit {
                VStack(alignment: .leading, spacing: 4) {
                    Text(F(Str.billing_units_of, p.unitsUsed, limit, word)).font(.inter(13))
                    ProgressView(value: Double(min(p.unitsUsed, limit)), total: Double(max(limit, 1))).tint(p.unitsUsed >= limit ? AppColors.error : AppColors.orange)
                }
            } else { Text(F(Str.billing_units_count, p.unitsUsed, word)).font(.inter(13)) }
            if let code = p.scheduledPlanCode {
                HStack {
                    Text(F(Str.billing_scheduled, humanize(code))).font(.inter(12)).foregroundStyle(AppColors.amber)
                    Spacer()
                    Button(Str.billing_keep_plan) { Task { await act { await BillingRepository.shared.keepPlan(p.family) } } }.font(.inter(12)).disabled(busy)
                }
            }
            if p.status == "ACTIVE" {
                if p.cancelAtPeriodEnd { Button(Str.billing_resume) { Task { await act { await BillingRepository.shared.resume(p.family) } } }.disabled(busy) }
                else { Button(Str.billing_cancel_at_end, role: .destructive) { askCancel = p }.disabled(busy) }
            }
        }
    }

    private func freeSection(_ f: BillingFree) -> some View {
        Section {
            Text(f.kind == "PG_BEDS" ? F(Str.billing_free_title_pg, f.pgBedsLimit) : Str.billing_free_title_unit).font(.jakarta(16)).foregroundStyle(AppColors.ink)
            switch f.status {
            case "AVAILABLE", "RESET": Text(Str.billing_free_available).font(.inter(13)).foregroundStyle(AppColors.body)
            case "USED_UP": Text(Str.billing_free_used).font(.inter(13)).foregroundStyle(AppColors.body)
            case "USED_ON_ANOTHER_ACCOUNT": Text(Str.billing_free_other_account).font(.inter(13)).foregroundStyle(AppColors.body)
            default:
                if f.kind == "PG_BEDS", let u = f.pgFreeUntil { Text(F(Str.billing_free_pg_until, BillingText.date(u))).font(.inter(13)).foregroundStyle(AppColors.body) }
                if f.listingLive, let e = f.listingEndsAt { Text(F(Str.billing_free_listing_live_until, BillingText.date(e))).font(.inter(13)).foregroundStyle(AppColors.body) }
                else if !f.listingLive {
                    Text(Str.billing_free_listing_off).font(.inter(13)).foregroundStyle(AppColors.body)
                    if f.listingRenewalsLeft > 0 { Button(Str.billing_free_renew) { Task { await act { await BillingRepository.shared.renewFreeListing() } } }.disabled(busy) }
                }
                if !f.firstTenancyUsed { Text(Str.billing_free_tenancy).font(.inter(12)).foregroundStyle(AppColors.muted) }
            }
        }
        .listRowBackground(AppColors.cream)
    }

    private func load() async {
        switch await BillingRepository.shared.me() { case .success(let m): me = m; error = nil; case .failure(let e): if me == nil { error = e.shown } }
    }
    private func act(_ call: () async -> Result<BillingMe, AppError>) async {
        guard !busy else { return }
        busy = true
        switch await call() { case .success(let m): me = m; case .failure(let e): snack = e.shown }
        busy = false
    }
    private func redeem(_ code: String) async {
        guard !code.trimmed.isEmpty else { return }
        switch await BillingRepository.shared.redeem(code) { case .success(let r): success = r; await load(); case .failure(let e): snack = e.shown }
    }
    private func saveGstin(_ code: String?) async {
        if let c = code, !c.trimmed.isEmpty, !BillingText.gstinOk(c) { snack = Str.billing_gstin_invalid; return }
        await act { await BillingRepository.shared.saveGstin(code) }
    }
}

// MARK: - Plans

struct BillingPlansView: View {
    let group: String?
    let highlight: String?
    let me: BillingMe?
    @State private var plans: [BillingPlan] = []
    @State private var tab = BillingGroups.residential
    @State private var selected: String?
    @State private var months: Int?
    @State private var error: String?

    private var groups: [String] { BillingGroups.sorted(plans.map(\.family)) }

    var body: some View {
        List {
            if let error { ErrorRetryView(message: error) { Task { await load() } }.listRowBackground(Color.clear) }
            else if plans.isEmpty { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            else {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(groups, id: \.self) { g in
                                Button(plans.first { $0.family == g }?.groupLabel.nilIfEmpty ?? BillingStrings.groupName(g)) { tab = g; pickDefault() }
                                    .buttonStyle(.bordered).tint(tab == g ? AppColors.orange : AppColors.body)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    // Buying or changing a plan isn't offered in the iOS app.
                    Text(Str.billing_ios_note).font(.inter(12)).foregroundStyle(AppColors.body).listRowBackground(Color.clear)
                }
                let current = me?.plan(tab)?.planCode
                ForEach(plans.filter { $0.family == tab }) { p in
                    Section { planCard(p, current: p.code == current) }
                        .listRowBackground(p.family == BillingGroups.all ? AppColors.orangeSoft : AppColors.card)
                }
                if tab != BillingGroups.all && groups.contains(BillingGroups.all) {
                    Button(Str.plan_req_complete) { tab = BillingGroups.all; pickDefault() }.listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle(Str.billing_see_plans)
        .task { await load() }
    }

    @ViewBuilder
    private func planCard(_ p: BillingPlan, current: Bool) -> some View {
        Button { selected = p.code } label: {
            VStack(alignment: .leading, spacing: 6) {
                if p.family == BillingGroups.all { Text(Str.billing_complete_highlight).font(.inter(12, .medium)).foregroundStyle(AppColors.orangeText) }
                HStack {
                    Text(p.name).font(.jakarta(17)).foregroundStyle(AppColors.ink)
                    Spacer()
                    if current { StatusChip(text: Str.billing_current, tone: .green) }
                    if p.code == highlight { StatusChip(text: Str.billing_suggested, tone: .orange) }
                }
                if let per = p.period(months) ?? p.periods.first {
                    Text(BillingText.rupees(per.pricePaise) + " / " + BillingStrings.period(per.months).lowercased()).font(.inter(15, .medium)).foregroundStyle(AppColors.orangeText)
                }
                let unit = p.unitLabel.isEmpty ? (p.family == BillingGroups.pg ? Str.billing_word_beds : Str.billing_word_units) : p.unitLabel
                Text(p.unitLimit.map { F(Str.billing_up_to, $0, unit) } ?? F(Str.billing_unlimited, unit)).font(.inter(12)).foregroundStyle(AppColors.body)
                Text(BillingStrings.covers(p.family, p.groupLabel, p.propertyTypes)).font(.inter(12)).foregroundStyle(AppColors.body)
                if !p.description.isEmpty { Text(p.description).font(.inter(13)).foregroundStyle(AppColors.body) }
                if p.periods.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(p.periods, id: \.months) { per in
                                Button(BillingStrings.period(per.months) + (per.savePercent > 0 ? " · " + F(Str.billing_save_percent, per.savePercent) : "")) { months = per.months }
                                    .buttonStyle(.bordered).controlSize(.small).tint(months == per.months ? AppColors.orange : AppColors.body)
                            }
                        }
                    }
                }
                if selected == p.code {
                    ForEach(p.features, id: \.key) { f in
                        let on = f.included != false && (f.value ?? 1) > 0
                        Label(f.value.map { F(Str.billing_feature_count, f.label, $0) } ?? f.label, systemImage: on ? "checkmark" : "xmark")
                            .font(.inter(13)).foregroundStyle(on ? AppColors.ink : AppColors.muted)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) { if selected == p.code { Rectangle().fill(AppColors.orange).frame(width: 3).padding(.leading, -16) } }
    }

    private func load() async {
        switch await BillingRepository.shared.plans() {
        case .success(let list):
            plans = list; error = nil
            let hp = highlight.flatMap { h in list.first { $0.code == h } }
            tab = hp?.family ?? group.flatMap { g in groups.contains(g) ? g : nil } ?? me?.plans.first { $0.hasPlan && groups.contains($0.family) }?.family ?? groups.first ?? BillingGroups.residential
            selected = hp?.code
            pickDefault(keep: hp != nil)
        case .failure(let e): error = e.shown
        }
    }
    private func pickDefault(keep: Bool = false) {
        let inTab = plans.filter { $0.family == tab }
        if !keep || !inTab.contains(where: { $0.code == selected }) { selected = me?.plan(tab)?.planCode.flatMap { c in inTab.contains { $0.code == c } ? c : nil } ?? inTab.first?.code }
        let plan = plans.first { $0.code == selected }
        if plan?.period(months) == nil { months = plan?.periods.first?.months }
    }
}

// MARK: - History

struct BillingHistoryView: View {
    @State private var items: [BillingHistoryItem] = []
    @State private var page = 0
    @State private var pages = 1
    @State private var loading = false
    @State private var error: String?
    @State private var pdf: (name: String, data: Data)?

    var body: some View {
        List {
            if items.isEmpty && loading { ProgressView().frame(maxWidth: .infinity) }
            else if items.isEmpty, let error { ErrorRetryView(message: error) { Task { await more() } } }
            else if items.isEmpty { EmptyStateView(icon: "doc.text", title: Str.billing_history_empty) }
            ForEach(items) { h in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(h.title).font(.inter(14, .medium))
                        Spacer()
                        Text(BillingText.rupees(h.totalPaise)).font(.inter(14, .medium))
                    }
                    HStack {
                        Text([BillingText.date(h.paidAt ?? h.createdAt), h.method ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                        Spacer()
                        StatusChip(text: BillingStrings.order(h.status), tone: h.status == "PAID" ? .green : (h.status == "FAILED" ? .red : (h.status == "CREATED" ? .amber : .grey)))
                    }
                    if h.refundedPaise > 0 { Text(F(Str.billing_refunded, BillingText.rupees(h.refundedPaise))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    if let inv = h.invoiceId {
                        Button { Task { if let d = await BillingRepository.shared.invoicePdf(inv) { pdf = ("SafeRent-invoice-\((h.invoiceNumber ?? inv).replacingOccurrences(of: "/", with: "-")).pdf", d) } } } label: {
                            Label(h.invoiceNumber ?? Str.billing_invoice, systemImage: "doc.richtext")
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
            if page < pages && !items.isEmpty { Button(Str.billing_load_more) { Task { await more() } }.disabled(loading) }
        }
        .navigationTitle(Str.billing_history)
        .task { if items.isEmpty { await more() } }
        .sheet(isPresented: Binding(get: { pdf != nil }, set: { if !$0 { pdf = nil } })) {
            if let pdf {
                NavigationStack {
                    PDFKitView(data: pdf.data)
                        .navigationTitle(Str.billing_invoice).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button(Str.billing_done) { self.pdf = nil } }
                            ToolbarItem(placement: .topBarLeading) {
                                if let url = shareURL(pdf) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") } }
                            }
                        }
                }
            }
        }
    }

    /// Temp copy of the invoice for the share sheet.
    private func shareURL(_ pdf: (name: String, data: Data)) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(pdf.name)
        return (try? pdf.data.write(to: u, options: .atomic)) != nil ? u : nil
    }

    private func more() async {
        guard !loading else { return }
        loading = true
        switch await BillingRepository.shared.history(page: page + 1) {
        case .success(let r): items += r.items.filter { n in !items.contains { $0.id == n.id } }; page += 1; pages = max(r.totalPages, page); error = nil
        case .failure(let e): error = e.shown
        }
        loading = false
    }
}

// MARK: - Referral

struct BillingReferralView: View {
    let paidBefore: Bool
    @State private var r: BillingReferral?
    @State private var error: String?
    @State private var code = ""
    @State private var applyError: String?
    @State private var snack: String?

    var body: some View {
        List {
            if let r {
                Section {
                    Text(F(Str.billing_referral_body, r.rewardDays)).font(.inter(14)).foregroundStyle(AppColors.body)
                    VStack(alignment: .leading) {
                        Text(Str.billing_referral_code).font(.inter(12)).foregroundStyle(AppColors.body)
                        Text(r.code).font(.jakarta(24)).foregroundStyle(AppColors.orangeText).textSelection(.enabled)
                        Text(F(Str.billing_referral_stats, r.joined, r.rewarded)).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                    ShareLink(item: F(Str.billing_referral_share_text, r.code)) { Label(Str.billing_referral_share, systemImage: "square.and.arrow.up") }
                }
                if r.referredBy == nil && !paidBefore {
                    Section(Str.billing_referral_have) {
                        TextField(Str.billing_referral_hint, text: Binding(get: { code }, set: { code = String($0.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(20)); applyError = nil }))
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        if let applyError { Text(applyError).font(.inter(12)).foregroundStyle(AppColors.error) }
                        Button(Str.billing_apply) { Task { await apply() } }.disabled(code.isEmpty)
                    }
                }
            } else if let error { ErrorRetryView(message: error) { Task { await load() } } }
            else { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle(Str.billing_refer)
        .task { await load() }
        .snackbar($snack)
    }

    private func load() async { switch await BillingRepository.shared.referral() { case .success(let x): r = x; error = nil; case .failure(let e): error = e.shown } }
    private func apply() async {
        switch await BillingRepository.shared.applyReferral(code) {
        case .success(let days): code = ""; snack = F(Str.billing_referral_applied, days); await load()
        case .failure(let e): applyError = e.shown
        }
    }
}

// MARK: - Labels

enum BillingStrings {
    static func groupName(_ g: String) -> String {
        switch g {
        case BillingGroups.residential: return Str.billing_tab_homes
        case BillingGroups.pg: return Str.billing_tab_pg
        case BillingGroups.commercial: return Str.billing_tab_commercial
        case BillingGroups.land: return Str.billing_tab_land
        case BillingGroups.all: return Str.billing_tab_complete
        default: return humanize(g)
        }
    }
    /// "Covers: Apartment, Villa" / "Covers: all homes and flats" / "Every property type".
    static func covers(_ family: String, _ groupLabel: String, _ types: [BillingTypeRef]?) -> String {
        if family == BillingGroups.all { return Str.billing_covers_every }
        if let t = types, !t.isEmpty { return F(Str.billing_covers, t.map(\.label).joined(separator: ", ")) }
        return F(Str.billing_covers_all, (groupLabel.isEmpty ? groupName(family) : groupLabel).lowercased())
    }
    static func period(_ m: Int) -> String { m == 1 ? Str.billing_monthly : (m == 12 ? Str.billing_yearly : (m == 24 ? Str.billing_two_years : F(Str.billing_unit_months, m))) }
    static func status(_ s: String) -> String {
        ["ACTIVE": Str.billing_status_active, "GRACE": Str.billing_status_grace, "EXPIRED": Str.billing_status_expired, "CANCELLED": Str.billing_status_cancelled][s] ?? Str.billing_status_none
    }
    static func order(_ s: String) -> String {
        ["PAID": Str.billing_order_paid, "FAILED": Str.billing_order_failed, "REFUNDED": Str.billing_order_refunded, "PARTIALLY_REFUNDED": Str.billing_order_refunded, "EXPIRED": Str.billing_order_expired][s] ?? Str.billing_order_pending
    }
}
