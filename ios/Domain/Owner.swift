//
//  Owner.swift
//  SafeRent
//
//  Owner details + property ownership (Android Owner.kt, OwnerRepositoryImpl). Ownership is private:
//  only the owner and SafeRent see it; nothing here is logged.
//

import Foundation

struct OwnerDetails: Equatable {
    var fullName = "", nameLocked = false, phoneNumber = "", email = ""
    var address = "", city = "", state = "", pincode = ""
    var alternatePhone = "", preferredLanguage = "", preferredContactMethod = ""
    var emergencyContactName = "", emergencyContactPhone = "", emergencyContactRelation = ""

    var incomplete: Bool { preferredLanguage.isEmpty || preferredContactMethod.isEmpty || emergencyContactPhone.isEmpty }

    func editable() -> [String: String] {
        ["alternatePhone": alternatePhone, "address": address, "city": city, "state": state, "pincode": pincode,
         "preferredLanguage": preferredLanguage, "preferredContactMethod": preferredContactMethod,
         "emergencyContactName": emergencyContactName, "emergencyContactPhone": emergencyContactPhone, "emergencyContactRelation": emergencyContactRelation]
    }

    static func from(_ d: JSON) -> OwnerDetails {
        let o = d.obj("ownerDetails") ?? d
        return OwnerDetails(fullName: o.text("fullName"), nameLocked: o.bool("nameLocked"), phoneNumber: o.text("phoneNumber"), email: o.text("email"),
                            address: o.text("address"), city: o.text("city"), state: o.text("state"), pincode: o.text("pincode"),
                            alternatePhone: o.text("alternatePhone"), preferredLanguage: o.text("preferredLanguage"),
                            preferredContactMethod: o.text("preferredContactMethod").uppercased(), emergencyContactName: o.text("emergencyContactName"),
                            emergencyContactPhone: o.text("emergencyContactPhone"), emergencyContactRelation: o.text("emergencyContactRelation"))
    }
}

enum OwnerRules {
    static let languages: [(String, String)] = [("en", "English"), ("te", "తెలుగు"), ("hi", "हिन्दी"), ("ta", "தமிழ்"), ("kn", "ಕನ್ನಡ"), ("ml", "മലയാളം"),
                                                ("mr", "मराठी"), ("bn", "বাংলা"), ("gu", "ગુજરાતી"), ("ur", "اردو"), ("or", "ଓଡ଼ିଆ"), ("pa", "ਪੰਜਾਬੀ")]
    static let contactMethods = ["CALL", "SMS", "WHATSAPP", "EMAIL", "IN_APP"]
    static let relations = ["Spouse", "Parent", "Sibling", "Child", "Friend"]
    static let states = ["Andhra Pradesh", "Arunachal Pradesh", "Assam", "Bihar", "Chhattisgarh", "Goa", "Gujarat", "Haryana", "Himachal Pradesh",
                         "Jharkhand", "Karnataka", "Kerala", "Madhya Pradesh", "Maharashtra", "Manipur", "Meghalaya", "Mizoram", "Nagaland", "Odisha",
                         "Punjab", "Rajasthan", "Sikkim", "Tamil Nadu", "Telangana", "Tripura", "Uttar Pradesh", "Uttarakhand", "West Bengal",
                         "Andaman and Nicobar Islands", "Chandigarh", "Dadra and Nagar Haveli and Daman and Diu", "Delhi", "Jammu and Kashmir",
                         "Ladakh", "Lakshadweep", "Puducherry"]
    private static let aliases = ["orissa": "Odisha", "pondicherry": "Puducherry", "nct of delhi": "Delhi", "national capital territory of delhi": "Delhi"]

    static func stateOf(_ raw: String) -> String? {
        let r = raw.trimmed
        guard r.count >= 3 else { return nil }
        if let a = aliases[r.lowercased()] { return a }
        return states.first { $0.caseInsensitiveCompare(r) == .orderedSame } ?? states.first { r.range(of: $0, options: .caseInsensitive) != nil }
    }

