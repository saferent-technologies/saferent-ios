//
//  PropertyDetailView.swift
//  SafeRent
//
//  Landlord property page (Android PropertyDetailScreen + tabs): status banner, approval blockers,
//  change request, actions, units / rooms with availability and invites, invitations, applications,
//  documents, overview with history and links to the other tools.
//

import SwiftUI
import Observation

enum DetailTab: String, CaseIterable, Identifiable {
    case units, invitations, applications, documents, overview
    var id: String { rawValue }
}

@Observable
final class PropertyDetailModel {
    let propertyId: String
    var detail: PropertyDetail?
    var tab: DetailTab = .units
    var loading = true
    var error: String?
    var busy = false
    var snack: String?
    var invitations: [Invitation] = []
    var applications: [RentalApplication] = []
    var leases: [Lease] = []
    var history: [StatusChange] = []
    var historyPage = 1
    var historyMore = false

    init(propertyId: String) { self.propertyId = propertyId }

    var property: Property? { detail?.property }
    var actions: [PropertyAction] { detail.map { PropertyActions.allowed($0) } ?? [] }

    func load() async {
        loading = detail == nil
        error = nil
        let r = await ManageRepository.shared.detail(propertyId)
        loading = false
        switch r {
        case .success(let d): detail = d; await loadTab()
        case .failure(let e): error = e.shown
        }
    }

    func loadTab() async {
        switch tab {
        case .units:
            async let i = ManageRepository.shared.invitations(propertyId: propertyId, status: "PENDING")
            async let l = ManageRepository.shared.leases(propertyId: propertyId, active: true)
            if case .success(let v) = await i { invitations = v }
            if case .success(let v) = await l { leases = v }
        case .invitations:
            if case .success(let v) = await ManageRepository.shared.invitations(propertyId: propertyId, status: "ALL") { invitations = v }
        case .applications:
            if case .success(let v) = await ManageRepository.shared.applications(propertyId: propertyId, status: "PENDING") { applications = v }
        case .documents:
            if case .success(let docs) = await PropertyRepository.shared.documents(propertyId) { detail?.property.documents = docs }
        case .overview:
            historyPage = 1
            if case .success(let p) = await ManageRepository.shared.statusHistory(propertyId, page: 1) { history = p.items; historyMore = p.hasMore }
        }
    }

    func moreHistory() async {
        historyPage += 1
        if case .success(let p) = await ManageRepository.shared.statusHistory(propertyId, page: historyPage) { history += p.items; historyMore = p.hasMore }
    }

    func run(_ a: PropertyAction) async -> Bool {
        busy = true
        defer { busy = false }
        let repo = ManageRepository.shared
        let r: Result<ActionResult, AppError>
        switch a {
        case .submit, .resubmit: r = await repo.submit(propertyId)
        case .publish: r = await repo.publish(propertyId)
        case .unpublish: r = await repo.unpublish(propertyId)
        case .deactivate: r = await repo.setActive(propertyId, false)
        case .activate: r = await repo.setActive(propertyId, true)
        case .archive, .deleteDraft: r = await repo.archiveOrDelete(propertyId)
        default: return false
        }
        switch r {
        case .success(let res):
            snack = res.message.nilIfEmpty
            if res.deleted { return true }
            await load()
        case .failure(let e):
            if case .invalidState(_, let problems, _) = e, !problems.isEmpty { snack = problems.joined(separator: "\n") } else { snack = e.shown }
        }
        return false
    }

    func submitChanges() async {
        busy = true
        let r = await ManageRepository.shared.submitChanges(propertyId)
        busy = false
        switch r {
        case .success(let (m, _)): snack = m.nilIfEmpty; await load()
        case .failure(let e): snack = e.shown
        }
    }

    func discardChanges() async {
        busy = true
        let r = await ManageRepository.shared.discardChanges(propertyId)
        busy = false
        switch r {
        case .success(let (m, _)): snack = m.nilIfEmpty; await load()
        case .failure(let e): snack = e.shown
        }
    }

