//
//  LeaseDetailView.swift
//  SafeRent
//
//  One lease for tenant or landlord (Android LeaseDetailScreen): summary, contact, links to rent /
//  requests / documents / compliance / society / safety, and the close (move out) flow with undo
//  and reviews.
//

import SwiftUI
import Observation

@Observable
final class LeaseDetailModel {
    let id: String
    var lease: LeaseSummary?
    var exit: LeaseExitState?
    var review: LeaseReviewInfo?
    var loading = true
    var error: String?
    var busy = false
    var snack: String?

    init(id: String) { self.id = id }

    func load() async {
        loading = lease == nil
        async let l = LeaseRepository.shared.lease(id)
        async let x = LeaseRepository.shared.exitState(id)
        async let r = LeaseRepository.shared.reviewInfo(id)
        let (lr, xr, rr) = await (l, x, r)
        loading = false
        switch lr { case .success(let v): lease = v; error = nil; case .failure(let e): error = e.shown }
        if case .success(let v) = xr { exit = v }
        if case .success(let v) = rr { review = v }
    }

    func run(_ call: () async -> Result<(String, Bool), AppError>) async -> Bool {
        busy = true
        let r = await call()
        busy = false
        switch r {
        case .success(let (m, _)): snack = m.nilIfEmpty; await load(); return true
        case .failure(let e): snack = e.shown; return false
        }
    }

    var otherWord: String { exit?.isTenant == true ? Str.lease_the_landlord : Str.lease_the_tenant }
}

struct LeaseDetailView: View {
    @State private var model: LeaseDetailModel
    let isLandlord: Bool
    @Environment(\.openURL) private var openURL
    @State private var requestOpen = false
    @State private var acceptOpen = false
    @State private var declineOpen = false
    @State private var undoOpen = false
    @State private var undoDeclineOpen = false
    @State private var reviewOpen = false
    @State private var confirmCancel = false

    init(id: String, isLandlord: Bool) {
        _model = State(initialValue: LeaseDetailModel(id: id))
        self.isLandlord = isLandlord
    }

    var body: some View {
        Group {
            if model.loading { SkeletonList(rows: 3) }
            else if let e = model.error, model.lease == nil { ErrorRetryView(message: e) { Task { await model.load() } } }
            else if let l = model.lease { content(l) }
        }
        .appBackground()
        .navigationTitle(Str.lease_title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.lease == nil { await model.load() } }
        .refreshable { await model.load() }
        .snackbar($model.snack)
        .disabled(model.busy)
        .sheet(isPresented: $requestOpen) { ExitRequestSheet(model: model) }
        .sheet(isPresented: $acceptOpen) { ExitAcceptSheet(model: model) }
        .sheet(isPresented: $declineOpen) {
            TextSheet(title: Str.lease_decline_title, placeholder: Str.lease_decline_reason, button: Str.manage_reject, minLength: LeaseExitRules.declineMin) { note in
                (await model.run { await LeaseRepository.shared.declineExit(model.id, note: note) }) ? nil : model.snack
            }
        }
        .sheet(isPresented: $undoOpen) {
            TextSheet(title: Str.lease_undo_title, placeholder: Str.lease_undo_reason, button: Str.lease_send_request, minLength: LeaseExitRules.reasonMin) { r in
                (await model.run { await LeaseRepository.shared.requestUndo(model.id, reason: r) }) ? nil : model.snack
            }
        }
        .sheet(isPresented: $undoDeclineOpen) {
            TextSheet(title: Str.lease_undo_decline_title, placeholder: Str.lease_decline_reason, button: Str.manage_reject, minLength: LeaseExitRules.declineMin) { n in
                (await model.run { await LeaseRepository.shared.declineUndo(model.id, note: n) }) ? nil : model.snack
            }
        }
        .sheet(isPresented: $reviewOpen) { ReviewSheet(model: model) }
        .confirmationDialog(Str.lease_confirm_cancel, isPresented: $confirmCancel, titleVisibility: .visible) {
            Button(Str.lease_cancel_request, role: .destructive) { Task { _ = await model.run { await LeaseRepository.shared.cancelExit(model.id) } } }
            Button(Str.lease_not_now, role: .cancel) {}
        }
    }

