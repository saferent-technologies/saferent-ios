//
//  TenantViews.swift
//  SafeRent
//
//  Tenant home pieces, my applications, lease invitation (accept with answers / decline), my leases,
//  and the review gate (Android TenantHome, MyApplications, InvitationScreen, TenantLeases, TenantReviewGate).
//

import SwiftUI
import Observation

// MARK: - Tenant home

@Observable
final class TenantHomeModel {
    var lease: LeaseSummary?
    var invitations: [TenantInvitation] = []
    var pending: [PendingReview] = []
    var loaded = false

    func load() async {
        async let l = BrowseRepository.shared.activeLease()
        async let i = InvitationRepository.shared.mine()
        async let p = LeaseRepository.shared.pendingReviews()
        if case .success(let v) = await l { lease = v }
        if case .success(let v) = await i { invitations = v }
        if case .success(let v) = await p { pending = v }
        loaded = true
    }
}

struct TenantHomeSection: View {
    let model: TenantHomeModel
    let explore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.invitations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(F(Str.my_invitations_title, model.invitations.count)).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                    ForEach(model.invitations) { inv in
                        NavigationLink(value: TenantRoute.invitation(inv.token)) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(inv.propertyTitle).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                                    Text(F(Str.my_invitations_from, inv.landlordName)).font(.inter(12)).foregroundStyle(AppColors.body)
                                }
                                Spacer()
                                Text(Str.my_invitations_view).font(.inter(13, .medium)).foregroundStyle(AppColors.orangeText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .cardStyle(fill: AppColors.cream, stroke: AppColors.creamBorder)
            }
            if let l = model.lease {
                NavigationLink(value: TenantRoute.lease(l.id)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Str.lease_your_rental).font(.inter(12, .medium)).foregroundStyle(AppColors.body)
                        Text(F(Str.tenant_you_live_at, l.propertyTitle, l.place)).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                        if let d = l.rentDueDay { Text(F(Str.tenant_rent_due, Money.rupees(l.monthlyRent), d)).font(.inter(13)).foregroundStyle(AppColors.body) }
                        if !l.otherName.isEmpty { Text(F(Str.tenant_landlord, l.otherName)).font(.inter(13)).foregroundStyle(AppColors.body) }
                    }
                    .cardStyle()
                }
                .buttonStyle(.plain)
            } else if model.loaded {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Str.tenant_no_lease_title).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                    Text(Str.tenant_no_lease_body).font(.inter(13)).foregroundStyle(AppColors.body)
                    PrimaryButton(title: Str.tenant_explore_homes, systemImage: "magnifyingglass", action: explore).padding(.top, 6)
                }
                .cardStyle(fill: AppColors.cream, stroke: AppColors.creamBorder)
            }
            HStack(spacing: 10) {
                NavigationLink(value: TenantRoute.applications) { Label(Str.explore_my_applications, systemImage: "tray.full").frame(maxWidth: .infinity) }
                NavigationLink(value: TenantRoute.leases) { Label(Str.tenant_my_leases, systemImage: "doc.text").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered).tint(AppColors.orangeText)
        }
    }
}

// MARK: - Applications

struct MyApplicationsView: View {
    @State private var items: [TenantApplication] = []
    @State private var loading = true
    @State private var error: String?
    @State private var snack: String?

    var body: some View {
        List {
            if loading { ProgressView() }
            else if let error { ErrorRetryView(message: error) { Task { await load() } } }
            else if items.isEmpty { EmptyStateView(icon: "tray", title: Str.applications_empty) }
            ForEach(items) { a in
                NavigationLink(value: TenantRoute.listing(a.propertyId)) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(a.propertyTitle).font(.inter(15, .medium)); Spacer(); StatusChip(text: humanize(a.status), tone: tone(a.status)) }
                        Text([a.place, a.city].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                        if !a.proposedMoveIn.isEmpty { Text(F(Str.manage_move_in, DateText.pretty(a.proposedMoveIn))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    }
                }
                .swipeActions {
                    if a.status.uppercased() == "PENDING" {
                        Button(Str.listing_withdraw, role: .destructive) {
                            Task { switch await BrowseRepository.shared.withdraw(a.id) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown } }
                        }
                    }
                }
            }
        }
        .navigationTitle(Str.explore_my_applications)
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
    }

    private func tone(_ s: String) -> ChipTone {
        switch s.uppercased() { case "APPROVED": return .green; case "REJECTED", "WITHDRAWN": return .grey; default: return .amber }
    }

    private func load() async {
        let r = await BrowseRepository.shared.myApplications()
        loading = false
        switch r { case .success(let v): items = v; error = nil; case .failure(let e): error = e.shown }
    }
}