    static func withLocation(_ d: OwnerDetails, _ g: PlaceGuess, onlyEmpty: Bool) -> OwnerDetails {
        var parts: [String] = []
        for p in [g.street, g.locality].map(\.trimmed) where !p.isEmpty && !parts.contains(p) { parts.append(p) }
        let street = parts.joined(separator: ", ")
        let pin = g.postalCode.filter(\.isNumber)
        func pick(_ old: String, _ new: String) -> String { new.isEmpty || (onlyEmpty && !old.isEmpty) ? old : new }
        var o = d
        o.address = pick(d.address, String(street.prefix(255)))
        o.city = pick(d.city, String(g.city.trimmed.prefix(80)))
        o.state = pick(d.state, stateOf(g.state) ?? "")
        o.pincode = pick(d.pincode, pin.count == 6 ? pin : "")
        return o
    }

    static func phoneOk(_ raw: String) -> Bool {
        raw.filter { !" -()".contains($0) }.range(of: #"^\+?[1-9]\d{9,14}$"#, options: .regularExpression) != nil
    }
    static func sameNumber(_ a: String, _ b: String) -> Bool {
        let x = String(a.filter(\.isNumber).suffix(10)), y = String(b.filter(\.isNumber).suffix(10))
        return !x.isEmpty && x == y
    }

    static func validate(_ d: OwnerDetails) -> [String: String] {
        var e: [String: String] = [:]
        let alt = d.alternatePhone.trimmed
        if !alt.isEmpty { if !phoneOk(alt) { e["alternatePhone"] = Str.owner_err_phone } else if sameNumber(alt, d.phoneNumber) { e["alternatePhone"] = Str.owner_err_same } }
        if d.address.trimmed.count > 255 { e["address"] = Str.owner_err_too_long }
        if d.city.trimmed.count > 80 { e["city"] = Str.owner_err_too_long }
        if d.state.trimmed.count > 80 { e["state"] = Str.owner_err_too_long }
        let pin = d.pincode.trimmed
        if !pin.isEmpty && !(pin.count == 6 && pin.allSatisfy(\.isNumber)) { e["pincode"] = Str.owner_err_pincode }
        let n = d.emergencyContactName.trimmed
        if !n.isEmpty && !(2...120).contains(n.count) { e["emergencyContactName"] = Str.owner_err_name }
        let p = d.emergencyContactPhone.trimmed
        if !p.isEmpty && !phoneOk(p) { e["emergencyContactPhone"] = Str.owner_err_phone }
        let r = d.emergencyContactRelation.trimmed
        if !r.isEmpty && !(2...40).contains(r.count) { e["emergencyContactRelation"] = Str.own_err_relation }
        return e
    }

    static func changes(_ original: OwnerDetails, _ edited: OwnerDetails) -> [String: String?] {
        let before = original.editable()
        var out: [String: String?] = [:]
        for (k, v) in edited.editable() where v.trimmed != (before[k] ?? "").trimmed { out[k] = v.trimmed.isEmpty ? nil : v.trimmed }
        return out
    }
}

// MARK: - Ownership

enum OwnerType: String, CaseIterable { case individual = "INDIVIDUAL", joint = "JOINT", company = "COMPANY" }
enum AuthorityType: String, CaseIterable { case powerOfAttorney = "POWER_OF_ATTORNEY", boardResolution = "BOARD_RESOLUTION", authorizationLetter = "AUTHORIZATION_LETTER", other = "OTHER"
    var label: String {
        switch self { case .powerOfAttorney: return Str.own_auth_poa; case .boardResolution: return Str.own_auth_board; case .authorizationLetter: return Str.own_auth_letter; case .other: return Str.own_auth_other }
    }
}

struct CoOwner: Equatable { var name = "", relation = "", phone = "", email = "", sharePercent = "" }
struct Representative: Equatable { var name = "", phone = "", email = "", relation = ""; var authorityType: AuthorityType = .powerOfAttorney }

struct Ownership: Equatable {
    var ownerType: OwnerType = .individual
    var ownershipType = "SOLE"
    var companyName = ""
    var ownerSharePercent = ""
    var coOwners: [CoOwner] = []
    var representative: Representative?
    var updatedAt = ""
    var isJoint: Bool { ownershipType == "JOINT" }

