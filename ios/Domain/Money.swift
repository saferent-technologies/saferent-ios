//
//  Money.swift
//  SafeRent
//
//  Rent dues, payment proofs, deposits, transactions, receipts; documents vault; owner KYC
//  (Android Rent.kt, Documents, Kyc.kt + repositories). Never logs amounts, ids or numbers.
//

import Foundation

// MARK: - Rent

enum RentBucket: String, CaseIterable { case expected = "EXPECTED", collected = "COLLECTED", overdue = "OVERDUE" }

struct RentReceipt: Equatable, Identifiable { var id: String; var number = "", amount = "", paidAt = "", mode = "", period = "" }

struct RentDue: Equatable, Identifiable {
    var id: String
    var leaseId = "", tenantName = "", propertyId = "", propertyTitle = "", place = "", amount = "", dueDate = "", status = "", paidAmount = "", paidAt = ""
    var daysOverdue: Int?
    var lastReminderAt: String?
    var canRemind = false
    var receipt: RentReceipt?
    var period = ""
    var requestStatus: String?, requestNote: String?
    var rentAmount = "", maintenanceAmount = ""
    var hasMaintenance: Bool { (Double(maintenanceAmount) ?? 0) > 0 }
    var requestPending: Bool { requestStatus == "PENDING" }
    var isPaid: Bool { status == "PAID" }

    static func receipt(_ r: JSON, _ parent: JSON) -> RentReceipt {
        RentReceipt(id: r.text("id"), number: r.text("number"), amount: r.textOrNil("amount") ?? parent.textOrNil("paidAmount") ?? parent.text("amount"),
                    paidAt: r.textOrNil("paidAt") ?? parent.text("paidAt"), mode: r.text("mode"), period: r.textOrNil("period") ?? parent.text("period"))
    }
    static func total(_ o: JSON) -> String {
        if let t = o.textOrNil("totalAmount") { return t }
        guard let rent = Double(o.text("rentAmount")) else { return o.text("amount") }
        return Money.plain(rent + (Double(o.text("maintenanceAmount")) ?? 0))
    }
    static func from(_ o: JSON) -> RentDue {
        let t = o.obj("tenant"), p = o.obj("property"), pr = o.obj("paymentRequest")
        return RentDue(id: o.text("id"), leaseId: o.text("leaseId"), tenantName: t?.textOrNil("fullName") ?? o.text("tenantName"),
                       propertyId: p?.textOrNil("id") ?? o.text("propertyId"), propertyTitle: p?.text("title") ?? "", place: o.text("place"),
                       amount: total(o), dueDate: o.text("dueDate"), status: o.text("status").uppercased(), paidAmount: o.text("paidAmount"),
                       paidAt: o.text("paidAt"), daysOverdue: o.int("daysOverdue"), lastReminderAt: o.textOrNil("lastReminderAt"), canRemind: o.bool("canRemind"),
                       receipt: o.obj("receipt").map { receipt($0, o) }, period: o.text("period"),
                       requestStatus: pr?.textOrNil("status")?.uppercased(), requestNote: pr?.textOrNil("rejectReason"),
                       rentAmount: o.text("rentAmount"), maintenanceAmount: o.text("maintenanceAmount"))
    }
}