// MARK: - Invitation (tenant)

struct InvitationView: View {
    let token: String
    @State private var inv: TenantInvitation?
    @State private var error: String?
    @State private var notFound = false
    @State private var agree = false
    @State private var answers = TenantAnswers()
    @State private var answerErrors: [String: String] = [:]
    @State private var showAnswers = false
    @State private var declineOpen = false
    @State private var declineReason = ""
    @State private var busy = false
    @State private var done: (accepted: Bool, message: String)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let done { finished(done.accepted) }
            else if notFound { EmptyStateView(icon: "envelope.badge", title: Str.invitation_not_found, message: Str.invitation_not_found_body) }
            else if let error, inv == nil { ErrorRetryView(message: error) { Task { await load() } } }
            else if let i = inv { content(i) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .appBackground()
        .navigationTitle(Str.invitation_title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if inv == nil { await load() } }
        .alert(Str.invitation_decline_title, isPresented: $declineOpen) {
            TextField(Str.invitation_decline_reason, text: $declineReason)
            Button(Str.invitation_decline, role: .destructive) { Task { await decline() } }
            Button(Str.invitation_keep, role: .cancel) {}
        } message: { Text(Str.invitation_decline_body) }
        .sheet(isPresented: $showAnswers) { if let i = inv, let r = i.requirements { answersSheet(i, r) } }
    }

    private func load() async {
        switch await InvitationRepository.shared.invitation(token: token) {
        case .success(let i):
            inv = i
            if let r = i.requirements { answers = InviteAnswerRules.start(r, i.prefill) }
        case .failure(let e):
            if e.httpCode == 404 { notFound = true } else { error = e.shown }
        }
    }