    private static func percent(_ j: JSON, _ k: String) -> String { j.double(k).map { Money.plain($0) } ?? "" }

    static func from(_ o: JSON) -> Ownership {
        let type = OwnerType(rawValue: o.text("ownerType").uppercased()) ?? .individual
        return Ownership(ownerType: type, ownershipType: o.textOrNil("ownershipType")?.uppercased() ?? (type == .joint ? "JOINT" : "SOLE"),
                         companyName: o.text("companyName"), ownerSharePercent: percent(o, "ownerSharePercent"),
                         coOwners: o.arrayAt("coOwners").map { CoOwner(name: $0.text("name"), relation: $0.text("relation"), phone: $0.text("phone"), email: $0.text("email"), sharePercent: percent($0, "sharePercent")) },
                         representative: o.obj("representative").map { Representative(name: $0.text("name"), phone: $0.text("phone"), email: $0.text("email"), relation: $0.text("relation"), authorityType: AuthorityType(rawValue: $0.text("authorityType").uppercased()) ?? .other) },
                         updatedAt: o.text("updatedAt"))
    }
}

struct OwnershipInfo: Equatable { var ownership: Ownership?; var powerOfAttorneyUploaded = false; var canEdit = true }

enum OwnershipRules {
    static let maxCoOwners = 10
    static func percent(_ raw: String) -> Decimal? {
        let t = raw.trimmed
        guard let v = Decimal(string: t), !t.isEmpty else { return nil }
        if let dot = t.firstIndex(of: "."), t[t.index(after: dot)...].count > 2 { return nil }
        return v
    }
    static func total(_ o: Ownership) -> Decimal? {
        guard var sum = percent(o.ownerSharePercent) else { return nil }
        for c in o.coOwners { guard let s = percent(c.sharePercent) else { return nil }; sum += s }
        return sum
    }
    static func sharesOk(_ o: Ownership) -> Bool { !o.isJoint || total(o) == 100 }

    static func withOwnerType(_ o: Ownership, _ t: OwnerType) -> Ownership {
        var o = o
        o.ownerType = t
        switch t {
        case .individual: o.ownershipType = "SOLE"; o.coOwners = []; o.ownerSharePercent = ""
        case .joint: o.ownershipType = "JOINT"; if o.coOwners.isEmpty { o.coOwners = [CoOwner()] }
        case .company: if o.representative == nil { o.representative = Representative(authorityType: .boardResolution) }
        }
        return o
    }

    static func normalized(_ o: Ownership) -> Ownership {
        var o = o
        o.ownershipType = o.ownerType == .individual ? "SOLE" : (o.ownerType == .joint ? "JOINT" : o.ownershipType)
        let joint = o.ownershipType == "JOINT"
        o.companyName = o.ownerType == .company ? o.companyName.trimmed : ""
        o.ownerSharePercent = joint ? o.ownerSharePercent.trimmed : ""
        o.coOwners = joint ? o.coOwners.map { CoOwner(name: $0.name.trimmed, relation: $0.relation.trimmed, phone: $0.phone.trimmed, email: $0.email.trimmed, sharePercent: $0.sharePercent.trimmed) } : []
        if let r = o.representative { o.representative = Representative(name: r.name.trimmed, phone: r.phone.trimmed, email: r.email.trimmed, relation: r.relation.trimmed, authorityType: r.authorityType) }
        return o
    }