struct RentTransaction: Equatable, Identifiable {
    var id: String
    var kind = "", direction = "IN", amount = "", status = "SUCCESS", tenantName = "", propertyTitle = "", place = "", at = "", mode = "", reference = ""
    var receipt: RentReceipt?
    var isIn: Bool { direction.uppercased() != "OUT" }
    var month: String { String(at.prefix(7)) }
    static func from(_ o: JSON) -> RentTransaction {
        let r = o.obj("receipt")
        return RentTransaction(id: o.text("id"), kind: (o.textOrNil("type") ?? o.text("kind")).uppercased(), direction: (o.textOrNil("direction") ?? "IN").uppercased(),
                               amount: o.text("amount"), status: (o.textOrNil("status") ?? "SUCCESS").uppercased(), tenantName: o.obj("tenant")?.textOrNil("fullName") ?? o.text("tenantName"),
                               propertyTitle: o.obj("property")?.text("title") ?? "", place: o.text("place"), at: o.textOrNil("paidAt") ?? o.text("createdAt"),
                               mode: o.text("mode"), reference: o.text("reference"),
                               receipt: r.map { RentReceipt(id: $0.text("id"), number: $0.text("number"), amount: $0.textOrNil("amount") ?? o.text("amount"),
                                                            paidAt: $0.textOrNil("paidAt") ?? o.text("paidAt"), mode: $0.textOrNil("mode") ?? o.text("mode"), period: $0.text("period")) }.flatMap { $0.id.isEmpty ? nil : $0 })
    }
}

struct DepositInfo: Equatable {
    var amount = "", paid = false, paidAmount = "", paidAt = ""
    var receipt: RentReceipt?
    var available: String?
    var usableAsRent = false
    var usable: String { paid ? (available ?? (paidAmount.isEmpty ? amount : paidAmount)) : "" }
    var canUseForRent: Bool { usableAsRent && (Double(usable) ?? 0) > 0 }
}

struct TenantPayments: Equatable {
    var deposit: DepositInfo?
    var dues: [RentDue] = []
    var pending: [RentDue] { dues.filter { !$0.isPaid }.sorted { $0.dueDate < $1.dueDate } }
    var paid: [RentDue] { dues.filter(\.isPaid).sorted { ($0.paidAt.isEmpty ? $0.dueDate : $0.paidAt) > ($1.paidAt.isEmpty ? $1.dueDate : $1.paidAt) } }
    var overdueCount: Int { pending.filter { $0.status == "OVERDUE" }.count }

    static func from(_ d: JSON) -> TenantPayments {
        let dep = d.obj("deposit").map { x in
            DepositInfo(amount: x.text("amount"), paid: x.boolOrNil("paid") ?? (x.text("status").uppercased() == "PAID"), paidAmount: x.text("paidAmount"), paidAt: x.text("paidAt"),
                        receipt: x.obj("receipt").map { RentDue.receipt($0, x) }, available: x.textOrNil("available"),
                        usableAsRent: x.bool("usableAsRent") || x.bool("depositUsableAsRent"))
        }
        return TenantPayments(deposit: dep.flatMap { !$0.amount.isEmpty || $0.paid ? $0 : nil }, dues: d.arrayAt("dues", "items").map { RentDue.from($0) })
    }
}

struct PaymentRequest: Equatable, Identifiable {
    var id: String
    var dueId = "", period = "", dueAmount = "", amount = "", transactionId = "", proofUrl = "", tenantName = "", propertyTitle = "", place = "", createdAt = ""
    var status = "PENDING", kind = "PROOF"
    var fromDeposit: Bool { kind == "DEPOSIT" }
    static func from(_ o: JSON) -> PaymentRequest {
        let due = o.obj("due")
        return PaymentRequest(id: o.text("id"), dueId: due?.textOrNil("id") ?? o.text("dueId"), period: due?.textOrNil("period") ?? o.text("period"),
                              dueAmount: due?.text("amount") ?? "", amount: o.text("amount"), transactionId: o.text("transactionId"), proofUrl: o.text("proofUrl"),
                              tenantName: o.obj("tenant")?.text("fullName") ?? "", propertyTitle: o.obj("property")?.text("title") ?? "", place: o.text("place"),
                              createdAt: o.text("createdAt"), status: (o.textOrNil("status") ?? "PENDING").uppercased(), kind: (o.textOrNil("type") ?? "PROOF").uppercased())
    }
}

enum PaymentProofRules {
    static func amountOk(_ a: String) -> Bool { (Double(a) ?? 0) > 0 }
    static func txnOk(_ t: String) -> Bool { t.trimmed.count >= 4 }
}

final class RentRepository {
    static let shared = RentRepository()
    private let api = APIClient.shared

