//
//  Compliance.swift
//  SafeRent
//
//  India compliance (Android Compliance.kt, ComplianceRepositoryImpl, ComplianceScreens): ownership
//  declaration, property tax, building approval, documents with expiry; per lease the rental agreement
//  and police verification. Private to the owner, managers and SafeRent.
//

import SwiftUI
import UniformTypeIdentifiers

struct PropertyCompliance: Equatable {
    var assessmentNumber = ""; var taxStatus: String?; var taxYear: String?; var taxAmount = ""
    var approvalNumber = "", approvalAuthority = ""; var approvalDate: String?
    var body: JSON {
        func opt(_ s: String?) -> Any { (s?.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? NSNull() }
        return JSON(any: ["assessmentNumber": opt(assessmentNumber), "propertyTaxStatus": opt(taxStatus), "propertyTaxPaidYear": taxStatus == "PAID" ? opt(taxYear) : NSNull(),
                          "propertyTaxAmount": Double(taxAmount).map { $0 as Any } ?? NSNull(), "buildingApprovalNumber": opt(approvalNumber),
                          "buildingApprovalAuthority": opt(approvalAuthority), "buildingApprovalDate": opt(approvalDate)])
    }
}
struct ComplianceDocument: Equatable, Identifiable { var docType: String; var label = ""; var whereApplicable = false; var uploaded = false; var documentId: String?; var status: String?; var expiryDate: String?; var expiryState: String?; var id: String { docType } }

enum ComplianceRules {
    static func fyOk(_ t: String) -> Bool {
        guard t.range(of: "^\\d{4}-\\d{2}$", options: .regularExpression) != nil else { return false }
        let a = Int(t.prefix(4))!, b = Int(t.suffix(2))!
        return (a + 1) % 100 == b
    }
    static func validate(_ c: PropertyCompliance) -> [String: String] {
        var e: [String: String] = [:]
        if c.taxStatus == "PAID" { if (c.taxYear ?? "").isEmpty { e["year"] = Str.comp_err_year } else if !fyOk(c.taxYear!) { e["year"] = Str.comp_err_year_format } }
        if !c.taxAmount.isEmpty, Double(c.taxAmount) == nil { e["amount"] = Str.comp_err_amount }
        if (c.approvalDate != nil || !c.approvalAuthority.isEmpty) && c.approvalNumber.trimmed.isEmpty { e["approval"] = Str.comp_err_approval }
        if let d = c.approvalDate.flatMap(SimpleDate.parse), d > .today() { e["approvalDate"] = Str.comp_err_future }
        return e
    }
    static func docLabel(_ t: String) -> String {
        switch t { case "PROPERTY_TAX_RECEIPT": return Str.comp_doc_tax; case "BUILDING_PERMISSION", "BUILDING_APPROVAL": return Str.comp_doc_building
        case "OCCUPANCY_CERTIFICATE": return Str.comp_doc_occupancy; case "FIRE_NOC": return Str.comp_doc_fire_noc; case "TRADE_LICENSE": return Str.comp_doc_trade
        case "SOCIETY_NOC": return Str.comp_doc_society; default: return humanize(t) }
    }
}

final class ComplianceRepository {
    static let shared = ComplianceRepository()
    private let api = APIClient.shared
    func load(_ pid: String) async -> Result<(OwnershipDeclaration, PropertyCompliance, [ComplianceDocument]), AppError> {
        Repo.call(await api.send("GET compliance", "GET", "api/v1/properties/\(pid)/compliance", noCache: true)) { r in
            let d = r.data.obj("declaration"), c = r.data.obj("compliance")
            let dec = OwnershipDeclaration(text: d?.text("text") ?? "", version: d?.textOrNil("version") ?? "v1", declaredAt: d?.textOrNil("declaredAt"), declaredBy: d?.textOrNil("declaredBy"), current: d?.bool("current") ?? false)
            let pc = PropertyCompliance(assessmentNumber: c?.text("assessmentNumber") ?? "", taxStatus: c?.textOrNil("propertyTaxStatus")?.uppercased(), taxYear: c?.textOrNil("propertyTaxPaidYear"),
                                        taxAmount: c?.double("propertyTaxAmount").map { Money.plain($0) } ?? "", approvalNumber: c?.text("buildingApprovalNumber") ?? "",
                                        approvalAuthority: c?.text("buildingApprovalAuthority") ?? "", approvalDate: c?.textOrNil("buildingApprovalDate").map { String($0.prefix(10)) })
            let docs = r.data.arrayAt("documents").compactMap { x in x.textOrNil("docType").map { ComplianceDocument(docType: $0.uppercased(), label: x.text("label"), whereApplicable: x.bool("whereApplicable"), uploaded: x.bool("uploaded"), documentId: x.textOrNil("documentId"), status: x.textOrNil("status")?.uppercased(), expiryDate: x.textOrNil("expiryDate").map { String($0.prefix(10)) }, expiryState: x.textOrNil("expiryState")?.uppercased()) } }
            return (dec, pc, docs)
        }
    }
    func save(_ pid: String, _ c: PropertyCompliance) async -> Result<String, AppError> { Repo.done(await api.send("PUT compliance", "PUT", "api/v1/properties/\(pid)/compliance", body: c.body)) }
    func lease(_ id: String) async -> Result<JSON, AppError> { Repo.call(await api.send("GET lease compliance", "GET", "api/v1/leases/\(id)/compliance", noCache: true)) { $0.data } }
    func saveLease(_ id: String, _ changes: [String: Any?]) async -> Result<String, AppError> {
        Repo.done(await api.send("PUT lease compliance", "PUT", "api/v1/leases/\(id)/compliance", body: JSON.body(changes)))
    }
}

/// Picks a JPG / PNG / PDF and uploads it as a property document.
struct DocumentUploadButton: View {
    let propertyId: String
    let docType: String
    let title: String
    var expiry: String? = nil
    let onDone: (Result<String, AppError>) -> Void
    @State private var pick = false
    @State private var busy = false
    var body: some View {
        Button(busy ? Str.comp_uploading : title) { pick = true }
            .buttonStyle(.bordered).controlSize(.small).disabled(busy)
            .fileImporter(isPresented: $pick, allowedContentTypes: [.pdf, .jpeg, .png]) { r in
                guard case .success(let url) = r else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: url) else { return }
                let ext = url.pathExtension.lowercased()
                let mime = ext == "pdf" ? "application/pdf" : (ext == "png" ? "image/png" : "image/jpeg")
                Task { busy = true; let res = await OwnerRepository.shared.uploadPropertyDocument(propertyId, data: d, mime: mime, docType: docType, expiryDate: expiry); busy = false; onDone(res) }
            }
    }
}