    static func validate(_ raw: Ownership) -> [String: String] {
        let o = normalized(raw)
        var e: [String: String] = [:]
        if o.ownerType == .company && !(2...150).contains(o.companyName.count) { e["companyName"] = Str.own_err_company }
        if o.isJoint {
            if let m = percent(o.ownerSharePercent), m > 0, m <= 100 {} else { e["ownerSharePercent"] = Str.own_err_share }
            if o.coOwners.isEmpty { e["coOwners"] = Str.own_err_no_co_owners } else if o.coOwners.count > maxCoOwners { e["coOwners"] = Str.own_err_too_many }
            for (i, c) in o.coOwners.enumerated() {
                if c.name.isEmpty { e["coOwners.\(i).name"] = Str.own_err_required }
                if let s = percent(c.sharePercent), s > 0, s <= 100 {} else { e["coOwners.\(i).sharePercent"] = Str.own_err_share }
                if !c.phone.isEmpty && !OwnerRules.phoneOk(c.phone) { e["coOwners.\(i).phone"] = Str.owner_err_phone }
            }
            if e["coOwners"] == nil && !sharesOk(o) { e["coOwners"] = Str.own_err_total }
        }
        if o.ownerType == .company && o.representative == nil { e["representative"] = Str.own_err_required }
        if let r = o.representative {
            if r.name.isEmpty { e["representative.name"] = Str.own_err_required }
            if r.phone.isEmpty { e["representative.phone"] = Str.own_err_required } else if !OwnerRules.phoneOk(r.phone) { e["representative.phone"] = Str.owner_err_phone }
            if r.relation.isEmpty { e["representative.relation"] = Str.own_err_required } else if !(2...40).contains(r.relation.count) { e["representative.relation"] = Str.own_err_relation }
        }
        return e
    }

    static func needsPoa(_ o: Ownership?, uploaded: Bool) -> Bool { !uploaded && o?.representative?.authorityType == .powerOfAttorney }

    static func body(_ raw: Ownership) -> JSON {
        let o = normalized(raw)
        func num(_ d: Decimal) -> Any { let n = NSDecimalNumber(decimal: d); return n.doubleValue.truncatingRemainder(dividingBy: 1) == 0 ? n.intValue : n.doubleValue }
        var b: [String: Any] = ["ownerType": o.ownerType.rawValue, "ownershipType": o.ownershipType]
        if o.ownerType == .company { b["companyName"] = o.companyName }
        if o.isJoint, let p = percent(o.ownerSharePercent) { b["ownerSharePercent"] = num(p) }
        b["coOwners"] = o.coOwners.map { c -> [String: Any] in
            var x: [String: Any] = ["name": c.name]
            if !c.relation.isEmpty { x["relation"] = c.relation }
            if !c.phone.isEmpty { x["phone"] = c.phone }
            if !c.email.isEmpty { x["email"] = c.email }
            if let p = percent(c.sharePercent) { x["sharePercent"] = num(p) }
            return x
        }
        if let r = o.representative {
            var x: [String: Any] = ["name": r.name, "phone": r.phone, "relation": r.relation, "authorityType": r.authorityType.rawValue]
            if !r.email.isEmpty { x["email"] = r.email }
            b["representative"] = x
        } else {
            b["representative"] = NSNull()
        }
        return JSON(any: b)
    }

    static func summary(_ o: Ownership) -> String {
        switch o.ownerType {
        case .individual: return Str.own_sum_individual
        case .joint: return F(Str.own_sum_joint, o.coOwners.count + 1)
        case .company: return F(o.isJoint ? Str.own_sum_company_joint : Str.own_sum_company, o.companyName)
        }
    }
}

struct OwnershipDeclaration: Equatable { var text = ""; var version = "v1"; var declaredAt: String?; var declaredBy: String?; var current = false }

final class OwnerRepository {
    static let shared = OwnerRepository()
    private let api = APIClient.shared