    private func content(_ i: TenantInvitation) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(url: FileURLs.propertyImage(i.coverImageId)).frame(height: 170).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 16))
                if !i.recipientName.isEmpty { Text(F(Str.invitation_hi, i.recipientName)).font(.inter(15)).foregroundStyle(AppColors.body) }
                Text(i.landlordName.isEmpty ? Str.invitation_headline_plain : (i.target.isEmpty ? F(Str.invitation_headline, i.landlordName) : F(Str.invitation_headline_target, i.landlordName, i.target)))
                    .font(.jakarta(22)).foregroundStyle(AppColors.ink)
                Text([i.propertyTitle, i.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(14)).foregroundStyle(AppColors.body)
                StatusChip(text: statusText(i.status), tone: i.isPending ? .amber : (i.status == "ACCEPTED" ? .green : .grey))
                VStack(spacing: 8) {
                    KeyValueRow(key: Str.invitation_monthly_rent, value: Money.rupees(i.monthlyRent) + " " + Str.invitation_per_month)
                    if !i.securityDeposit.isEmpty { KeyValueRow(key: Str.invitation_deposit, value: Money.rupees(i.securityDeposit)) }
                    if !i.maintenanceCharges.isEmpty { KeyValueRow(key: Str.invitation_maintenance, value: Money.rupees(i.maintenanceCharges)) }
                    if !i.moveInTotal.isEmpty { Divider(); KeyValueRow(key: Str.invitation_move_in_total, value: Money.rupees(i.moveInTotal)) }
                }
                .cardStyle()
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: Str.invitation_lease_terms)
                    KeyValueRow(key: Str.invitation_move_in, value: DateText.pretty(i.startDate))
                    KeyValueRow(key: Str.invitation_lease_ends, value: i.endDate.isEmpty ? Str.invitation_no_end : DateText.pretty(i.endDate))
                    if let d = i.rentDueDay { KeyValueRow(key: Str.invitation_rent_due, value: F(Str.invitation_rent_due_value, ordinal(d))) }
                    if let n = i.noticePeriodDays { KeyValueRow(key: Str.invitation_notice, value: F(Str.invitation_days, n)) }
                    if let l = i.lockInMonths { KeyValueRow(key: Str.invitation_lock_in, value: F(Str.invitation_months, l)) }
                }
                .cardStyle()
                if !i.additionalTerms.isEmpty {
                    VStack(alignment: .leading, spacing: 6) { SectionTitle(text: Str.invitation_other_terms); Text(i.additionalTerms).font(.inter(14)) }.cardStyle()
                }
                NavigationLink(Str.invitation_view_home, value: TenantRoute.listing(i.propertyId)).font(.inter(14, .medium)).tint(AppColors.orangeText)
                if i.isPending {
                    if !i.expiresAt.isEmpty { Text(F(Str.invitation_respond_by, DateText.dateTime(i.expiresAt))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    Text(Str.invitation_safety).font(.inter(13)).foregroundStyle(AppColors.amber)
                    Toggle(Str.invitation_agree, isOn: $agree).tint(AppColors.orange).font(.inter(14))
                    PrimaryButton(title: Str.invitation_accept, enabled: agree, loading: busy) {
                        if i.requirements != nil { showAnswers = true } else { Task { await accept(nil) } }
                    }
                    SecondaryButton(title: Str.invitation_decline) { declineOpen = true }
                } else {
                    Text(closedText(i.status)).font(.inter(14)).foregroundStyle(AppColors.body)
                }
            }
            .padding(16)
        }
    }

    private func answersSheet(_ i: TenantInvitation, _ r: InviteRequirements) -> some View {
        NavigationStack {
            Form {
                Text(F(Str.inv_answers_note, i.landlordName.isEmpty ? Str.inv_the_owner : i.landlordName)).font(.inter(13)).foregroundStyle(AppColors.body)
                if r.askDetails {
                    Section {
                        Picker(Str.inv_you_are, selection: $answers.tenantType) { Text(Str.inv_choose).tag(""); ForEach(InviteAnswerRules.tenantTypes, id: \.self) { Text(InviteLabels.tenantType($0)).tag($0) } }
                        err("details.tenantType")
                        Picker(Str.inv_employment, selection: $answers.employmentType) { Text(Str.inv_choose).tag(""); ForEach(InviteAnswerRules.employmentTypes, id: \.self) { Text(InviteLabels.employment($0)).tag($0) } }
                        err("details.employmentType")
                        Stepper("\(Str.inv_adults): \(answers.adults)", value: Binding(get: { Int(answers.adults) ?? 1 }, set: { answers.adults = String($0) }), in: 1...20)
                        Stepper("\(Str.inv_children): \(answers.children)", value: Binding(get: { Int(answers.children) ?? 0 }, set: { answers.children = String($0) }), in: 0...20)
                        Picker(Str.inv_have_pet, selection: Binding(get: { answers.hasPets.map { $0 ? 1 : 0 } ?? -1 }, set: { answers.hasPets = $0 < 0 ? nil : $0 == 1 })) {
                            Text(Str.inv_choose).tag(-1); Text(Str.inv_yes).tag(1); Text(Str.inv_no).tag(0)
                        }
                        if answers.hasPets == true { TextField(Str.inv_which_pet, text: $answers.petDetails) }
                        Picker(Str.inv_do_smoke, selection: Binding(get: { answers.smokes.map { $0 ? 1 : 0 } ?? -1 }, set: { answers.smokes = $0 < 0 ? nil : $0 == 1 })) {
                            Text(Str.inv_choose).tag(-1); Text(Str.inv_yes).tag(1); Text(Str.inv_no).tag(0)
                        }
                        TextField(Str.inv_stay_months, text: $answers.stayMonths.digits(max: 3)).keyboardType(.numberPad)
                        err("details.stayMonths")
                    }
                }
                if r.companyName != "OFF" {
                    TextField(InviteAnswerRules.companyRequired(r, answers) ? Str.inv_company_label : Str.inv_company_label_optional, text: $answers.companyName)
                    err("details.companyName")
                }
                ForEach(0..<min(r.references, answers.references.count), id: \.self) { idx in
                    Section(F(Str.inv_reference_n, idx + 1)) {
                        TextField(Str.inv_ref_name, text: $answers.references[idx].name); err("details.references.\(idx).name")
                        TextField(Str.inv_ref_relation, text: $answers.references[idx].relation); err("details.references.\(idx).relation")
                        TextField(Str.inv_ref_phone, text: $answers.references[idx].phone).keyboardType(.phonePad); err("details.references.\(idx).phone")
                    }
                }
                if r.backgroundVerification { Toggle(Str.inv_background_consent, isOn: $answers.backgroundConsent); err("details.backgroundConsent") }
                ForEach(InviteAnswerRules.warnings(r, answers, i.houseRules), id: \.self) { Text($0).font(.inter(12)).foregroundStyle(AppColors.amber) }
                if !r.documents.isEmpty { Text(F(Str.inv_docs_after, r.documents.map { InviteLabels.document($0) }.joined(separator: ", "))).font(.inter(12)).foregroundStyle(AppColors.body) }
                Text(Str.inv_answers_footer).font(.inter(11)).foregroundStyle(AppColors.body)
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.inv_answers_title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { showAnswers = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.inv_accept_with_details) {
                        answerErrors = InviteAnswerRules.validate(r, answers)
                        if answerErrors.isEmpty { Task { await accept(r) } }
                    }
                    .disabled(busy)
                }
            }
        }
    }

    @ViewBuilder private func err(_ k: String) -> some View {
        if let e = answerErrors[k] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
    }

    private func accept(_ r: InviteRequirements?) async {
        busy = true
        let res = await InvitationRepository.shared.accept(token: token, answers: r == nil ? nil : answers, requirements: r)
        busy = false
        switch res {
        case .success(let d): showAnswers = false; done = (true, d.message)
        case .failure(let e):
            if case .fieldIssues(let m, let issues) = e, !issues.isEmpty { answerErrors = issues; error = m } else { error = e.shown; showAnswers = false }
        }
    }

    private func decline() async {
        busy = true
        let res = await InvitationRepository.shared.reject(token: token, reason: declineReason)
        busy = false
        switch res { case .success(let d): done = (false, d.message); case .failure(let e): error = e.shown }
    }

    private func finished(_ accepted: Bool) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: accepted ? "checkmark.seal.fill" : "xmark.seal").font(.system(size: 54)).foregroundStyle(accepted ? AppColors.green : AppColors.body)
            Text(accepted ? Str.invitation_done_accepted : Str.invitation_done_declined).font(.jakarta(24))
            Text(accepted ? Str.invitation_done_accepted_body : Str.invitation_done_declined_body).font(.inter(15)).foregroundStyle(AppColors.body).multilineTextAlignment(.center)
            Spacer()
            PrimaryButton(title: Str.invitation_go_home) { dismiss() }
        }
        .padding(24)
    }

    private func statusText(_ s: String) -> String {
        switch s { case "PENDING": return Str.invitation_status_pending; case "ACCEPTED": return Str.invitation_status_accepted; case "REJECTED": return Str.invitation_status_declined
        case "REVOKED": return Str.invitation_status_withdrawn; default: return Str.invitation_status_expired }
    }
    private func closedText(_ s: String) -> String {
        switch s { case "ACCEPTED": return Str.invitation_closed_accepted; case "REJECTED": return Str.invitation_closed_declined; case "REVOKED": return Str.invitation_closed_withdrawn; default: return Str.invitation_closed_expired }
    }
}