    private func content(_ l: LeaseSummary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    StatusChip(text: l.isActive ? Str.lease_status_active : Str.lease_status_closed, tone: l.isActive ? .green : .grey)
                    Text(l.propertyTitle).font(.jakarta(22)).foregroundStyle(AppColors.ink)
                    Text(l.place).font(.inter(14)).foregroundStyle(AppColors.body)
                }
                VStack(spacing: 8) {
                    KeyValueRow(key: Str.lease_rent, value: Money.rupees(l.monthlyRent))
                    if !l.securityDeposit.isEmpty { KeyValueRow(key: Str.invitation_deposit, value: Money.rupees(l.securityDeposit)) }
                    if let d = l.rentDueDay { KeyValueRow(key: Str.invitation_rent_due, value: F(Str.lease_due_day, d)) }
                    KeyValueRow(key: Str.lease_started, value: DateText.pretty(l.startDate))
                    KeyValueRow(key: Str.invitation_lease_ends, value: l.endDate.isEmpty ? Str.invitation_no_end : DateText.pretty(l.endDate))
                    if !l.address.isEmpty { KeyValueRow(key: Str.lease_address, value: l.address) }
                }
                .cardStyle()
                if !l.otherName.isEmpty {
                    HStack {
                        Text(isLandlord ? F(Str.lease_tenant_name, l.otherName) : F(Str.lease_landlord_name, l.otherName)).font(.inter(14, .medium))
                        Spacer()
                        if !l.otherPhone.isEmpty, l.isActive {
                            Button { if let u = Links.call(l.otherPhone) { openURL(u) } } label: { Image(systemName: "phone.fill") }.buttonStyle(.bordered)
                            Button { if let u = Links.whatsapp(l.otherPhone) { openURL(u) } } label: { Image(systemName: "message.fill") }.buttonStyle(.bordered)
                        }
                    }
                    .tint(AppColors.orangeText)
                    .cardStyle(padding: 12)
                }
                links(l)
                exitSection
                if let r = model.review, r.eligible, !r.hasMyReview {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Str.lease_review_required).font(.inter(14)).foregroundStyle(AppColors.ink)
                        PrimaryButton(title: Str.lease_write_review) { reviewOpen = true }
                    }
                    .cardStyle(fill: AppColors.cream, stroke: AppColors.creamBorder)
                } else if model.review?.hasMyReview == true {
                    Text(Str.lease_review_done).font(.inter(13)).foregroundStyle(AppColors.green)
                }
            }
            .padding(16)
        }
    }

    private func links(_ l: LeaseSummary) -> some View {
        VStack(spacing: 8) {
            link(.rent, Str.lease_payments, "indianrupeesign.circle", l)
            link(.requests, Str.tab_requests, "wrench.and.screwdriver", l)
            link(.documents, Str.tab_documents, "doc.text", l)
            link(.compliance, Str.comp_title, "checkmark.seal", l)
            link(.society, Str.soc_title, "building.columns", l)
            link(.safety, l.status == "ACTIVE" && Prefs.activeRole != UserRole.landlord.rawValue ? Str.emergency_title : Str.safety_title, "cross.case", l)
            link(.comparison, Str.cmp_title, "arrow.left.arrow.right", l)
        }
    }

    private func link(_ f: FeatureLink, _ title: String, _ icon: String, _ l: LeaseSummary) -> some View {
        NavigationLink(value: ManageRoute.feature(f, propertyId: l.propertyId, leaseId: l.id)) {
            HStack {
                Image(systemName: icon).foregroundStyle(AppColors.orangeText).frame(width: 28)
                Text(title).font(.inter(15)).foregroundStyle(AppColors.ink)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(AppColors.muted)
            }
            .cardStyle(padding: 12)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var exitSection: some View {
        if let x = model.exit {
            VStack(alignment: .leading, spacing: 10) {
                if let o = x.open, o.isPending {
                    if o.canRespond {
                        Text(F(Str.lease_wants_to_close, model.otherWord.capitalized)).font(.inter(15, .medium))
                        Text(o.reason).font(.inter(14))
                        Text(F(Str.lease_h_move_out, DateText.pretty(o.moveOutDate))).font(.inter(13)).foregroundStyle(AppColors.body)
                        HStack {
                            Button(Str.invitation_decline, role: .destructive) { declineOpen = true }.buttonStyle(.bordered)
                            Spacer()
                            Button(Str.lease_accept) { acceptOpen = true }.buttonStyle(.borderedProminent).tint(AppColors.orange)
                        }
                    } else {
                        Text(F(Str.lease_waiting_for, model.otherWord)).font(.inter(15, .medium))
                        Text(F(Str.lease_h_move_out, DateText.pretty(o.moveOutDate))).font(.inter(13)).foregroundStyle(AppColors.body)
                        KeyValueRow(key: Str.lease_requested_on, value: DateText.pretty(o.createdAt))
                        if o.canCancel { Button(Str.lease_cancel_request, role: .destructive) { confirmCancel = true }.buttonStyle(.bordered) }
                    }
                } else if let o = x.open, o.isAccepted {
                    Text(F(Str.lease_closes_on, DateText.pretty(o.moveOutDate))).font(.inter(15, .medium))
                    if let by = o.respondedBy, let at = o.respondedAt { Text(F(Str.lease_agreed_by, by, DateText.pretty(at))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    if let u = o.undo {
                        if u.canRespond {
                            Text(F(Str.lease_undo_wants, model.otherWord.capitalized)).font(.inter(14, .medium))
                            Text(u.reason).font(.inter(13))
                            HStack {
                                Button(Str.invitation_decline, role: .destructive) { undoDeclineOpen = true }.buttonStyle(.bordered)
                                Spacer()
                                Button(Str.lease_undo_agree) { Task { _ = await model.run { await LeaseRepository.shared.acceptUndo(model.id) } } }.buttonStyle(.borderedProminent).tint(AppColors.orange)
                            }
                        } else {
                            Text(F(Str.lease_undo_waiting, model.otherWord)).font(.inter(14))
                            if u.canCancel { Button(Str.lease_undo_withdraw, role: .destructive) { Task { _ = await model.run { await LeaseRepository.shared.cancelUndo(model.id) } } }.buttonStyle(.bordered) }
                        }
                    } else if o.canUndo {
                        Button(Str.lease_undo_ask) { undoOpen = true }.buttonStyle(.bordered).tint(AppColors.orangeText)
                    }
                } else if x.isClosed {
                    if let c = x.history.first(where: { $0.status == "COMPLETED" })?.completedAt ?? x.endDate { Text(F(Str.lease_closed_on, DateText.pretty(c))).font(.inter(14)) }
                } else if x.canRequest {
                    Text(x.isTenant ? Str.lease_request_info_tenant : Str.lease_request_info_landlord).font(.inter(13)).foregroundStyle(AppColors.body)
                    SecondaryButton(title: x.isTenant ? Str.lease_leave : Str.lease_close, systemImage: "door.left.hand.open") { requestOpen = true }
                }
                if !x.history.isEmpty {
                    DisclosureGroup(F(Str.lease_history, x.history.count)) {
                        ForEach(x.history) { h in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(historyLabel(h.status)) · \(F(Str.lease_h_move_out, DateText.pretty(h.moveOutDate)))").font(.inter(13, .medium))
                                if !h.reason.isEmpty { Text(h.reason).font(.inter(12)).foregroundStyle(AppColors.body) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .tint(AppColors.ink)
                }
            }
            .cardStyle()
        }
    }

    private func historyLabel(_ s: String) -> String {
        switch s { case "DECLINED": return Str.lease_h_declined; case "CANCELLED": return Str.lease_h_cancelled; case "COMPLETED": return Str.lease_h_completed; case "ACCEPTED": return Str.lease_h_accepted; default: return humanize(s) }
    }
}

private struct ExitRequestSheet: View {
    let model: LeaseDetailModel
    @State private var reason = ""
    @State private var date = ""
    @State private var withReview = false
    @State private var draft = ReviewDraft()
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                let notice = model.exit?.noticePeriodDays
                if let n = notice { Text(F(Str.lease_notice_in_lease, n)).font(.inter(13)) }
                DateField(label: Str.lease_move_out, iso: $date, range: Calendar.current.startOfDay(for: Date())...Date().addingTimeInterval(730 * 86400))
                if let d = SimpleDate.parse(date), LeaseExitRules.isShortNotice(d, notice: notice), let n = notice {
                    Text(F(Str.lease_short_notice, n)).font(.inter(12)).foregroundStyle(AppColors.amber)
                }
                Section(Str.lease_reason) {
                    Menu(Str.inv_choose) {
                        ForEach(model.exit?.isTenant == true ? LeaseExitRules.tenantReasons : LeaseExitRules.landlordReasons, id: \.self) { r in Button(r) { reason = r + ". " } }
                    }
                    TextField(Str.lease_reason, text: $reason, axis: .vertical).lineLimit(3...6)
                    Text(F(Str.lease_reason_min, LeaseExitRules.reasonMin)).font(.inter(11)).foregroundStyle(AppColors.body)
                }
                Section {
                    Toggle(Str.lease_add_review, isOn: $withReview)
                    if withReview { ReviewEditor(form: model.review?.form ?? ReviewForm(), draft: $draft) }
                    Text(Str.lease_review_hidden_hint).font(.inter(11)).foregroundStyle(AppColors.body)
                }
            }
            .tint(AppColors.orange)
            .navigationTitle(model.exit?.isTenant == true ? Str.lease_leave : Str.lease_close)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.lease_send_request) { confirm = true }
                        .disabled(!LeaseExitRules.reasonOk(reason) || SimpleDate.parse(date) == nil || (withReview && !draft.isComplete))
                }
            }
            .onAppear { if date.isEmpty { date = LeaseExitRules.defaultMoveOut(model.exit?.noticePeriodDays).iso } }
            .confirmationDialog(F(Str.lease_confirm_send, DateText.pretty(date)), isPresented: $confirm, titleVisibility: .visible) {
                Button(Str.lease_send_request) {
                    Task {
                        if await model.run({ await LeaseRepository.shared.requestExit(model.id, reason: reason, moveOut: SimpleDate.parse(date)!, review: withReview ? draft : nil) }) { dismiss() }
                    }
                }
            }
        }
    }
}