    func setUnit(_ u: PropertyUnit, _ status: String) async {
        let r = await ManageRepository.shared.setUnitAvailability(propertyId, unitId: u.id, version: u.version, status: status)
        switch r { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }

    func setBed(_ room: PropertyRoom, _ b: Bed, _ status: String) async {
        let r = await ManageRepository.shared.setBedAvailability(propertyId, roomId: room.id, bedId: b.id, version: b.version, status: status)
        switch r { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }

    func revoke(_ i: Invitation) async {
        switch await ManageRepository.shared.revokeInvitation(i.id) {
        case .success(let m): snack = m.nilIfEmpty; await loadTab()
        case .failure(let e): snack = e.shown
        }
    }

    func renew(_ i: Invitation) async -> InvitationLink? {
        switch await ManageRepository.shared.renewLink(invitationId: i.id, days: 7) {
        case .success(let l): return l
        case .failure(let e): snack = e.shown; return nil
        }
    }

    func review(approve: Bool, withoutProof: Bool, reason: String) async {
        busy = true
        let r = await ManageRepository.shared.review(propertyId, approve: approve, withoutProof: withoutProof, reason: reason)
        busy = false
        switch r { case .success(let a): snack = a.message.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }

    func lease(unitId: String?, bedId: String?) -> Lease? {
        leases.first { (bedId != nil && $0.bedId == bedId) || (bedId == nil && unitId != nil && $0.unitId == unitId) }
    }
}

struct InviteTarget: Identifiable, Equatable {
    var id: String { (unitId ?? "") + "|" + (bedId ?? "") }
    var unitId: String?
    var bedId: String?
    var label: String
    var rent: String
    var deposit: String
}

struct PropertyDetailView: View {
    @State private var model: PropertyDetailModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirm: PropertyAction?
    @State private var edit: AddPropertyRequest?
    @State private var invite: InviteTarget?
    @State private var decide: (RentalApplication, Bool)?
    @State private var shareLink: InvitationLink?
    @State private var detailsFor: Invitation?
    @State private var confirmDiscard = false
    @State private var rejectOpen = false
    @State private var rejectReason = ""

    init(propertyId: String, tab: DetailTab = .units) {
        let m = PropertyDetailModel(propertyId: propertyId)
        m.tab = tab
        _model = State(initialValue: m)
    }

    var body: some View {
        Group {
            if model.loading {
                SkeletonList(rows: 4)
            } else if let e = model.error, model.detail == nil {
                ErrorRetryView(message: e) { Task { await model.load() } }
            } else if let d = model.detail {
                content(d)
            }
        }
        .appBackground()
        .navigationTitle(model.property?.code ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let d = model.detail { ToolbarItem(placement: .topBarTrailing) { actionsMenu(d) } } }
        .task { if model.detail == nil { await model.load() } }
        .refreshable { await model.load() }
        .snackbar($model.snack)
        .confirmationDialog(Str.manage_confirm_generic, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible, presenting: confirm) { a in
            Button(Str.manage_confirm, role: [.archive, .deleteDraft, .deactivate, .unpublish].contains(a) ? .destructive : nil) {
                Task { if await model.run(a) { dismiss() } }
            }
        } message: { a in Text(confirmText(a)) }
        .confirmationDialog(Str.changes_discard_title, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(Str.changes_discard, role: .destructive) { Task { await model.discardChanges() } }
        } message: { Text(Str.changes_discard_body) }
        .fullScreenCover(item: $edit) { req in AddPropertyView(request: req) { edit = nil; Task { await model.load() } } }
        .sheet(item: $invite) { t in
            InviteTenantView(propertyId: model.propertyId, target: t) { link, message in
                invite = nil
                model.snack = message.nilIfEmpty
                shareLink = link
                Task { await model.loadTab() }
            }
        }
        .sheet(item: Binding(get: { decide.map { DecideItem(app: $0.0, approve: $0.1) } }, set: { if $0 == nil { decide = nil } })) { item in
            ApplicationDecisionView(app: item.app, approve: item.approve) { message in
                decide = nil
                model.snack = message.nilIfEmpty
                Task { await model.loadTab() }
            }
        }
        .sheet(item: Binding(get: { shareLink.map { LinkItem(link: $0) } }, set: { if $0 == nil { shareLink = nil } })) { item in
            InviteLinkSheet(link: item.link)
        }
        .sheet(item: $detailsFor) { inv in TenantDetailsSheet(invitation: inv) }
        .alert(Str.approval_reject_title, isPresented: $rejectOpen) {
            TextField(Str.approval_reject_reason, text: $rejectReason)
            Button(Str.approval_reject, role: .destructive) { Task { await model.review(approve: false, withoutProof: false, reason: rejectReason) } }
            Button(Str.add_property_cancel, role: .cancel) {}
        }
    }

    // MARK: Content

    private func content(_ d: PropertyDetail) -> some View {
        let p = d.property
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(url: FileURLs.propertyImage(p.coverImageId ?? p.images.first?.id))
                    .frame(height: 190).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 6) {
                    StatusChip(text: propertyStatusText(pub: p.publicationStatus, active: p.activeStatus), tone: propertyTone(pub: p.publicationStatus, active: p.activeStatus))
                    Text(p.title.isEmpty ? p.propertyTypeLabel : p.title).font(.jakarta(22)).foregroundStyle(AppColors.ink)
                    HStack {
                        Text(p.code).font(.inter(13, .medium)).foregroundStyle(AppColors.orangeText)
                        Button { UIPasteboard.general.string = p.code; model.snack = Str.manage_code_copied } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).tint(AppColors.body).accessibilityLabel(Str.manage_code_copied)
                    }
                    Text([p.addressLine, p.locality, p.city].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.inter(14)).foregroundStyle(AppColors.body)
                }
                banner(d)
                if let a = d.approval, !a.blockers.isEmpty || d.can.review { approvalCard(d, a) }
                changeCard(d)
                SegmentTabs(selection: Binding(get: { model.tab }, set: { model.tab = $0; Task { await model.loadTab() } }),
                            items: DetailTab.allCases.map { ($0, tabLabel($0, p)) })
                switch model.tab {
                case .units: unitsTab(d)
                case .invitations: invitationsTab
                case .applications: applicationsTab
                case .documents: documentsTab(p)
                case .overview: overviewTab(d)
                }
            }
            .padding(16)
        }
        .disabled(model.busy)
        .overlay { if model.busy { ProgressView().controlSize(.large).tint(AppColors.orange) } }
    }

    private func tabLabel(_ t: DetailTab, _ p: Property) -> String {
        switch t {
        case .units: return p.structure.usesRooms ? Str.manage_tab_rooms : Str.manage_tab_units
        case .invitations: return Str.manage_tab_invitations
        case .applications: return Str.manage_tab_applications
        case .documents: return Str.manage_tab_documents
        case .overview: return Str.manage_tab_overview
        }
    }

    @ViewBuilder
    private func banner(_ d: PropertyDetail) -> some View {
        let p = d.property
        let text: String? = {
            switch p.activeStatus.uppercased() {
            case "SUSPENDED": return Str.manage_banner_suspended
            case "INACTIVE": return Str.manage_banner_inactive
            case "ARCHIVED": return Str.manage_banner_archived
            default: break
            }
            switch p.publicationStatus.uppercased() {
            case "PENDING_VERIFICATION": return Str.manage_banner_pending
            case "APPROVED": return Str.manage_banner_approved
            case "REJECTED": return Str.manage_banner_rejected + (p.moderationNote.isEmpty ? "" : "\n" + p.moderationNote)
            default: return nil
            }
        }()
        if let text {
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(.inter(14)).foregroundStyle(AppColors.ink)
                if p.publicationStatus.uppercased() == "REJECTED" && d.can.manage {
                    SecondaryButton(title: Str.manage_fix_resubmit, systemImage: "pencil") { edit = AddPropertyRequest(propertyId: p.id) }
                }
                if p.publicationStatus.uppercased() == "APPROVED" && d.can.manage && p.activeStatus.uppercased() == "ACTIVE" {
                    PrimaryButton(title: Str.manage_action_publish) { confirm = .publish }
                }
            }
            .cardStyle(fill: AppColors.cream, stroke: AppColors.creamBorder)
        }
    }

    private func approvalCard(_ d: PropertyDetail, _ a: PropertyApproval) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(a.blockers, id: \.code) { b in
                Label(b.message, systemImage: b.code == ApprovalBlocker.ownerNotVerified ? "person.badge.shield.checkmark" : "doc.badge.ellipsis")
                    .font(.inter(14)).foregroundStyle(AppColors.ink)
                if d.can.manage && b.code == ApprovalBlocker.ownerNotVerified {
                    if b.ownerKycSubmitted { Text(Str.approval_owner_review).font(.inter(12)).foregroundStyle(AppColors.body) }
                    else { NavigationLink(Str.approval_verify_identity, value: ManageRoute.feature(.kyc, propertyId: d.property.id, leaseId: nil)).font(.inter(14, .medium)) }
                }
                if d.can.manage && b.code == ApprovalBlocker.ownershipProofRequired {
                    Text(Str.approval_upload_proof_note).font(.inter(12)).foregroundStyle(AppColors.body)
                    Button(Str.approval_upload_proof) { edit = AddPropertyRequest(propertyId: d.property.id, step: WizardStep.documents) }.font(.inter(14, .medium))
                }
            }
            if d.can.review {
                if a.canApprove {
                    PrimaryButton(title: Str.approval_approve) { Task { await model.review(approve: true, withoutProof: false, reason: "") } }
                } else if a.canApproveWithoutProof {
                    Text(Str.approval_without_proof_note).font(.inter(12)).foregroundStyle(AppColors.body)
                    PrimaryButton(title: Str.approval_without_proof) { Task { await model.review(approve: true, withoutProof: true, reason: "") } }
                }
                SecondaryButton(title: Str.approval_reject) { rejectReason = ""; rejectOpen = true }
            }
        }
        .cardStyle()
        .tint(AppColors.orangeText)
    }

    @ViewBuilder
    private func changeCard(_ d: PropertyDetail) -> some View {
        if let r = d.pendingRevision {
            VStack(alignment: .leading, spacing: 8) {
                Text(r.inReview ? Str.changes_pending_title : (r.status == .rejected ? Str.changes_rejected_title : Str.changes_draft_title))
                    .font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                if r.inReview { Text(F(Str.changes_pending_body, r.submittedAt.map { DateText.pretty($0) } ?? Str.changes_recently)).font(.inter(13)).foregroundStyle(AppColors.body) }
                else if r.status == .rejected, let n = r.moderationNote { Text(n).font(.inter(13)).foregroundStyle(AppColors.error) }
                else { Text(Str.changes_draft_body).font(.inter(13)).foregroundStyle(AppColors.body) }
                if !r.changedSections.isEmpty {
                    Text(F(Str.changes_changed, r.changedSections.map(sectionLabel).joined(separator: ", "))).font(.inter(12)).foregroundStyle(AppColors.body)
                }
                HStack {
                    if PropertyActions.canEditChanges(d) { Button(Str.changes_continue) { edit = AddPropertyRequest(propertyId: d.property.id) }.buttonStyle(.bordered) }
                    if PropertyActions.canDiscardChanges(d) { Button(Str.changes_discard, role: .destructive) { confirmDiscard = true }.buttonStyle(.bordered) }
                }
                if PropertyActions.canSubmitChanges(d) { PrimaryButton(title: Str.changes_submit) { Task { await model.submitChanges() } } }
            }
            .cardStyle(fill: AppColors.cream, stroke: AppColors.creamBorder)
            .tint(AppColors.orangeText)
        } else if let last = d.lastRevision, last.status == .approved, let at = last.decidedAt {
            Text(F(Str.changes_approved_note, DateText.pretty(at))).font(.inter(12)).foregroundStyle(AppColors.body)
        }
    }

    private func sectionLabel(_ s: String) -> String {
        switch s.lowercased() {
        case "basic": return Str.changes_section_basic; case "location": return Str.changes_section_location; case "building": return Str.changes_section_building
        case "units": return Str.changes_section_units; case "rooms": return Str.changes_section_rooms; case "pricing": return Str.changes_section_pricing
        case "utilities": return Str.changes_section_utilities; case "policies": return Str.changes_section_policies; case "amenities": return Str.changes_section_amenities
        case "photos", "images": return Str.changes_section_photos
        default: return humanize(s)
        }
    }

    private func actionsMenu(_ d: PropertyDetail) -> some View {
        Menu {
            ForEach(model.actions, id: \.self) { a in
                Button(role: [.archive, .deleteDraft].contains(a) ? .destructive : nil) { tap(a, d) } label: { Text(actionLabel(a)) }
            }
        } label: { Image(systemName: "ellipsis.circle") }
            .disabled(model.actions.isEmpty)
            .accessibilityLabel(Str.manage_actions)
    }

    private func tap(_ a: PropertyAction, _ d: PropertyDetail) {
        switch a {
        case .edit, .editWithWarning: edit = AddPropertyRequest(propertyId: d.property.id)
        case .contactSupport: if let u = URL(string: "mailto:\(ConfigStore.shared.current.support.email)") { openURL(u) }
        case .submit, .resubmit: Task { _ = await model.run(a) }
        default: confirm = a
        }
    }

    private func actionLabel(_ a: PropertyAction) -> String {
        switch a {
        case .edit, .editWithWarning: return Str.manage_action_edit
        case .submit: return Str.manage_action_submit
        case .resubmit: return Str.manage_action_resubmit
        case .publish: return Str.manage_action_publish
        case .unpublish: return Str.manage_action_unpublish
        case .deactivate: return Str.manage_action_deactivate
        case .activate: return Str.manage_action_activate
        case .archive: return Str.manage_action_archive
        case .deleteDraft: return Str.manage_action_delete_draft
        case .contactSupport: return Str.manage_action_contact_restore
        }
    }

    private func confirmText(_ a: PropertyAction) -> String {
        switch a {
        case .publish: return Str.manage_confirm_publish
        case .unpublish: return Str.manage_confirm_unpublish
        case .deactivate: return Str.manage_confirm_deactivate
        case .archive: return Str.manage_confirm_archive
        case .deleteDraft: return Str.manage_confirm_delete_draft
        case .editWithWarning: return Str.manage_confirm_edit_reverify
        default: return Str.manage_confirm_generic
        }
    }

    // MARK: Units / rooms

    @ViewBuilder
    private func unitsTab(_ d: PropertyDetail) -> some View {
        let p = d.property
        let canInvite = d.can.manage && InviteRules.propertyAllows(p)
        if d.can.manage && !InviteRules.propertyAllows(p) && p.publicationStatus.uppercased() != "DRAFT" {
            Text(Str.manage_invite_after_approval).font(.inter(12)).foregroundStyle(AppColors.body)
        }
        if p.structure.usesRooms {
            if p.rooms.isEmpty { EmptyStateView(icon: "bed.double", title: Str.manage_no_rooms) }
            ForEach(p.rooms) { room in
                VStack(alignment: .leading, spacing: 10) {
                    Text(F(Str.add_property_room_n, room.roomNumber)).font(.inter(16, .medium)).foregroundStyle(AppColors.ink)
                    if let rent = room.values["rentPerBed"], !rent.isEmpty { Text(Money.rupees(rent) + " / bed").font(.inter(13)).foregroundStyle(AppColors.body) }
                    ForEach(room.beds) { bed in
                        let lease = model.lease(unitId: nil, bedId: bed.id)
                        placeRow(title: bed.bedNumber, status: bed.availabilityStatus, values: [:], lease: lease,
                                 locked: InviteLocks.isLocked(model.invitations, unitId: nil, bedId: bed.id),
                                 canInvite: canInvite && InviteRules.placeAllows(["approvalStatus": room.values["approvalStatus"] ?? ""]),
                                 manage: d.can.manage,
                                 onStatus: { s in Task { await model.setBed(room, bed, s) } },
                                 onInvite: { invite = InviteTarget(unitId: nil, bedId: bed.id, label: "\(room.roomNumber) · \(bed.bedNumber)",
                                                                   rent: bed.rent ?? room.values["rentPerBed"] ?? "", deposit: room.values["securityDeposit"] ?? "") })
                    }
                }
                .cardStyle()
            }
        } else {
            if p.units.isEmpty { EmptyStateView(icon: "square.grid.2x2", title: Str.manage_no_units) }
            ForEach(p.units) { u in
                let lease = model.lease(unitId: u.id, bedId: nil)
                VStack(alignment: .leading, spacing: 8) {
                    placeRow(title: u.unitNumber.isEmpty ? u.code : u.unitNumber, status: u.values["availabilityStatus"] ?? "", values: u.values, lease: lease,
                             locked: InviteLocks.isLocked(model.invitations, unitId: u.id, bedId: nil),
                             canInvite: canInvite && InviteRules.placeAllows(u.values), manage: d.can.manage,
                             onStatus: { s in Task { await model.setUnit(u, s) } },
                             onInvite: { invite = InviteTarget(unitId: u.id, bedId: nil, label: u.unitNumber, rent: u.values["monthlyRent"] ?? p.pricing["monthlyRent"] ?? "",
                                                               deposit: u.values["securityDeposit"] ?? p.pricing["securityDeposit"] ?? "") })
                    let photos = p.images.filter { $0.unitId == u.id || u.imageIds.contains($0.id) }
                    if !photos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack { ForEach(photos) { RemoteImage(url: FileURLs.propertyImage($0.id)).frame(width: 96, height: 72).clipShape(RoundedRectangle(cornerRadius: 8)) } }
                        }
                    }
                }
                .cardStyle()
            }
        }
    }

    private func placeRow(title: String, status: String, values: [String: String], lease: Lease?, locked: Bool, canInvite: Bool, manage: Bool,
                          onStatus: @escaping (String) -> Void, onInvite: @escaping () -> Void) -> some View {
        let occupied = status.uppercased() == "OCCUPIED"
        let tone = UnitTone.of(status: status, availableFrom: values["availableFrom"] ?? "", availableNow: values["availableNow"].map { $0 == "true" })
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                Spacer()
                StatusChip(text: tone.text, tone: tone.chip)
            }
            if let l = lease {
                Text(l.startDate.isEmpty ? F(Str.unit_occupied_by, l.tenantName) : F(Str.unit_occupied_by_since, l.tenantName, DateText.pretty(l.startDate)))
                    .font(.inter(13)).foregroundStyle(AppColors.body)
                if let x = l.exitDate, !x.isEmpty { Text(F(Str.unit_moving_out_on, DateText.pretty(x))).font(.inter(12)).foregroundStyle(AppColors.amber) }
                else if !l.endDate.isEmpty { Text(F(Str.unit_lease_until, DateText.pretty(l.endDate))).font(.inter(12)).foregroundStyle(AppColors.body) }
                NavigationLink(Str.lease_view, value: ManageRoute.lease(l.id)).font(.inter(13, .medium)).tint(AppColors.orangeText)
            } else if let name = values["occupancy.tenantName"], !name.isEmpty {
                Text(F(Str.unit_occupied_by, name)).font(.inter(13)).foregroundStyle(AppColors.body)
            }
            HStack {
                if manage && !occupied {
                    Menu {
                        ForEach(PropertyActions.manualAvailability, id: \.self) { s in Button(availabilityLabel(s)) { onStatus(s) } }
                    } label: { Label(Str.manage_availability, systemImage: "slider.horizontal.3").font(.inter(13, .medium)) }
                    .buttonStyle(.bordered).controlSize(.small).tint(AppColors.body)
                }
                Spacer()
                if canInvite && !occupied {
                    if locked { Text(Str.manage_invite_pending_note).font(.inter(11)).foregroundStyle(AppColors.body).multilineTextAlignment(.trailing) }
                    else { Button(Str.manage_invite_tenant, action: onInvite).buttonStyle(.borderedProminent).controlSize(.small).tint(AppColors.orange) }
                }
            }
        }
    }

    // MARK: Invitations / applications / documents / overview

    @ViewBuilder
    private var invitationsTab: some View {
        if model.invitations.isEmpty { EmptyStateView(icon: "envelope", title: Str.manage_no_invitations) }
        ForEach(model.invitations) { i in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(i.recipientName).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                    Spacer()
                    StatusChip(text: humanize(i.status), tone: i.isPending ? .amber : (i.status.uppercased() == "ACCEPTED" ? .green : .grey))
                }
                Text([i.target, i.monthlyRent.isEmpty ? "" : Money.rupees(i.monthlyRent)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.inter(13)).foregroundStyle(AppColors.body)
                if i.isPending && !i.expiresAt.isEmpty { Text(F(Str.manage_expires, DateText.pretty(i.expiresAt))).font(.inter(12)).foregroundStyle(AppColors.body) }
                HStack {
                    if i.isPending {
                        Button(Str.manage_new_link) { Task { if let l = await model.renew(i) { shareLink = l } } }.buttonStyle(.bordered).controlSize(.small)
                        Button(Str.manage_revoke, role: .destructive) { Task { await model.revoke(i) } }.buttonStyle(.bordered).controlSize(.small)
                    }
                    if i.status.uppercased() == "ACCEPTED" {
                        Button(Str.inv_tenant_details) { detailsFor = i }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                .tint(AppColors.orangeText)
            }
            .cardStyle()
        }
    }

    @ViewBuilder
    private var applicationsTab: some View {
        if model.applications.isEmpty { EmptyStateView(icon: "tray", title: Str.manage_no_applications) }
        ForEach(model.applications) { a in
            VStack(alignment: .leading, spacing: 6) {
                Text(a.tenantName).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                Text([a.unitNumber, a.bedNumber, a.occupation, a.currentCity].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(13)).foregroundStyle(AppColors.body)
                if let f = a.familySize { Text(F(Str.manage_family, f)).font(.inter(12)).foregroundStyle(AppColors.body) }
                if !a.proposedMoveIn.isEmpty { Text(F(Str.manage_move_in, DateText.pretty(a.proposedMoveIn))).font(.inter(12)).foregroundStyle(AppColors.body) }
                if !a.message.isEmpty { Text(a.message).font(.inter(13)).foregroundStyle(AppColors.ink) }
                HStack {
                    Button(Str.manage_reject, role: .destructive) { decide = (a, false) }.buttonStyle(.bordered)
                    Spacer()
                    Button(Str.manage_approve) { decide = (a, true) }.buttonStyle(.borderedProminent).tint(AppColors.orange)
                }
            }
            .cardStyle()
        }
    }

    @ViewBuilder
    private func documentsTab(_ p: Property) -> some View {
        if p.documents.isEmpty { EmptyStateView(icon: "doc", title: Str.manage_no_documents) }
        ForEach(p.documents) { doc in
            HStack {
                Image(systemName: "doc.text").foregroundStyle(AppColors.orangeText)
                VStack(alignment: .leading) {
                    Text(humanize(doc.docType)).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                    if !doc.originalName.isEmpty { Text(doc.originalName).font(.inter(12)).foregroundStyle(AppColors.body) }
                }
                Spacer()
                StatusChip(text: humanize(doc.status), tone: doc.status.uppercased() == "VERIFIED" ? .green : (doc.status.uppercased() == "REJECTED" ? .red : .amber))
            }
            .cardStyle(padding: 12)
        }
    }

    @ViewBuilder
    private func overviewTab(_ d: PropertyDetail) -> some View {
        let p = d.property
        VStack(alignment: .leading, spacing: 10) {
            KeyValueRow(key: Str.prop_field_monthly_rent, value: p.rentFrom.isEmpty ? (p.pricing["monthlyRent"].map { Money.rupees($0) } ?? "") : Money.rupees(p.rentFrom))
            if let dep = p.pricing["securityDeposit"] { KeyValueRow(key: Str.prop_field_security_deposit, value: Money.rupees(dep)) }
            if let l = p.pricing["lockInPeriodMonths"] { KeyValueRow(key: Str.prop_field_lock_in_months, value: l) }
            if let n = p.pricing["noticePeriodDays"] { KeyValueRow(key: Str.prop_field_notice_days, value: n) }
            if p.completeness.score > 0 { KeyValueRow(key: F(Str.add_property_completeness, p.completeness.score), value: "") }
        }
        .cardStyle()
        if !p.description.isEmpty { Text(p.description).font(.inter(14)).foregroundStyle(AppColors.ink).cardStyle() }

        if d.can.manage && isLiveListing(p.publicationStatus) {
            VStack(spacing: 10) {
                featureLink(.visits, Str.visit_host_title, Str.visit_entry_note, "calendar", p.id)
                featureLink(.society, Str.soc_title, Str.soc_entry_note, "building.columns", p.id)
                featureLink(.safety, Str.safety_title, Str.safety_entry_note, "cross.case", p.id)
                featureLink(.compliance, Str.comp_title, Str.comp_entry_note, "checkmark.seal", p.id)
                featureLink(.qr, Str.qr_title, Str.qr_entry_note, "qrcode", p.id)
                featureLink(.register, Str.reg_title, Str.reg_entry_note, "sofa", p.id)
                if d.can.inspect || d.can.manage { featureLink(.inspections, Str.insp_title, Str.insp_entry_note, "checklist", p.id) }
            }
        }

        SectionTitle(text: Str.manage_tab_history)
        if model.history.isEmpty { Text(Str.manage_no_history).font(.inter(13)).foregroundStyle(AppColors.body) }
        ForEach(model.history) { h in
            VStack(alignment: .leading, spacing: 2) {
                Text("\(humanize(h.from)) → \(humanize(h.to))").font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
                Text(h.actorName.isEmpty ? DateText.dateTime(h.createdAt) : F(Str.manage_history_status, DateText.dateTime(h.createdAt), h.actorName))
                    .font(.inter(12)).foregroundStyle(AppColors.body)
                if !h.reason.isEmpty { Text(h.reason).font(.inter(12)).foregroundStyle(AppColors.body) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if model.historyMore { Button(Str.manage_load_more) { Task { await model.moreHistory() } }.tint(AppColors.orangeText) }
    }

    private func featureLink(_ f: FeatureLink, _ title: String, _ note: String, _ icon: String, _ pid: String) -> some View {
        NavigationLink(value: ManageRoute.feature(f, propertyId: pid, leaseId: nil)) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(AppColors.orangeText).frame(width: 32, height: 32).background(Circle().fill(AppColors.orangeSoft))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                    Text(note).font(.inter(12)).foregroundStyle(AppColors.body).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(AppColors.muted)
            }
            .cardStyle(padding: 12)
        }
        .buttonStyle(.plain)
    }
}

private struct DecideItem: Identifiable { let app: RentalApplication; let approve: Bool; var id: String { app.id + (approve ? "a" : "r") } }
private struct LinkItem: Identifiable { let link: InvitationLink; var id: String { link.url } }

/// Availability label for the manual statuses.
func availabilityLabel(_ s: String) -> String {
    switch s.uppercased() {
    case "AVAILABLE": return Str.unit_available_now
    case "RESERVED": return Str.unit_st_reserved
    case "UNDER_MAINTENANCE": return Str.unit_st_maintenance
    case "NOT_AVAILABLE": return Str.unit_st_not_available
    case "OCCUPIED": return Str.unit_occupied
    default: return humanize(s)
    }
}

enum UnitTone {
    case now, later(String), occupied, other(String)
    var text: String {
        switch self {
        case .now: return Str.unit_available_now
        case .later(let d): return F(Str.unit_available_from, DateText.pretty(d))
        case .occupied: return Str.unit_occupied
        case .other(let s): return availabilityLabel(s)
        }
    }
    var chip: ChipTone {
        switch self { case .now: return .green; case .later: return .blue; case .occupied: return .orange; case .other: return .grey }
    }
    static func of(status: String, availableFrom: String, availableNow: Bool?) -> UnitTone {
        switch status.uppercased() {
        case "OCCUPIED": return .occupied
        case "AVAILABLE", "":
            let now = availableNow ?? (SimpleDate.parse(String(availableFrom.prefix(10))).map { $0 <= .today() } ?? true)
            return now ? .now : .later(availableFrom)
        default: return .other(status)
        }
    }
}

// MARK: - Sheets

struct InviteLinkSheet: View {
    let link: InvitationLink
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Str.manage_link_ready).font(.jakarta(22)).foregroundStyle(AppColors.ink)
            Text(link.url).font(.inter(13)).foregroundStyle(AppColors.body).textSelection(.enabled)
            if !link.expiresAt.isEmpty { Text(F(Str.manage_expires, DateText.pretty(link.expiresAt))).font(.inter(12)).foregroundStyle(AppColors.body) }
            ShareLink(item: link.shareMessage) { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(AppColors.orange)
            SecondaryButton(title: copied ? Str.manage_link_copied : Str.manage_copy_link, systemImage: "doc.on.doc") {
                UIPasteboard.general.string = link.url; copied = true
            }
            Button(Str.ok) { dismiss() }.frame(maxWidth: .infinity).tint(AppColors.body)
        }
        .padding(24)
        .presentationDetents([.medium])
        .appBackground()
    }
}