struct ComplianceView: View {
    let propertyId: String
    @State private var declaration = OwnershipDeclaration()
    @State private var form = PropertyCompliance()
    @State private var docs: [ComplianceDocument] = []
    @State private var errors: [String: String] = [:]
    @State private var agree = false
    @State private var snack: String?
    @State private var expiryFor: [String: String] = [:]

    var body: some View {
        Form {
            Section(Str.comp_declaration) {
                Text(declaration.text).font(.inter(13))
                if declaration.current, let by = declaration.declaredBy, let at = declaration.declaredAt { Text(F(Str.comp_declared_by, by, DateText.pretty(at))).font(.inter(12)).foregroundStyle(AppColors.green) }
                else if !declaration.text.isEmpty {
                    Toggle(Str.comp_i_agree, isOn: $agree).tint(AppColors.orange)
                    Button(Str.comp_declare) { Task { switch await OwnerRepository.shared.declare(propertyId, version: declaration.version) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.httpCode == 403 ? Str.comp_waiting_owner : e.shown } } }.disabled(!agree)
                }
            }
            Section(Str.comp_tax) {
                TextField(Str.comp_assessment_label, text: $form.assessmentNumber)
                Picker(Str.comp_tax, selection: Binding(get: { form.taxStatus ?? "" }, set: { form.taxStatus = $0.isEmpty ? nil : $0 })) {
                    Text(Str.safety_not_set).tag(""); Text(Str.comp_tax_paid).tag("PAID"); Text(Str.comp_tax_pending).tag("PENDING"); Text(Str.comp_tax_na).tag("NOT_APPLICABLE")
                }
                if form.taxStatus == "PAID" {
                    TextField(Str.comp_tax_year + " (2025-26)", text: Binding(get: { form.taxYear ?? "" }, set: { form.taxYear = String($0.filter { $0.isNumber || $0 == "-" }.prefix(7)) }))
                    if let e = errors["year"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
                    TextField(Str.comp_tax_amount, text: $form.taxAmount.money()).keyboardType(.decimalPad)
                }
            }
            Section(Str.comp_approval) {
                TextField(Str.comp_approval_number_hint, text: $form.approvalNumber)
                if let e = errors["approval"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
                TextField(Str.comp_approval_authority, text: $form.approvalAuthority)
                DateField(label: Str.comp_approval_date, iso: Binding(get: { form.approvalDate ?? "" }, set: { form.approvalDate = $0.isEmpty ? nil : $0 }), range: Date().addingTimeInterval(-80 * 365 * 86400)...Date(), error: errors["approvalDate"])
            }
            Section(Str.comp_documents) {
                Text(Str.comp_documents_note).font(.inter(11)).foregroundStyle(AppColors.body)
                ForEach(docs) { d in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text((d.label.isEmpty ? ComplianceRules.docLabel(d.docType) : d.label) + (d.whereApplicable ? " \(Str.comp_where_applicable)" : "")).font(.inter(14))
                            Spacer()
                            if d.uploaded { StatusChip(text: d.status == "VERIFIED" ? Str.comp_doc_verified : (d.status == "REJECTED" ? Str.comp_doc_rejected : Str.comp_doc_uploaded), tone: d.status == "VERIFIED" ? .green : (d.status == "REJECTED" ? .red : .amber)) }
                        }
                        if let x = d.expiryDate {
                            Text(d.expiryState == "EXPIRED" ? F(Str.comp_expired_on, DateText.pretty(x)) : (d.expiryState == "EXPIRING" ? F(Str.comp_expires_on, DateText.pretty(x)) : F(Str.comp_valid_till, DateText.pretty(x))))
                                .font(.inter(12)).foregroundStyle(d.expiryState == "EXPIRED" ? AppColors.error : (d.expiryState == "EXPIRING" ? AppColors.amber : AppColors.body))
                        }
                        HStack {
                            DateField(label: Str.comp_add_expiry, iso: Binding(get: { expiryFor[d.docType] ?? "" }, set: { expiryFor[d.docType] = $0 }), range: Date()...Date().addingTimeInterval(30 * 365 * 86400))
                            DocumentUploadButton(propertyId: propertyId, docType: d.docType, title: d.uploaded ? Str.comp_replace : Str.comp_upload, expiry: expiryFor[d.docType]) { r in
                                switch r { case .success: Task { await load() }; case .failure(let e): snack = e.shown }
                            }
                        }
                    }
                }
            }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.comp_title)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.comp_save) { Task { await save() } } } }
        .task { await load() }
        .snackbar($snack)
    }

    private func load() async {
        if case .success(let r) = await ComplianceRepository.shared.load(propertyId) { declaration = r.0; form = r.1; docs = r.2 }
    }
    private func save() async {
        errors = ComplianceRules.validate(form)
        guard errors.isEmpty else { return }
        switch await ComplianceRepository.shared.save(propertyId, form) { case .success(let m): snack = m.nilIfEmpty; case .failure(let e): snack = e.shown }
    }
}