    func dues(_ b: RentBucket, period: String?) async -> Result<(items: [RentDue], total: String, period: String), AppError> {
        Repo.call(await api.send("GET rent/dues", "GET", "api/v1/rent/dues", query: ["status": b.rawValue, "period": period?.nilIfEmpty], noCache: true)) { r in
            (r.data.arrayAt("items", "dues").map { RentDue.from($0) }, r.meta.textOrNil("total") ?? r.data.text("total"), r.meta.textOrNil("period") ?? r.data.text("period"))
        }
    }
    func remind(_ id: String) async -> Result<String, AppError> { Repo.done(await api.send("POST rent/remind", "POST", "api/v1/rent/dues/\(id)/remind", body: .object([:]))) }
    func transactions(page: Int) async -> Result<Page<RentTransaction>, AppError> {
        Repo.call(await api.send("GET rent/transactions", "GET", "api/v1/rent/transactions", query: ["page": String(page), "pageSize": "30"], noCache: true)) { r in
            let p = r.meta.int("page", page)
            return Page(items: r.data.arrayAt("items", "transactions").map { RentTransaction.from($0) }, page: p, totalPages: r.meta.int("totalPages", p), total: 0)
        }
    }
    func tenantPayments(leaseId: String) async -> Result<TenantPayments, AppError> {
        Repo.call(await api.send("GET lease payments", "GET", "api/v1/leases/\(leaseId)/payments", noCache: true)) { TenantPayments.from($0.data) }
    }
    func sendProof(dueId: String, amount: String, transactionId: String, jpeg: Data) async -> Result<String, AppError> {
        Repo.done(await api.upload("POST payment-request", "api/v1/rent/dues/\(dueId)/payment-requests", fields: ["amount": amount.trimmed, "transactionId": transactionId.trimmed],
                                   files: [("proof", "proof.jpg", "image/jpeg", jpeg)]))
    }
    func useDeposit(dueId: String) async -> Result<String, AppError> { Repo.done(await api.send("POST use-deposit", "POST", "api/v1/rent/dues/\(dueId)/use-deposit", body: .object([:]))) }
    func paymentRequests() async -> Result<[PaymentRequest], AppError> {
        Repo.call(await api.send("GET payment-requests", "GET", "api/v1/rent/payment-requests", query: ["status": "PENDING"], noCache: true)) { $0.data.arrayAt("items", "requests").map { PaymentRequest.from($0) } }
    }
    func approve(_ id: String, amount: String) async -> Result<String, AppError> {
        var b: [String: Any] = [:]
        if let a = Double(amount) { b["amount"] = a }
        return Repo.done(await api.send("POST payment-request/approve", "POST", "api/v1/rent/payment-requests/\(id)/approve", body: JSON(any: b)))
    }
    func reject(_ id: String, reason: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST payment-request/reject", "POST", "api/v1/rent/payment-requests/\(id)/reject", body: JSON(any: ["reason": reason.trimmed])))
    }
    func recordDeposit(leaseId: String, amount: String, receivedOn: String) async -> Result<String, AppError> {
        var b: [String: Any] = ["paidAt": receivedOn]
        if let a = Double(amount) { b["amount"] = a }
        return Repo.done(await api.send("POST lease deposit", "POST", "api/v1/leases/\(leaseId)/deposit", body: JSON(any: b)))
    }
    /// PDF bytes of a receipt (signed in).
    func receiptPdf(_ id: String) async -> Data? { await api.fileData("api/v1/rent/receipts/\(id)/pdf") }
}

// MARK: - Documents vault