struct ApplicationDecisionView: View {
    let app: RentalApplication
    let approve: Bool
    let onDone: (String) -> Void
    @State private var start = SimpleDate.today().iso
    @State private var months = "11"
    @State private var note = ""
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if approve {
                    DateField(label: Str.manage_invite_start, iso: $start, range: Date()...Date().addingTimeInterval(365 * 86400))
                    LabeledField(label: Str.manage_lease_months, text: $months.digits(max: 3), keyboard: .numberPad)
                }
                LabeledField(label: Str.manage_note, text: $note, axis: .vertical)
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .navigationTitle(F(approve ? Str.manage_approve_title : Str.manage_reject_title, app.tenantName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(approve ? Str.manage_approve : Str.manage_reject) {
                        Task {
                            busy = true
                            let r = await ManageRepository.shared.decide(applicationId: app.id, ApplicationDecision(approve: approve, startDate: start, months: Int(months), note: note))
                            busy = false
                            switch r { case .success(let m): onDone(m); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(busy || (approve && start.isEmpty))
                }
            }
        }
        .tint(AppColors.orange)
    }
}

/// Owner view of what the tenant answered (never logged).
struct TenantDetailsSheet: View {
    let invitation: Invitation
    @State private var view: TenantDetailsView?
    @State private var error: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(AppColors.error) }
                if let v = view {
                    if let d = v.details {
                        Section {
                            if !d.tenantType.isEmpty { LabeledContent(Str.inv_you_are, value: InviteLabels.tenantType(d.tenantType)) }
                            if !d.employmentType.isEmpty { LabeledContent(Str.inv_employment, value: InviteLabels.employment(d.employmentType)) }
                            if !d.companyName.isEmpty { LabeledContent(Str.inv_company, value: d.companyName) }
                            if let a = d.adults { LabeledContent(Str.inv_people, value: [F(Str.inv_adults_n, a), d.children.map { F(Str.inv_children_n, $0) } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")) }
                            if let p = d.hasPets { LabeledContent(Str.inv_pets, value: (p ? Str.inv_yes : Str.inv_no) + (d.petDetails.isEmpty ? "" : ", \(d.petDetails)")) }
                            if let s = d.smokes { LabeledContent(Str.inv_smokes, value: s ? Str.inv_yes : Str.inv_no) }
                            if let m = d.stayMonths { LabeledContent(Str.inv_stay, value: F(Str.inv_months_n, m)) }
                            if !d.backgroundConsentAt.isEmpty { LabeledContent(Str.inv_background, value: F(Str.inv_background_given, DateText.pretty(d.backgroundConsentAt))) }
                            if !d.leaseActive { Text(Str.inv_hidden_after_lease).font(.inter(12)).foregroundStyle(AppColors.body) }
                        }
                        if !d.references.isEmpty {
                            Section(Str.inv_references) {
                                ForEach(Array(d.references.enumerated()), id: \.offset) { _, r in
                                    HStack {
                                        VStack(alignment: .leading) { Text(r.name).font(.inter(14, .medium)); Text(r.relation).font(.inter(12)).foregroundStyle(AppColors.body) }
                                        Spacer()
                                        if let u = Links.call(r.phone) { Button(Str.inv_call) { openURL(u) }.buttonStyle(.bordered) }
                                    }
                                }
                            }
                        }
                    } else {
                        Text(Str.inv_details_none).foregroundStyle(AppColors.body)
                    }
                    if !v.documents.isEmpty {
                        Section(Str.inv_documents) {
                            ForEach(v.documents, id: \.key) { doc in LabeledContent(doc.label, value: doc.shared ? Str.inv_shared : Str.inv_not_shared) }
                        }
                    }
                } else if error == nil { ProgressView() }
            }
            .navigationTitle(Str.inv_tenant_details)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                switch await ManageRepository.shared.tenantDetails(invitationId: invitation.id) {
                case .success(let v): view = v
                case .failure(let e): error = e.shown
                }
            }
        }
        .tint(AppColors.orangeText)
    }
}

enum InviteLabels {
    static func tenantType(_ v: String) -> String {
        switch v { case "STUDENT": return Str.inv_tt_student; case "WORKING_PROFESSIONAL": return Str.inv_tt_working; case "FAMILY": return Str.inv_tt_family; default: return Str.inv_tt_other }
    }
    static func employment(_ v: String) -> String {
        switch v { case "SALARIED": return Str.inv_emp_salaried; case "SELF_EMPLOYED": return Str.inv_emp_self; case "STUDENT": return Str.inv_emp_student; case "NOT_WORKING": return Str.inv_emp_not_working; default: return Str.inv_emp_other }
    }
    static func document(_ v: String) -> String {
        switch v { case "ID_PROOF": return Str.inv_doc_id; case "PAN": return Str.inv_doc_pan; case "EMPLOYMENT_OR_STUDENT_ID": return Str.inv_doc_work_id; default: return Str.inv_doc_other }
    }
}
