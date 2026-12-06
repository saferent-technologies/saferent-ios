//
//  Manage.swift
//  SafeRent
//
//  Landlord side: my properties, property detail, change requests, approval, leases, invitations,
//  applications, status history (Android ManageProperty.kt + Invitations.kt).
//

import Foundation

enum PropertySummaryCounts {
    static func countFor(_ s: PropertySummary, _ f: PropertyFilter) -> Int? {
        switch f {
        case .all: return s.total
        case .availableUnits: return s.unitsAvailable
        default: return (f.publicationStatus ?? f.activeStatus).map { s.byStatus[$0] ?? 0 }
        }
    }
    /// All, the selected tab and every tab with at least one property.
    static func visibleFilters(_ s: PropertySummary?, selected: PropertyFilter) -> [PropertyFilter] {
        PropertyFilter.allCases.filter { f in f == .all || f == selected || ((s.flatMap { countFor($0, f) }) ?? 1) > 0 }
    }
}

enum RevisionStatus: String {
    case draft = "DRAFT", pendingVerification = "PENDING_VERIFICATION", rejected = "REJECTED", approved = "APPROVED", discarded = "DISCARDED", unknown = "UNKNOWN"
    static func of(_ v: String?) -> RevisionStatus? {
        guard let v = v?.trimmed, !v.isEmpty else { return nil }
        return RevisionStatus(rawValue: v.uppercased()) ?? .unknown
    }
}

struct PropertyRevision: Equatable {
    var id: String
    var status: RevisionStatus
    var changedSections: [String] = []
    var createdAt = ""
    var submittedAt: String?
    var decidedAt: String?
    var moderationNote: String?
    var open: Bool { status == .draft || status == .rejected }
    var inReview: Bool { status == .pendingVerification }

    static func from(_ j: JSON?) -> PropertyRevision? {
        guard let j, j.object != nil, let s = RevisionStatus.of(j.text("status")) else { return nil }
        return PropertyRevision(id: j.text("id"), status: s, changedSections: (j["changedSections"]?.array ?? []).map(enumText),
                                createdAt: j.text("createdAt"), submittedAt: j.textOrNil("submittedAt"), decidedAt: j.textOrNil("decidedAt"),
                                moderationNote: j.textOrNil("moderationNote"))
    }
}

func isLiveListing(_ p: String) -> Bool { ["APPROVED", "PUBLISHED"].contains(p.uppercased()) }

enum InviteRules {
    private static let notApproved: Set<String> = ["DRAFT", "PENDING", "PENDING_VERIFICATION", "PENDING_APPROVAL", "REJECTED", "IN_REVIEW"]
    static func propertyAllows(_ p: Property) -> Bool { isLiveListing(p.publicationStatus) && (p.activeStatus.isEmpty || p.activeStatus.uppercased() == "ACTIVE") }
    static func placeAllows(_ v: [String: String]) -> Bool {
        !["approvalStatus", "verificationStatus", "publicationStatus", "moderationStatus"].compactMap { v[$0]?.trimmed.uppercased().nilIfEmpty }.contains { notApproved.contains($0) }
    }
}

enum PropertyFilter: String, CaseIterable, Identifiable {
    case all, live, underVerification, needsChanges, approved, drafts, inactive, archived, availableUnits
    var id: String { rawValue }
    var publicationStatus: String? {
        switch self { case .live: return "PUBLISHED"; case .underVerification: return "PENDING_VERIFICATION"; case .needsChanges: return "REJECTED"; case .approved: return "APPROVED"; case .drafts: return "DRAFT"; default: return nil }
    }
    var activeStatus: String? { self == .inactive ? "INACTIVE" : (self == .archived ? "ARCHIVED" : nil) }
    var label: String {
        switch self {
        case .all: return "All"; case .live: return "Live"; case .underVerification: return "Under verification"; case .needsChanges: return "Needs changes"
        case .approved: return "Approved"; case .drafts: return "Drafts"; case .inactive: return "Inactive"; case .archived: return "Archived"; case .availableUnits: return "Available units"
        }
    }
}

struct PropertyListItem: Equatable, Identifiable {
    var id: String
    var code = "", title = "", name = "", propertyTypeLabel = "", listingType = "", locality = "", city = ""
    var activeStatus = "ACTIVE", publicationStatus = "DRAFT"
    var completenessScore = 0
    var rentFrom = "", rentTo = ""
    var availableCount = 0, occupiedCount = 0
    var coverImageId: String?
    var wizardStep = 1
    var hasDraftChanges = false
    var changesStatus: RevisionStatus?