struct DocType: Equatable, Identifiable { var key: String; var label: String; var pages = 1; var id: String { key } }
struct DocPage: Equatable { var id: String; var url: String; var mimeType: String }
struct DocShare: Equatable { var leaseId: String; var landlordName = "", propertyTitle = "", place = "", sharedAt = "" }
struct ShareTarget: Equatable, Identifiable { var leaseId: String; var landlordName = "", propertyTitle = "", place = ""; var id: String { leaseId } }
struct TenantDoc: Equatable, Identifiable {
    var id: String; var type = "", typeLabel = ""; var pages: [DocPage] = []; var uploadedAt = ""; var shares: [DocShare] = []
    static func from(_ o: JSON) -> TenantDoc {
        TenantDoc(id: o.text("id"), type: o.text("type").uppercased(), typeLabel: o.textOrNil("typeLabel") ?? o.text("type"),
                  pages: o.arrayAt("pages").compactMap { p in p.textOrNil("url").map { DocPage(id: p.text("id"), url: $0, mimeType: p.textOrNil("mimeType") ?? p.text("contentType")) } },
                  uploadedAt: o.textOrNil("uploadedAt") ?? o.text("createdAt"),
                  shares: o.arrayAt("shares").compactMap { s in s.textOrNil("leaseId").map { DocShare(leaseId: $0, landlordName: s.obj("landlord")?.textOrNil("fullName") ?? s.text("landlordName"), propertyTitle: s.text("propertyTitle"), place: s.text("place"), sharedAt: s.text("sharedAt")) } })
    }
}
struct DocumentVault: Equatable {
    var documents: [TenantDoc] = []; var types: [DocType] = []; var leases: [ShareTarget] = []
    static func from(_ o: JSON) -> DocumentVault? {
        guard o.object != nil else { return nil }
        return DocumentVault(documents: o.arrayAt("documents").map { TenantDoc.from($0) }.filter { !$0.id.isEmpty },
                             types: o.arrayAt("types").compactMap { t in t.textOrNil("key").map { DocType(key: $0, label: t.textOrNil("label") ?? $0, pages: t.int("pages") ?? 1) } },
                             leases: o.arrayAt("leases", "shareTargets").compactMap { l in (l.textOrNil("leaseId") ?? l.textOrNil("id")).map { ShareTarget(leaseId: $0, landlordName: l.obj("landlord")?.textOrNil("fullName") ?? l.text("landlordName"), propertyTitle: l.text("propertyTitle"), place: l.text("place")) } })
    }
}

final class DocumentsRepository {
    static let shared = DocumentsRepository()
    private let api = APIClient.shared
    func vault() async -> Result<DocumentVault, AppError> { Repo.call(await api.send("GET me/documents", "GET", "api/v1/me/documents", noCache: true)) { DocumentVault.from($0.data) } }
    private func mutate(_ r: Result<APIResponse, AppError>) async -> Result<DocumentVault, AppError> {
        switch r {
        case .success(let resp):
            if let v = DocumentVault.from(resp.data), !v.types.isEmpty || !v.documents.isEmpty { return .success(v) }
            return await vault()
        case .failure(let e): return .failure(e.withFieldIssues())
        }
    }
    func upload(type: String, pages: [Data], pdf: Data?) async -> Result<DocumentVault, AppError> {
        let files: [(field: String, filename: String, mime: String, data: Data)] = pdf.map { [("files", "document.pdf", "application/pdf", $0)] }
            ?? pages.enumerated().map { ("files", "page-\($0.offset).jpg", "image/jpeg", $0.element) }
        return await mutate(await api.upload("POST me/documents", "api/v1/me/documents", fields: ["type": type], files: files))
    }
    func delete(_ id: String) async -> Result<DocumentVault, AppError> { await mutate(await api.send("DELETE me/document", "DELETE", "api/v1/me/documents/\(id)")) }
    func share(_ id: String, leaseId: String) async -> Result<DocumentVault, AppError> { await mutate(await api.send("POST document/share", "POST", "api/v1/me/documents/\(id)/shares", body: JSON(any: ["leaseId": leaseId]))) }
    func unshare(_ id: String, leaseId: String) async -> Result<DocumentVault, AppError> { await mutate(await api.send("DELETE document/share", "DELETE", "api/v1/me/documents/\(id)/shares/\(leaseId)")) }
    func shared(leaseId: String) async -> Result<(tenant: String, docs: [TenantDoc]), AppError> {
        Repo.call(await api.send("GET lease/documents", "GET", "api/v1/leases/\(leaseId)/documents", noCache: true)) { ($0.data.obj("tenant")?.text("fullName") ?? "", $0.data.arrayAt("documents").map { TenantDoc.from($0) }) }
    }
}