private struct ExitAcceptSheet: View {
    let model: LeaseDetailModel
    @State private var note = ""
    @State private var withReview = false
    @State private var draft = ReviewDraft()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let d = model.exit?.open?.moveOutDate { Text(F(Str.lease_will_close_on, DateText.pretty(d))) }
                TextField(Str.lease_note_optional, text: $note, axis: .vertical)
                Toggle(Str.lease_add_review, isOn: $withReview)
                if withReview { ReviewEditor(form: model.review?.form ?? ReviewForm(), draft: $draft) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.lease_accept_title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.lease_accept) {
                        Task { if await model.run({ await LeaseRepository.shared.acceptExit(model.id, note: note, review: withReview ? draft : nil) }) { dismiss() } }
                    }
                    .disabled(withReview && !draft.isComplete)
                }
            }
        }
    }
}

private struct ReviewSheet: View {
    let model: LeaseDetailModel
    @State private var draft = ReviewDraft()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { ReviewEditor(form: model.review?.form ?? ReviewForm(), draft: $draft).padding(20) }
                .navigationTitle(Str.lease_write_review)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Str.lease_post_review) { Task { if await model.run({ await LeaseRepository.shared.postReview(model.id, draft) }) { dismiss() } } }.disabled(!draft.isComplete)
                    }
                }
        }
        .tint(AppColors.orange)
    }
}