func ordinal(_ n: Int) -> String {
    let s: String
    switch (n % 100, n % 10) { case (11...13, _): s = "th"; case (_, 1): s = "st"; case (_, 2): s = "nd"; case (_, 3): s = "rd"; default: s = "th" }
    return "\(n)\(s)"
}

// MARK: - My leases (tenant)

struct TenantLeasesView: View {
    @State private var all: [LeaseSummary] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if loading { ProgressView() } else if let error { ErrorRetryView(message: error) { Task { await load() } } }
            let active = all.first { $0.isActive }
            let past = all.filter { !$0.isActive }
            Section(Str.leases_active) {
                if let a = active { NavigationLink(value: TenantRoute.lease(a.id)) { row(a) } } else if !loading { Text(Str.leases_none_active).foregroundStyle(AppColors.body) }
            }
            Section(Str.leases_past) {
                if past.isEmpty && !loading { Text(Str.leases_none_past).foregroundStyle(AppColors.body) }
                ForEach(past) { l in NavigationLink(value: TenantRoute.lease(l.id)) { row(l) } }
            }
        }
        .navigationTitle(Str.leases_title)
        .refreshable { await load() }
        .task { await load() }
    }

    private func row(_ l: LeaseSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l.propertyTitle).font(.inter(15, .medium))
            Text(l.place).font(.inter(12)).foregroundStyle(AppColors.body)
            if !l.isActive, !(l.endedOn.isEmpty && l.endDate.isEmpty) { Text(F(Str.leases_ended_on, DateText.pretty(l.endedOn.isEmpty ? l.endDate : l.endedOn))).font(.inter(12)).foregroundStyle(AppColors.body) }
            else if !l.startDate.isEmpty { Text(F(Str.leases_period, DateText.pretty(l.startDate), l.endDate.isEmpty ? Str.invitation_no_end : DateText.pretty(l.endDate))).font(.inter(12)).foregroundStyle(AppColors.body) }
        }
    }

    private func load() async {
        let r = await LeaseRepository.shared.myLeases()
        loading = false
        switch r { case .success(let v): all = v; error = nil; case .failure(let e): error = e.shown }
    }
}