    static func from(_ o: JSON) -> PropertyListItem {
        PropertyListItem(id: o.text("id"), code: o.text("code"), title: o.text("title"), name: o.text("name"),
                         propertyTypeLabel: o.textOrNil("propertyTypeLabel") ?? o.text("propertyType"), listingType: o.text("listingType"),
                         locality: o.text("locality"), city: o.text("city"), activeStatus: o.textOrNil("activeStatus") ?? "ACTIVE",
                         publicationStatus: o.textOrNil("publicationStatus") ?? "DRAFT", completenessScore: o.int("completenessScore", 0),
                         rentFrom: o.text("rentFrom"), rentTo: o.text("rentTo"), availableCount: o.int("availableCount", 0),
                         occupiedCount: o.int("occupiedCount", 0), coverImageId: o.textOrNil("coverImageId"), wizardStep: o.int("wizardStep", 1),
                         hasDraftChanges: o.bool("hasDraftChanges"), changesStatus: RevisionStatus.of(o.text("changesStatus")))
    }
}

struct Page<T> {
    var items: [T]; var page: Int; var totalPages: Int; var total: Int
    var hasMore: Bool { page < totalPages }
    static func from(_ data: JSON, _ meta: JSON, requested: Int, _ item: (JSON) -> T?) -> Page<T> {
        let items = data.arrayAt("items").compactMap(item)
        let page = meta.int("page", requested)
        return Page(items: items, page: page, totalPages: meta.int("totalPages", page), total: meta.int("total", items.count))
    }
}

struct PropertyPermissions: Equatable { var manage = false, review = false, inspect = false, editRevision = false, submitRevision = false, discardRevision = false }

struct ApprovalBlocker: Equatable {
    static let ownerNotVerified = "OWNER_NOT_VERIFIED", ownershipProofRequired = "OWNERSHIP_PROOF_REQUIRED"
    var code: String; var message: String; var ownerKycSubmitted = false
}

struct PropertyApproval: Equatable {
    var ownerVerified = false, ownerKycSubmitted = false, ownershipProofVerified = false
    var blockers: [ApprovalBlocker] = []
    var canApprove = false, canApproveWithoutProof = false
    var confirmTitle = "", confirmMessage = ""
    var ownerBlocked: Bool { blockers.contains { $0.code == ApprovalBlocker.ownerNotVerified } }
    var proofBlocked: Bool { blockers.contains { $0.code == ApprovalBlocker.ownershipProofRequired } }
    static func from(_ j: JSON?) -> PropertyApproval? {
        guard let j, j.object != nil else { return nil }
        return PropertyApproval(ownerVerified: j.bool("ownerVerified"), ownerKycSubmitted: j.bool("ownerKycSubmitted"),
                                ownershipProofVerified: j.bool("ownershipProofVerified"),
                                blockers: j.arrayAt("blockers").map { ApprovalBlocker(code: $0.text("code").uppercased(), message: $0.text("message"), ownerKycSubmitted: $0.bool("ownerKycSubmitted")) },
                                canApprove: j.bool("canApprove"), canApproveWithoutProof: j.bool("canApproveWithoutProof"),
                                confirmTitle: j.text("confirmTitle"), confirmMessage: j.text("confirmMessage"))
    }
}

struct PropertyDetail: Equatable {
    var property: Property
    var can: PropertyPermissions
    var pendingRevision: PropertyRevision?
    var lastRevision: PropertyRevision?
    var approval: PropertyApproval?

    static func from(_ d: JSON) -> PropertyDetail? {
        guard let p = d.obj("property") else { return nil }
        let c = d.obj("can")
        return PropertyDetail(property: Property.from(p),
                              can: PropertyPermissions(manage: c?.bool("manage") ?? false, review: c?.bool("review") ?? false, inspect: c?.bool("inspect") ?? false,
                                                       editRevision: c?.bool("editRevision") ?? false, submitRevision: c?.bool("submitRevision") ?? false,
                                                       discardRevision: c?.bool("discardRevision") ?? false),
                              pendingRevision: .from(d.obj("pendingRevision")), lastRevision: .from(d.obj("lastRevision")), approval: .from(d.obj("approval")))
    }
}

struct ActionResult { var message: String; var property: Property?; var deleted = false; var archived = false }