struct LeaseComplianceView: View {
    let leaseId: String
    let propertyId: String?
    @State private var original: [String: String] = [:]
    @State private var v: [String: String] = [:]
    @State private var canAgreement = false
    @State private var canPolice = false
    @State private var error: String?
    @State private var snack: String?

    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(AppColors.error) }
            Section(Str.comp_agreement) {
                Picker(Str.comp_agreement, selection: b("agreementType")) {
                    Text(Str.comp_not_added).tag(""); Text(Str.comp_agr_registered).tag("REGISTERED"); Text(Str.comp_agr_notarized).tag("NOTARIZED"); Text(Str.comp_agr_estamp).tag("E_STAMP"); Text(Str.comp_agr_unregistered).tag("UNREGISTERED")
                }
                if v["agreementType"] == "REGISTERED" || v["agreementType"] == "E_STAMP" {
                    TextField(v["agreementType"] == "E_STAMP" ? Str.comp_estamp_no : Str.comp_registration_no, text: b("agreementRegistrationNumber"))
                } else if !(v["agreementType"] ?? "").isEmpty { TextField(Str.comp_document_no, text: b("agreementRegistrationNumber")) }
                TextField(Str.comp_office_hint, text: b("agreementOffice"))
                DateField(label: Str.comp_agreement_date, iso: b("agreementDate"), range: Date().addingTimeInterval(-20 * 365 * 86400)...Date())
                TextField(Str.comp_stamp_duty, text: b("stampDutyAmount").money()).keyboardType(.decimalPad)
                if let pid = propertyId { DocumentUploadButton(propertyId: pid, docType: "RENTAL_AGREEMENT", title: Str.comp_upload_agreement) { r in snack = (try? r.get()) ?? r.failureMessage } }
            }
            .disabled(!canAgreement)
            Section(Str.comp_police) {
                Picker(Str.comp_police, selection: b("policeVerificationStatus")) {
                    Text(Str.comp_police_not_started).tag("NOT_STARTED"); Text(Str.comp_police_submitted).tag("SUBMITTED"); Text(Str.comp_police_verified).tag("VERIFIED"); Text(Str.comp_police_not_required).tag("NOT_REQUIRED")
                }
                if ["SUBMITTED", "VERIFIED"].contains(v["policeVerificationStatus"] ?? "") {
                    TextField(Str.comp_police_ref_hint, text: b("policeVerificationRef"))
                    DateField(label: Str.comp_submitted_on, iso: b("policeVerificationSubmittedOn"), range: Date().addingTimeInterval(-5 * 365 * 86400)...Date())
                    if v["policeVerificationStatus"] == "VERIFIED" { DateField(label: Str.comp_verified_on, iso: b("policeVerificationVerifiedOn"), range: Date().addingTimeInterval(-5 * 365 * 86400)...Date()) }
                }
                Text(Str.comp_police_tip).font(.inter(11)).foregroundStyle(AppColors.body)
                if let pid = propertyId { DocumentUploadButton(propertyId: pid, docType: "POLICE_VERIFICATION", title: Str.comp_upload_ack) { r in snack = (try? r.get()) ?? r.failureMessage } }
            }
            .disabled(!canPolice)
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.comp_title)
        .toolbar { if canAgreement || canPolice { ToolbarItem(placement: .confirmationAction) { Button(Str.comp_save) { Task { await save() } } } } }
        .task { await load() }
        .snackbar($snack)
    }

    private func b(_ k: String) -> Binding<String> { Binding(get: { v[k] ?? "" }, set: { v[k] = $0 }) }

    private func load() async {
        switch await ComplianceRepository.shared.lease(leaseId) {
        case .success(let o):
            let a = o.obj("agreement"), p = o.obj("policeVerification"), c = o.obj("can")
            v = ["agreementType": a?.text("type").uppercased() ?? "", "agreementRegistrationNumber": a?.text("registrationNumber") ?? "", "agreementOffice": a?.text("office") ?? "",
                 "agreementDate": String((a?.text("date") ?? "").prefix(10)), "stampDutyAmount": a?.double("stampDutyAmount").map { Money.plain($0) } ?? "",
                 "policeVerificationStatus": p?.textOrNil("status")?.uppercased() ?? "NOT_STARTED", "policeVerificationRef": p?.text("reference") ?? "",
                 "policeVerificationSubmittedOn": String((p?.text("submittedOn") ?? "").prefix(10)), "policeVerificationVerifiedOn": String((p?.text("verifiedOn") ?? "").prefix(10))]
            original = v
            canAgreement = c?.bool("editAgreement") ?? false
            canPolice = c?.bool("editPoliceVerification") ?? false
            error = nil
        case .failure: error = Str.comp_lease_retry
        }
    }

    private func save() async {
        var changes: [String: Any?] = [:]
        for (k, new) in v where new.trimmed != (original[k] ?? "").trimmed {
            if k == "stampDutyAmount" { changes[k] = Double(new) } else { changes[k] = new.trimmed.isEmpty ? nil : new.trimmed }
        }
        guard !changes.isEmpty else { return }
        switch await ComplianceRepository.shared.saveLease(leaseId, changes) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }
}

extension Result where Failure == AppError {
    var failureMessage: String? { if case .failure(let e) = self { return e.shown }; return nil }
}