// MARK: - Review gate

/// Ended lease without a review → review it (and answer the deposit) before using SafeRent again.
struct ReviewGateView: View {
    let pending: [PendingReview]
    let onDone: () -> Void
    @State private var index = 0
    @State private var draft = ReviewDraft()
    @State private var form = ReviewForm()
    @State private var refund = ""
    @State private var amount = ""
    @State private var busy = false
    @State private var error: String?

    private var current: PendingReview? { pending.indices.contains(index) ? pending[index] : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let p = current {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(F(Str.gate_title, p.propertyTitle.isEmpty ? p.place : p.propertyTitle)).font(.jakarta(22))
                        Text(F(Str.gate_body, p.otherName)).font(.inter(14)).foregroundStyle(AppColors.body)
                        if !p.endedAt.isEmpty { Text(F(Str.gate_ended_on, DateText.pretty(p.endedAt))).font(.inter(12)).foregroundStyle(AppColors.body) }
                        if pending.count > 1 { Text(F(Str.gate_left, pending.count - index)).font(.inter(12)).foregroundStyle(AppColors.body) }
                        ReviewEditor(form: form, draft: $draft)
                        if p.asksDeposit {
                            Text(F(Str.gate_deposit_q, p.otherName, Money.rupees(p.depositAmount))).font(.inter(14, .medium))
                            Picker("", selection: $refund) {
                                Text(Str.gate_refund_yes).tag("YES"); Text(Str.gate_refund_partial).tag("PARTIAL"); Text(Str.gate_refund_no).tag("NO")
                            }
                            .pickerStyle(.segmented)
                            if refund == "PARTIAL" { LabeledField(label: Str.gate_refund_amount, text: $amount.money(), keyboard: .decimalPad) }
                            if refund == "NO" { Text(Str.gate_refund_no_note).font(.inter(12)).foregroundStyle(AppColors.body) }
                        }
                        if let error { Text(error).font(.inter(13)).foregroundStyle(AppColors.error) }
                        PrimaryButton(title: Str.gate_submit, enabled: draft.isComplete && (!p.asksDeposit || !refund.isEmpty), loading: busy) { Task { await submit(p) } }
                        Text(Str.gate_footer).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                    .padding(20)
                    .task(id: p.leaseId) {
                        draft = ReviewDraft(); refund = ""; amount = ""
                        if case .success(let info) = await LeaseRepository.shared.reviewInfo(p.leaseId) { form = info.form }
                    }
                }
            }
            .interactiveDismissDisabled()
        }
        .tint(AppColors.orange)
    }

    private func submit(_ p: PendingReview) async {
        busy = true
        defer { busy = false }
        if case .failure(let e) = await LeaseRepository.shared.postReview(p.leaseId, draft) { error = e.shown; return }
        if p.asksDeposit, case .failure(let e) = await LeaseRepository.shared.depositRefund(p.leaseId, answer: refund, amount: amount) { error = e.shown; return }
        error = nil
        if index + 1 < pending.count { index += 1 } else { onDone() }
    }
}

/// Stars per category + tags + text.
struct ReviewEditor: View {
    let form: ReviewForm
    @Binding var draft: ReviewDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(form.allCategories, id: \.key) { c in
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.label + (c.required ? " *" : "")).font(.inter(14, .medium))
                    HStack {
                        ForEach(1...5, id: \.self) { n in
                            Button { draft.ratings[c.key] = n } label: {
                                Image(systemName: (draft.ratings[c.key] ?? 0) >= n ? "star.fill" : "star").font(.system(size: 26)).foregroundStyle(AppColors.orange)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(F(Str.lease_review_stars, n))
                        }
                    }
                }
            }
            if !form.tags.isEmpty {
                Text(F(Str.lease_review_tags, 8)).font(.inter(13, .medium))
                FlowChips(items: form.tags.map { ($0, $0) }, state: { draft.tags.contains($0) ? "YES" : nil }) { t in
                    if draft.tags.contains(t) { draft.tags.remove(t) } else if draft.tags.count < 8 { draft.tags.insert(t) }
                }
            }
            TextField(Str.lease_review_text, text: Binding(get: { draft.text }, set: { draft.text = String($0.prefix(3000)) }), axis: .vertical).lineLimit(3...8).fieldBox()
            if !draft.isComplete { Text(Str.lease_review_overall_needed).font(.inter(12)).foregroundStyle(AppColors.body) }
        }
    }
}