struct Lease: Equatable, Identifiable {
    var id: String
    var status: String
    var place = "", placeCode = ""
    var unitId: String?, bedId: String?
    var monthlyRent = "", securityDeposit = ""
    var rentDueDay: Int?
    var startDate = "", endDate = ""
    var tenantName = ""
    var tenantPhone: String?
    var exitDate: String?
    var propertyId = "", propertyTitle = "", propertyType = "", propertyTypeLabel = ""

    static func from(_ o: JSON) -> Lease {
        let t = o.obj("tenant"), p = o.obj("property"), x = o.obj("exit")
        return Lease(id: o.text("id"), status: o.text("status"), place: o.text("place"), placeCode: o.text("placeCode"),
                     unitId: o.textOrNil("unitId"), bedId: o.textOrNil("bedId"), monthlyRent: o.text("monthlyRent"), securityDeposit: o.text("securityDeposit"),
                     rentDueDay: o.int("rentDueDay"), startDate: o.text("startDate"), endDate: o.text("endDate"),
                     tenantName: t?.text("fullName") ?? "", tenantPhone: t?.textOrNil("phoneNumber"),
                     exitDate: x.map { $0.textOrNil("moveOutDate") ?? $0.textOrNil("requestedAt") ?? $0.text("date") },
                     propertyId: o.textOrNil("propertyId") ?? p?.text("id") ?? "", propertyTitle: p?.text("title") ?? "",
                     propertyType: (p?.textOrNil("propertyType") ?? o.text("propertyType")).uppercased(),
                     propertyTypeLabel: p?.textOrNil("propertyTypeLabel") ?? o.text("propertyTypeLabel"))
    }
}

struct Invitation: Equatable, Identifiable {
    var id: String
    var code = "", target = "", status = "", recipientName = "", monthlyRent = "", expiresAt = ""
    var unitId: String?, bedId: String?
    var isPending: Bool { status.uppercased() == "PENDING" }
    static func from(_ o: JSON) -> Invitation {
        Invitation(id: o.text("id"), code: o.text("code"), target: o.text("target"), status: o.text("status"), recipientName: o.text("recipientName"),
                   monthlyRent: o.text("monthlyRent"), expiresAt: o.text("expiresAt"),
                   unitId: o.textOrNil("unitId") ?? o.obj("unit")?.textOrNil("id"), bedId: o.textOrNil("bedId") ?? o.obj("bed")?.textOrNil("id"))
    }
}

enum InviteLocks {
    static func units(_ i: [Invitation]) -> Set<String> { Set(i.filter(\.isPending).compactMap { $0.unitId?.nilIfEmpty }) }
    static func beds(_ i: [Invitation]) -> Set<String> { Set(i.filter(\.isPending).compactMap { $0.bedId?.nilIfEmpty }) }
    static func isLocked(_ i: [Invitation], unitId: String?, bedId: String?) -> Bool {
        if let b = bedId { return beds(i).contains(b) }
        if let u = unitId { return units(i).contains(u) }
        return false
    }
}

struct InvitationLink: Equatable {
    var url: String; var expiresAt = ""; var shareText = ""
    var shareMessage: String { shareText.isEmpty ? url : shareText }
    static func from(_ o: JSON?) -> InvitationLink? {
        guard let o, let u = o.textOrNil("url") else { return nil }
        return InvitationLink(url: u, expiresAt: o.text("expiresAt"), shareText: o.text("shareText"))
    }
}

struct InviteRequirements: Equatable {
    var askDetails = true
    var companyName = "OFF"
    var references = 0
    var backgroundVerification = false
    var documents: [String] = []
    var asksAnything: Bool { askDetails || companyName != "OFF" || references > 0 || backgroundVerification || !documents.isEmpty }
    static func from(_ j: JSON?) -> InviteRequirements? {
        guard let j, j.object != nil else { return nil }
        return InviteRequirements(askDetails: j.boolOrNil("askDetails") ?? true, companyName: j.textOrNil("companyName")?.uppercased() ?? "OFF",
                                  references: min(max(j.int("references", 0), 0), 2), backgroundVerification: j.bool("backgroundVerification"),
                                  documents: Array((j["documents"]?.array ?? []).map { $0.object != nil ? $0.text("key") : $0.string }.filter { !$0.isEmpty }.prefix(4)))
    }
    var json: [String: Any] {
        ["askDetails": askDetails, "companyName": companyName, "references": references, "backgroundVerification": backgroundVerification,
         "documents": Array(NSOrderedSet(array: documents).array.prefix(4))]
    }
}