// MARK: - KYC

enum IdDocType: String, CaseIterable {
    case aadhaarXml = "AADHAAR_XML", eaadhaarPdf = "EAADHAAR_PDF", pan = "PAN", passport = "PASSPORT"
    var needsNumber: Bool { self == .pan || self == .passport }
    var needsFile: Bool { !needsNumber }
    var photoSides: Int { self == .pan ? 1 : (self == .passport ? 2 : 0) }
}

struct KycIdentity: Equatable { var name = "", dob = "", gender = "", aadhaarLast4 = "", city = "", state = "", pincode = ""; var test = false; var nameMatch = "EXACT", documentType = "" }
struct KycDocument: Equatable { var id: String; var docType = "", status = "PENDING"; var rejectionReason: String? }
struct KycProperty: Equatable, Identifiable { var id: String; var code = "", title = "", city = "", publicationStatus = "", ownership = "MISSING"; var documents: [KycDocument] = [] }

struct KycStatus: Equatable {
    var stage = "NOT_STARTED"; var note: String?; var submittedAt: String?; var reviewedAt: String?; var provider = "off"
    var phoneVerified = false; var identity: KycIdentity?; var selfie = false; var properties: [KycProperty] = []
    var canEdit = false, canSubmit = false, promptDone = false
    var idTypes: Set<IdDocType> = []
    func allows(_ t: IdDocType) -> Bool { idTypes.isEmpty || idTypes.contains(t) }
    var isApproved: Bool { stage == "APPROVED" }
    var isSubmitted: Bool { stage == "SUBMITTED" }
    var isRejected: Bool { stage == "REJECTED" }
    var digiLockerOff: Bool { provider.lowercased() == "off" }

    static func from(_ o: JSON) -> KycStatus {
        let id = o.obj("identity")
        return KycStatus(stage: o.textOrNil("stage")?.uppercased() ?? "NOT_STARTED", note: o.textOrNil("note"), submittedAt: o.textOrNil("submittedAt"),
                         reviewedAt: o.textOrNil("reviewedAt"), provider: o.textOrNil("provider") ?? "off", phoneVerified: o.bool("phoneVerified"),
                         identity: id.map { i in KycIdentity(name: i.text("name"), dob: i.text("dob"), gender: i.text("gender"), aadhaarLast4: String(i.text("aadhaarLast4").suffix(4)),
                                                             city: i.text("city"), state: i.text("state"), pincode: i.text("pincode"), test: i.bool("test"),
                                                             nameMatch: i.textOrNil("nameMatch")?.uppercased() ?? "EXACT", documentType: (i.textOrNil("documentType") ?? i.text("provider")).uppercased()) },
                         selfie: o.bool("selfie"),
                         properties: o.arrayAt("properties").compactMap { p in p.textOrNil("id").map { KycProperty(id: $0, code: p.text("code"), title: p.text("title"), city: p.text("city"),
                                                                                                                   publicationStatus: p.text("publicationStatus").uppercased(), ownership: p.textOrNil("ownership")?.uppercased() ?? "MISSING",
                                                                                                                   documents: p.arrayAt("documents").map { KycDocument(id: $0.text("id"), docType: $0.text("docType"), status: $0.textOrNil("status")?.uppercased() ?? "PENDING", rejectionReason: $0.textOrNil("rejectionReason")) }) } },
                         canEdit: o.bool("canEdit"), canSubmit: o.bool("canSubmit"), promptDone: o.bool("promptDone"),
                         idTypes: Set(o.strings("idTypes").compactMap { IdDocType(rawValue: $0.uppercased()) }))
    }
}