    /// 400 → issues keyed by the full path ("representative.phone").
    private func ownerError(_ e: AppError) -> AppError {
        if case .server(400, _, _, let message, let details) = e {
            var issues: [String: String] = [:]
            for i in details?.arrayAt("issues") ?? [] {
                let path = i["path"]?.array.map { $0.map(\.string).joined(separator: ".") } ?? i.text("path")
                if !path.isEmpty { issues[path] = i.textOrNil("message") ?? message }
            }
            return .fieldIssues(message: message, issues: issues)
        }
        return e.withFieldIssues()
    }

    func ownerDetails() async -> Result<OwnerDetails, AppError> {
        Repo.call(await api.send("GET owner-details", "GET", "api/v1/landlord/owner-details", noCache: true)) { OwnerDetails.from($0.data) }
    }
    func saveOwnerDetails(_ changes: [String: String?]) async -> Result<(String, OwnerDetails), AppError> {
        let r = await api.send("PUT owner-details", "PUT", "api/v1/landlord/owner-details", body: JSON.body(changes.mapValues { $0 as Any? }))
        switch r {
        case .success(let resp): return .success((resp.message, OwnerDetails.from(resp.data)))
        case .failure(let e): return .failure(ownerError(e))
        }
    }
    func ownership(_ propertyId: String) async -> Result<OwnershipInfo, AppError> {
        Repo.call(await api.send("GET ownership", "GET", "api/v1/properties/\(propertyId)/ownership", noCache: true)) { r in
            OwnershipInfo(ownership: r.data.obj("ownership").map { Ownership.from($0) }, powerOfAttorneyUploaded: r.data.bool("powerOfAttorneyUploaded"),
                          canEdit: r.data.boolOrNil("canEdit") ?? true)
        }
    }
    func saveOwnership(_ propertyId: String, _ o: Ownership) async -> Result<(String, Ownership?), AppError> {
        let r = await api.send("PUT ownership", "PUT", "api/v1/properties/\(propertyId)/ownership", body: OwnershipRules.body(o))
        switch r {
        case .success(let resp): return .success((resp.message, resp.data.obj("ownership").map { Ownership.from($0) }))
        case .failure(let e): return .failure(ownerError(e))
        }
    }
    /// JPG / PNG / PDF for a property (Power of Attorney, compliance papers).
    func uploadPropertyDocument(_ propertyId: String, data: Data, mime: String, docType: String, expiryDate: String? = nil) async -> Result<String, AppError> {
        let ext = mime == "application/pdf" ? "pdf" : (mime == "image/png" ? "png" : "jpg")
        var fields = ["docType": docType]
        if let x = expiryDate, !x.isEmpty { fields["expiryDate"] = x }
        return Repo.done(await api.upload("POST property document", "api/v1/properties/\(propertyId)/documents", fields: fields,
                                          files: [("file", "\(docType.lowercased()).\(ext)", mime, data)]))
    }

    // Ownership declaration (from the compliance object).
    func declaration(_ propertyId: String) async -> OwnershipDeclaration? {
        guard case .success(let r) = await api.send("GET compliance", "GET", "api/v1/properties/\(propertyId)/compliance", noCache: true),
              let d = r.data.obj("declaration") else { return nil }
        return OwnershipDeclaration(text: d.text("text"), version: d.textOrNil("version") ?? "v1", declaredAt: d.textOrNil("declaredAt"),
                                    declaredBy: d.textOrNil("declaredBy"), current: d.bool("current"))
    }
    func declare(_ propertyId: String, version: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST ownership declaration", "POST", "api/v1/properties/\(propertyId)/ownership-declaration", body: JSON(any: ["accepted": true, "version": version])))
    }
}

/// Owner identity check (GET kyc/me) used before submitting a property.
enum KycStage {
    static func current() async -> String? {
        guard case .success(let r) = await APIClient.shared.send("GET kyc/me", "GET", "api/v1/kyc/me", noCache: true) else { return nil }
        let s = r.data.text("stage").uppercased()
        return s.isEmpty ? "NOT_STARTED" : s
    }
}