struct CreateInvitation {
    var unitId: String?, bedId: String?
    var recipientName = "", recipientPhone = "", recipientEmail = ""
    var recipientUserId: String?
    var monthlyRent = "", securityDeposit = "", maintenanceCharges = ""
    var startDate = "", endDate = ""
    var rentDueDay: Int?, noticePeriodDays: Int?, lockInMonths: Int?
    var additionalTerms = ""
    var expiresInDays = 7
    var requirements: InviteRequirements?

    var body: JSON {
        var d: [String: Any?] = ["recipientName": recipientName.trimmed, "recipientEmail": recipientEmail.trimmed, "startDate": startDate,
                                 "additionalTerms": additionalTerms.trimmed, "expiresInDays": expiresInDays]
        if let unitId { d["unitId"] = unitId }
        if let bedId { d["bedId"] = bedId }
        if !recipientPhone.trimmed.isEmpty { d["recipientPhone"] = recipientPhone.trimmed }
        if let recipientUserId { d["recipientUserId"] = recipientUserId }
        if let v = Double(monthlyRent) { d["monthlyRent"] = v }
        if let v = Double(securityDeposit) { d["securityDeposit"] = v }
        if let v = Double(maintenanceCharges) { d["maintenanceCharges"] = v }
        if !endDate.isEmpty { d["endDate"] = endDate }
        if let rentDueDay { d["rentDueDay"] = rentDueDay }
        if let noticePeriodDays { d["noticePeriodDays"] = noticePeriodDays }
        if let lockInMonths { d["lockInMonths"] = lockInMonths }
        if let r = requirements, r.asksAnything { d["requirements"] = r.json }
        return JSON.body(d)
    }
}

struct InvitationCreated { var message: String; var invitation: Invitation; var link: InvitationLink? }

struct RentalApplication: Equatable, Identifiable {
    var id: String
    var status: String
    var proposedMoveIn = ""
    var occupants: Int?
    var message = "", unitNumber = "", bedNumber = "", tenantName = "", occupation = ""
    var familySize: Int?
    var currentCity = "", createdAt = ""
    static func from(_ o: JSON) -> RentalApplication {
        let t = o.obj("tenant"), pr = t?.obj("tenantProfile")
        return RentalApplication(id: o.text("id"), status: o.text("status"), proposedMoveIn: o.text("proposedMoveIn"), occupants: o.int("occupants"),
                                 message: o.text("message"), unitNumber: o.obj("unit")?.text("unitNumber") ?? "", bedNumber: o.obj("bed")?.text("bedNumber") ?? "",
                                 tenantName: t?.text("fullName") ?? "", occupation: pr?.text("occupation") ?? "", familySize: pr?.int("familySize"),
                                 currentCity: pr?.text("currentCity") ?? "", createdAt: o.text("createdAt"))
    }
}

struct ApplicationDecision { var approve: Bool; var startDate = ""; var months: Int?; var rentDueDay: Int?; var note = "" }

struct StatusChange: Identifiable {
    var id: String; var entityType = "", field = "", from = "", to = "", reason = "", createdAt = "", actorName = ""
    static func from(_ o: JSON) -> StatusChange {
        StatusChange(id: o.text("id"), entityType: o.text("entityType"), field: o.text("field"), from: o.text("from"), to: o.text("to"),
                     reason: o.text("reason"), createdAt: o.text("createdAt"), actorName: o.obj("actor")?.text("fullName") ?? "")
    }
}

enum PropertyAction: CaseIterable { case edit, editWithWarning, submit, resubmit, publish, unpublish, deactivate, activate, archive, deleteDraft, contactSupport }