struct KycTutorial: Equatable, Identifiable { var id: String; var title: String; var description = ""; var type: String; var url: String; var idType = "" }

enum IdRules {
    static func cleanNumber(_ t: IdDocType, _ s: String) -> String { String(s.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(t == .pan ? 10 : 8)) }
    static func numberOk(_ t: IdDocType, _ n: String) -> Bool {
        switch t {
        case .pan: return n.range(of: "^[A-Z]{5}[0-9]{4}[A-Z]$", options: .regularExpression) != nil
        case .passport: return n.range(of: "^[A-Z][0-9]{7}$", options: .regularExpression) != nil
        default: return true
        }
    }
    static func secretOk(_ t: IdDocType, _ s: String) -> Bool {
        switch t { case .aadhaarXml: return s.range(of: "^[0-9]{4}$", options: .regularExpression) != nil; case .eaadhaarPdf: return !s.isEmpty; default: return true }
    }
}

final class KycRepository {
    static let shared = KycRepository()
    private let api = APIClient.shared
    func status() async -> Result<KycStatus, AppError> { Repo.call(await api.send("GET kyc/me", "GET", "api/v1/kyc/me", noCache: true)) { KycStatus.from($0.data) } }
    func startDigiLocker() async -> Result<(url: String, sessionId: String), AppError> {
        Repo.call(await api.send("POST kyc/digilocker/start", "POST", "api/v1/kyc/digilocker/start", body: .object([:]))) { r in r.data.textOrNil("url").map { ($0, r.data.text("sessionId")) } }
    }
    func completeDigiLocker(sessionId: String, success: Bool?, error: String?) async -> Result<String, AppError> {
        var b: [String: Any] = ["id": sessionId]
        if let s = success { b["success"] = s ? "True" : "False" }
        if let e = error, !e.isEmpty { b["errMessage"] = String(e.prefix(300)) }
        return Repo.done(await api.send("POST kyc/digilocker/complete", "POST", "api/v1/kyc/digilocker/complete", body: JSON(any: b)))
    }
    func uploadIdentity(type: IdDocType, number: String, secret: String, file: Data?, front: Data?, back: Data?) async -> Result<String, AppError> {
        var fields = ["type": type.rawValue]
        if type.needsNumber && !number.isEmpty { fields["number"] = number }
        if !type.needsNumber && !secret.isEmpty { fields["secret"] = secret }
        var files: [(field: String, filename: String, mime: String, data: Data)] = []
        if let f = file { files.append(("file", type == .aadhaarXml ? "file.zip" : "file.pdf", type == .aadhaarXml ? "application/zip" : "application/pdf", f)) }
        if let f = front { files.append(("front", "front.jpg", "image/jpeg", f)) }
        if let b = back { files.append(("back", "back.jpg", "image/jpeg", b)) }
        return Repo.done(await api.upload("POST kyc/identity", "api/v1/kyc/identity", fields: fields, files: files))
    }
    func uploadSelfie(_ jpeg: Data) async -> Result<String, AppError> {
        Repo.done(await api.upload("POST kyc/selfie", "api/v1/kyc/selfie", files: [("file", "selfie.jpg", "image/jpeg", jpeg)]))
    }
    func submit() async -> Result<String, AppError> { Repo.done(await api.send("POST kyc/submit", "POST", "api/v1/kyc/submit", body: .object([:]))) }
    func tutorials() async -> Result<[KycTutorial], AppError> {
        Repo.call(await api.send("GET kyc/tutorials", "GET", "api/v1/kyc/tutorials")) { r in
            r.data.arrayAt("tutorials", "items").compactMap { t in
                let type = t.text("type").uppercased(), url = t.text("url").trimmed
                guard ["VIDEO", "PDF", "IMAGE"].contains(type), url.hasPrefix("https://") else { return nil }
                return KycTutorial(id: t.textOrNil("id") ?? url, title: t.text("title"), description: t.textOrNil("description") ?? t.text("note"), type: type, url: url, idType: t.text("idType").uppercased())
            }
        }
    }
}