enum PropertyActions {
    static func allowed(_ pub: String, _ active: String, canManage: Bool, revision: RevisionStatus? = nil) -> [PropertyAction] {
        guard canManage else { return [] }
        let p = pub.uppercased(), a = active.uppercased()
        if a == "ARCHIVED" { return [.contactSupport] }
        if a == "SUSPENDED" { return [] }
        var l: [PropertyAction] = []
        if p != "PENDING_VERIFICATION" && revision != .pendingVerification { l.append(.edit) }
        if a == "ACTIVE" && p == "DRAFT" { l.append(.submit) }
        if a == "ACTIVE" && p == "REJECTED" { l.append(.resubmit) }
        if a == "ACTIVE" && p == "APPROVED" { l.append(.publish) }
        if p == "PUBLISHED" { l.append(.unpublish) }
        if a == "INACTIVE" { l.append(.activate) }
        if a == "ACTIVE" && p != "DRAFT" { l.append(.deactivate) }
        l.append(p == "DRAFT" ? .deleteDraft : .archive)
        return l
    }
    static func allowed(_ d: PropertyDetail) -> [PropertyAction] {
        let l = allowed(d.property.publicationStatus, d.property.activeStatus, canManage: d.can.manage, revision: d.pendingRevision?.status)
        return d.property.hasTenants ? l.filter { $0 != .archive } : l
    }
    static func canSubmitChanges(_ d: PropertyDetail) -> Bool { d.pendingRevision?.open == true && d.can.submitRevision }
    static func canDiscardChanges(_ d: PropertyDetail) -> Bool { d.pendingRevision?.open == true && d.can.discardRevision }
    static func canEditChanges(_ d: PropertyDetail) -> Bool { d.pendingRevision?.inReview != true && (d.pendingRevision == nil || d.can.editRevision) }
    static let manualAvailability = ["AVAILABLE", "RESERVED", "UNDER_MAINTENANCE", "NOT_AVAILABLE"]
}

enum ChangeBadge { case unsent, inReview, rejected
    var label: String { switch self { case .unsent: return "Changes not sent"; case .inReview: return "Changes in review"; case .rejected: return "Changes need fixes" } }
    static func of(_ i: PropertyListItem) -> ChangeBadge? {
        switch i.changesStatus {
        case .draft: return i.hasDraftChanges ? .unsent : nil
        case .pendingVerification: return .inReview
        case .rejected: return .rejected
        default: return nil
        }
    }
}

/// Status chip text + tone for publication / active status.
enum PropertyStatusLabel {
    static func text(pub: String, active: String) -> String {
        switch active.uppercased() {
        case "ARCHIVED": return "Archived"
        case "INACTIVE": return "Inactive"
        case "SUSPENDED": return "Suspended"
        default: break
        }
        switch pub.uppercased() {
        case "PUBLISHED": return "Live"
        case "PENDING_VERIFICATION": return "Under verification"
        case "REJECTED": return "Needs changes"
        case "APPROVED": return "Approved"
        case "DRAFT": return "Draft"
        default: return humanize(pub)
        }
    }
}

// MARK: - Tenant details shared by the owner view and the tenant accept flow

struct TenantReference: Equatable { var name = ""; var relation = ""; var phone = "" }

struct AnsweredDetails: Equatable {
    var tenantType = "", employmentType = "", companyName = ""
    var adults: Int?, children: Int?
    var hasPets: Bool?
    var petDetails = ""
    var smokes: Bool?
    var stayMonths: Int?
    var references: [TenantReference] = []
    var backgroundConsentAt = ""
    var leaseActive = true
    var answeredAt = ""
}

struct DocShareState: Equatable { var key: String; var label: String; var shared: Bool }

struct TenantDetailsView: Equatable {
    var requirements: InviteRequirements?
    var details: AnsweredDetails?
    var documents: [DocShareState] = []
    var conflicts: [String] = []

    static func from(_ o: JSON) -> TenantDetailsView {
        let d = o.obj("details")
        return TenantDetailsView(
            requirements: .from(o.obj("requirements")),
            details: d.map { it in
                AnsweredDetails(tenantType: it.text("tenantType").uppercased(), employmentType: it.text("employmentType").uppercased(),
                                companyName: it.text("companyName"), adults: it.int("adults"), children: it.int("children"),
                                hasPets: it.boolOrNil("hasPets"), petDetails: it.text("petDetails"), smokes: it.boolOrNil("smokes"),
                                stayMonths: it.int("stayMonths"),
                                references: it.arrayAt("references").map { TenantReference(name: $0.text("name"), relation: $0.text("relation"), phone: $0.text("phone")) },
                                backgroundConsentAt: it.text("backgroundConsentAt"), leaseActive: it.boolOrNil("leaseActive") ?? true, answeredAt: it.text("answeredAt"))
            },
            documents: o.arrayAt("documents").map { DocShareState(key: $0.text("key"), label: $0.text("label"), shared: $0.bool("shared")) },
            conflicts: o.strings("conflicts"))
    }
}

/// "2026-11-25T10:00:00Z" / "2026-11-25" → "25 Nov 2026".
nonisolated enum DateText {
    static func pretty(_ s: String) -> String {
        if let d = SimpleDate.parse(String(s.prefix(10))) { return d.pretty }
        return s
    }
    static func dateTime(_ s: String) -> String {
        guard let d = ISODate.parse(s) else { return pretty(s) }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
}
