//
//  PropertyRepository.swift
//  SafeRent
//
//  Add-property wizard + landlord management calls (Android PropertyRepositoryImpl + ManagePropertyRepositoryImpl).
//

import Foundation

/// Shared result helpers for feature repositories.
enum Repo {
    /// Data mapped by `map`; nil mapping = unexpected response. Errors run through `withFieldIssues()`.
    static func call<T>(_ r: Result<APIResponse, AppError>, _ map: (APIResponse) -> T?) -> Result<T, AppError> {
        switch r {
        case .success(let resp): return map(resp).map { .success($0) } ?? .failure(.parse)
        case .failure(let e): return .failure(e.withFieldIssues())
        }
    }
    /// Only success matters.
    static func done(_ r: Result<APIResponse, AppError>) -> Result<String, AppError> {
        switch r {
        case .success(let resp): return .success(resp.message)
        case .failure(let e): return .failure(e.withFieldIssues())
        }
    }
}

final class PropertyRepository {
    static let shared = PropertyRepository()
    private let api = APIClient.shared
    private var typesCache: PropertyTypes?

    // MARK: Wizard

    func propertyTypes() async -> Result<PropertyTypes, AppError> {
        if let typesCache { return .success(typesCache) }
        let r = Repo.call(await api.send("GET property-types", "GET", "api/v1/property-types")) { PropertyTypes.from($0.data) }
        if case .success(let t) = r { typesCache = t }
        return r
    }

    func drafts() async -> Result<[Property], AppError> {
        Repo.call(await api.send("GET properties?DRAFT", "GET", "api/v1/properties", query: ["publicationStatus": "DRAFT"], noCache: true)) {
            $0.data.arrayAt("properties", "items", "data").map { Property.from($0) }.filter { !$0.id.isEmpty }
        }
    }

    /// Draft view (a live listing's change request); occupancy taken from the live listing.
    func property(_ id: String) async -> Result<Property, AppError> {
        let draft = Repo.call(await api.send("GET property (draft view)", "GET", "api/v1/properties/\(id)", query: ["view": "draft"], noCache: true)) { r -> Property? in
            let p = Property.from(r.data); return p.id.isEmpty ? nil : p
        }
        guard case .success(let d) = draft, d.publicationStatus != "DRAFT" else { return draft }
        if case .success(let live) = Repo.call(await api.send("GET property (live)", "GET", "api/v1/properties/\(id)", noCache: true), { Property.from($0.data) }) {
            return .success(Occupancy.fromLive(d, live))
        }
        return draft
    }

    func create(typeKey: String, listingType: String, title: String?) async -> Result<Property, AppError> {
        var b: [String: Any?] = ["propertyTypeKey": typeKey, "listingType": listingType]
        if let t = title?.trimmed, !t.isEmpty { b["title"] = t }
        return Repo.call(await api.send("POST properties", "POST", "api/v1/properties", body: JSON.body(b))) { Property.from($0.data) }
    }

    struct Patch {
        var version: Int; var wizardStep: Int
        var title: String?, description: String?, listingType: String?
        var addressLine: String?, locality: String?, city: String?, state: String?, pincode: String?
        var latitude: Double?, longitude: Double?
        var building: (fields: [FieldDef], values: [String: String])?
    }

    func patch(_ id: String, _ p: Patch) async -> Result<Property, AppError> {
        var b: [String: Any?] = ["version": p.version, "wizardStep": p.wizardStep]
        if let v = p.title { b["title"] = v.trimmed }
        if let v = p.description { b["description"] = v.trimmed }
        if let v = p.listingType { b["listingType"] = v }
        if let v = p.addressLine { b["addressLine"] = v.trimmed }
        if let v = p.locality { b["locality"] = v.trimmed }
        if let v = p.city { b["city"] = v.trimmed }
        if let v = p.state { b["state"] = v.trimmed }
        if let v = p.pincode { b["pincode"] = v.trimmed }
        if let v = p.latitude { b["latitude"] = (v * 1e6).rounded() / 1e6 }
        if let v = p.longitude { b["longitude"] = (v * 1e6).rounded() / 1e6 }
        if let bl = p.building { b["building"] = FieldValidator.json(bl.fields, bl.values) }
        return Repo.call(await api.send("PATCH property step \(p.wizardStep)", "PATCH", "api/v1/properties/\(id)", body: JSON.body(b))) { Property.from($0.data) }
    }

    private func unitBody(_ fields: [FieldDef], _ values: [String: String], pricing: [String: String], version: Int?) -> JSON {
        var b = FieldValidator.json(fields, values)
        if !pricing.isEmpty { b["pricing"] = pricing }
        if let version { b["version"] = version }
        return JSON(any: b)
    }

    func addUnit(_ id: String, fields: [FieldDef], values: [String: String], pricing: [String: String]) async -> Result<String, AppError> {
        Repo.done(await api.send("POST unit", "POST", "api/v1/properties/\(id)/units", body: unitBody(fields, values, pricing: pricing, version: nil)))
    }
    func updateUnit(_ id: String, unitId: String, version: Int, fields: [FieldDef], values: [String: String], pricing: [String: String]) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH unit", "PATCH", "api/v1/properties/\(id)/units/\(unitId)", body: unitBody(fields, values, pricing: pricing, version: version)))
    }
    func deleteUnit(_ id: String, unitId: String) async -> Result<String, AppError> {
        Repo.done(await api.send("DELETE unit", "DELETE", "api/v1/properties/\(id)/units/\(unitId)"))
    }

    struct FloorInput: Equatable { var floorNumber: Int; var bedrooms = 0; var bathrooms = 0; var kitchens = 0; var livingRooms = 0 }
    func saveFloors(_ id: String, unitId: String, floors: [FloorInput]) async -> Result<String, AppError> {
        let list = floors.map { ["floorNumber": $0.floorNumber, "bedrooms": $0.bedrooms, "bathrooms": $0.bathrooms, "kitchens": $0.kitchens, "livingRooms": $0.livingRooms] }
        return Repo.done(await api.send("PUT unit floors", "PUT", "api/v1/properties/\(id)/units/\(unitId)/floors", body: JSON(any: ["floors": list])))
    }

    func addRoom(_ id: String, fields: [FieldDef], values: [String: String]) async -> Result<String, AppError> {
        Repo.done(await api.send("POST room", "POST", "api/v1/properties/\(id)/rooms", body: JSON(any: FieldValidator.json(fields, values))))
    }
    func updateRoom(_ id: String, roomId: String, version: Int, fields: [FieldDef], values: [String: String]) async -> Result<String, AppError> {
        var b = FieldValidator.json(fields, values); b["version"] = version
        return Repo.done(await api.send("PATCH room", "PATCH", "api/v1/properties/\(id)/rooms/\(roomId)", body: JSON(any: b)))
    }
    func addBed(_ id: String, roomId: String, bedNumber: String, rent: String?) async -> Result<String, AppError> {
        var b: [String: Any?] = ["bedNumber": bedNumber.trimmed]
        if let r = rent?.trimmed, !r.isEmpty { b["rent"] = r }
        return Repo.done(await api.send("POST bed", "POST", "api/v1/properties/\(id)/rooms/\(roomId)/beds", body: JSON.body(b)))
    }

    /// [benefits] nil = not sent (keeps what the server has).
    func savePricing(_ id: String, fields: [FieldDef], values: [String: String], charges: [Charge], benefits: [String]? = nil, unitId: String? = nil) async -> Result<String, AppError> {
        var b = FieldValidator.json(fields, values)
        if let benefits { b["benefits"] = benefits }
        b["charges"] = charges.map { c -> [String: Any] in
            var o: [String: Any] = ["kind": c.kind, "billing": c.billing]
            if !c.amount.trimmed.isEmpty { o["amount"] = c.amount.trimmed }
            if !c.frequency.isEmpty { o["frequency"] = c.frequency }
            return o
        }
        let path = unitId.map { "api/v1/properties/\(id)/units/\($0)/pricing" } ?? "api/v1/properties/\(id)/pricing"
        return Repo.done(await api.send("PUT pricing", "PUT", path, body: JSON(any: b)))
    }

    private static let optionalSkip: Set<String> = ["id", "propertyId", "unitId", "scopeKey", "updatedAt", "createdAt", "electricityIncludedInRent", "waterIncludedInRent"]
    private static func tidy(_ m: [String: String]) -> [String: String] {
        m.mapValues { v in
            guard v.contains("."), let d = Double(v) else { return v }
            return Money.plain(d)
        }
    }

    func utilities(_ id: String) async -> Result<[String: String], AppError> {
        Repo.call(await api.send("GET utilities", "GET", "api/v1/properties/\(id)/utilities", noCache: true)) { r in
            Self.tidy(Property.primitives(r.data.obj("utilities") ?? r.data, skip: Self.optionalSkip))
        }
    }
    func saveUtilities(_ id: String, fields: [FieldDef], values: [String: String]) async -> Result<String, AppError> {
        var b = FieldValidator.json(fields, values)
        for (k, v) in PropertyForms.utilityExtras(values) { b[k] = v }
        return Repo.done(await api.send("PUT utilities", "PUT", "api/v1/properties/\(id)/utilities", body: JSON(any: b)))
    }

    func policies(_ id: String) async -> Result<(values: [String: String], rules: [(String, String)]), AppError> {
        Repo.call(await api.send("GET policies", "GET", "api/v1/properties/\(id)/policies", noCache: true)) { r in
            let o = r.data.obj("policy") ?? r.data.obj("policies") ?? r.data
            let rules = o.arrayAt("additionalRules").compactMap { x -> (String, String)? in x.textOrNil("title").map { ($0, x.text("description")) } }
            return (Self.tidy(Property.primitives(o, skip: Self.optionalSkip.union(["additionalRules"]))), rules)
        }
    }
    func savePolicies(_ id: String, fields: [FieldDef], values: [String: String], rules: [(String, String)]) async -> Result<String, AppError> {
        var b = FieldValidator.json(fields, values)
        b["additionalRules"] = rules.filter { !$0.0.trimmed.isEmpty }.map { ["title": $0.0.trimmed, "description": $0.1.trimmed] }
        return Repo.done(await api.send("PUT policies", "PUT", "api/v1/properties/\(id)/policies", body: JSON(any: b)))
    }

    func amenities() async -> Result<[AmenityGroup], AppError> {
        Repo.call(await api.send("GET amenities", "GET", "api/v1/amenities")) { AmenityCatalog.groups($0.data) }
    }
    func saveAmenities(_ id: String, items: [String: String], custom: [String], unitId: String? = nil, roomId: String? = nil) async -> Result<String, AppError> {
        var b: [String: Any] = ["items": items.map { ["key": $0.key, "status": $0.value] },
                                "custom": custom.filter { !$0.trimmed.isEmpty }.map { ["label": $0.trimmed, "status": "YES"] }]
        if let unitId { b["unitId"] = unitId }
        if let roomId { b["roomId"] = roomId }
        return Repo.done(await api.send("PUT amenities", "PUT", "api/v1/properties/\(id)/amenities", body: JSON(any: b)))
    }

    // MARK: Media

    func uploadImage(_ id: String, jpeg: Data, category: String, slot: Int?, unitId: String?, roomId: String?) async -> Result<String, AppError> {
        var fields = ["category": category]
        if let slot { fields["slot"] = String(slot) }
        if let unitId { fields["unitId"] = unitId }
        if let roomId { fields["roomId"] = roomId }
        return Repo.done(await api.upload("POST images", "api/v1/properties/\(id)/images", fields: fields,
                                          files: [("files", "photo.jpg", "image/jpeg", jpeg)]))
    }
    func uploadVideo(_ id: String, mp4: Data, durationSec: Int, unitId: String?, roomId: String?) async -> Result<String, AppError> {
        var fields = ["durationSec": String(durationSec)]
        if let unitId { fields["unitId"] = unitId }
        if let roomId { fields["roomId"] = roomId }
        return Repo.done(await api.upload("POST video", "api/v1/properties/\(id)/videos", fields: fields,
                                          files: [("file", "tour.mp4", "video/mp4", mp4)], timeout: 600))
    }
    func deleteImage(_ id: String, imageId: String) async -> Result<String, AppError> {
        Repo.done(await api.send("DELETE image", "DELETE", "api/v1/properties/\(id)/images/\(imageId)"))
    }
    func deleteVideo(_ id: String, videoId: String) async -> Result<String, AppError> {
        Repo.done(await api.send("DELETE video", "DELETE", "api/v1/properties/\(id)/videos/\(videoId)"))
    }
    func setImageOrder(_ id: String, imageId: String, order: Int) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH image", "PATCH", "api/v1/properties/\(id)/images/\(imageId)", body: JSON(any: ["displayOrder": order])))
    }

    private func document(_ r: APIResponse) -> PropertyDocument? {
        let o = r.data.obj("document") ?? r.data
        guard let id = o.textOrNil("id") else { return nil }
        return PropertyDocument(id: id, code: o.text("code"), docType: o.text("docType"), status: o.text("status"), originalName: o.text("originalName"))
    }
    func documents(_ id: String) async -> Result<[PropertyDocument], AppError> {
        Repo.call(await api.send("GET documents", "GET", "api/v1/properties/\(id)/documents", noCache: true)) { r in
            r.data.arrayAt("documents", "items").compactMap { o in o.textOrNil("id").map { PropertyDocument(id: $0, code: o.text("code"), docType: o.text("docType"), status: o.text("status"), originalName: o.text("originalName")) } }
        }
    }
    func uploadDocument(_ id: String, jpeg: Data, docType: String) async -> Result<PropertyDocument, AppError> {
        Repo.call(await api.upload("POST document", "api/v1/properties/\(id)/documents", fields: ["docType": docType], files: [("file", "document.jpg", "image/jpeg", jpeg)]), document)
    }
    func replaceDocument(_ docId: String, jpeg: Data) async -> Result<PropertyDocument, AppError> {
        Repo.call(await api.upload("POST document replace", "api/v1/documents/\(docId)/replace", files: [("file", "document.jpg", "image/jpeg", jpeg)]), document)
    }

    func completeness(_ id: String) async -> Result<Completeness, AppError> {
        Repo.call(await api.send("GET completeness", "GET", "api/v1/properties/\(id)/completeness", query: ["view": "draft"], noCache: true)) { Completeness.from($0.data) }
    }
    func submit(_ id: String) async -> Result<Property, AppError> {
        Repo.call(await api.send("POST submit", "POST", "api/v1/properties/\(id)/submit")) { Property.from($0.data) }
    }
}

/// Occupancy comes from leases → copy the live statuses onto the draft copy.
enum Occupancy {
    private static func unitKey(_ u: PropertyUnit) -> String { (u.code.isEmpty ? u.unitNumber : u.code).trimmed.lowercased() }
    static func fromLive(_ draft: Property, _ live: Property) -> Property {
        var unitStatus: [String: String] = [:]
        for u in live.units where !unitKey(u).isEmpty { unitStatus[unitKey(u)] = u.values["availabilityStatus"] ?? "" }
        var bedStatus: [String: [String: String]] = [:]
        for r in live.rooms { bedStatus[r.roomNumber.trimmed.lowercased()] = Dictionary(r.beds.map { ($0.bedNumber.trimmed.lowercased(), $0.availabilityStatus) }, uniquingKeysWith: { a, _ in a }) }
        var d = draft
        d.units = draft.units.map { u in
            guard let liveS = unitStatus[unitKey(u)] else { return u }
            var u = u
            let mine = (u.values["availabilityStatus"] ?? "").uppercased()
            if mine == "OCCUPIED" && liveS.uppercased() != "OCCUPIED" { u.values["availabilityStatus"] = liveS.isEmpty ? "AVAILABLE" : liveS }
            else if liveS.uppercased() == "OCCUPIED" { u.values["availabilityStatus"] = "OCCUPIED" }
            return u
        }
        d.rooms = draft.rooms.map { r in
            guard let beds = bedStatus[r.roomNumber.trimmed.lowercased()] else { return r }
            var r = r
            r.beds = r.beds.map { b in
                guard let liveS = beds[b.bedNumber.trimmed.lowercased()] else { return b }
                var b = b
                if b.availabilityStatus.uppercased() == "OCCUPIED" && liveS.uppercased() != "OCCUPIED" { b.availabilityStatus = liveS.isEmpty ? "AVAILABLE" : liveS }
                else if liveS.uppercased() == "OCCUPIED" { b.availabilityStatus = "OCCUPIED" }
                return b
            }
            return r
        }
        return d
    }
}

// MARK: - Manage (landlord)

final class ManageRepository {
    static let shared = ManageRepository()
    private let api = APIClient.shared

    func summary(force: Bool = false) async -> Result<PropertySummary, AppError> {
        Repo.call(await api.send("GET properties/summary", "GET", "api/v1/properties/summary", noCache: force)) { PropertySummary.from($0.data) }
    }

    func list(_ filter: PropertyFilter, query: String, page: Int) async -> Result<Page<PropertyListItem>, AppError> {
        var q: [String: String?] = ["page": String(page), "pageSize": "20", "sort": "updated"]
        if let p = filter.publicationStatus { q["publicationStatus"] = p }
        if let a = filter.activeStatus { q["activeStatus"] = a }
        if filter == .archived { q["includeArchived"] = "true" }
        if filter == .availableUnits { q["hasAvailableUnits"] = "true" }
        if !query.trimmed.isEmpty { q["q"] = query.trimmed }
        let r = Repo.call(await api.send("GET properties (list)", "GET", "api/v1/properties", query: q, noCache: page == 1)) {
            Page.from($0.data, $0.meta, requested: page) { PropertyListItem.from($0) }
        }
        if filter == .availableUnits, case .success(var p) = r { p.items = p.items.filter { $0.availableCount > 0 }; return .success(p) }
        return r
    }

    func detail(_ id: String) async -> Result<PropertyDetail, AppError> {
        Repo.call(await api.send("GET property detail", "GET", "api/v1/properties/\(id)", noCache: true)) { PropertyDetail.from($0.data) }
    }

    private func action(_ name: String, _ method: String, _ path: String, body: JSON? = nil) async -> Result<ActionResult, AppError> {
        Repo.call(await api.send(name, method, path, body: body)) { r in
            let p = r.data.obj("property").map { Property.from($0) }
            return ActionResult(message: r.message, property: p, deleted: r.data.bool("deleted"), archived: r.data.bool("archived"))
        }
    }
    func publish(_ id: String) async -> Result<ActionResult, AppError> { await action("POST publish", "POST", "api/v1/properties/\(id)/publish") }
    func unpublish(_ id: String) async -> Result<ActionResult, AppError> { await action("POST unpublish", "POST", "api/v1/properties/\(id)/unpublish") }
    func submit(_ id: String) async -> Result<ActionResult, AppError> { await action("POST submit", "POST", "api/v1/properties/\(id)/submit") }
    func setActive(_ id: String, _ active: Bool) async -> Result<ActionResult, AppError> {
        await action("POST status", "POST", "api/v1/properties/\(id)/status", body: JSON(any: ["activeStatus": active ? "ACTIVE" : "INACTIVE"]))
    }
    func archiveOrDelete(_ id: String) async -> Result<ActionResult, AppError> { await action("DELETE property", "DELETE", "api/v1/properties/\(id)") }
    func submitChanges(_ id: String) async -> Result<(String, PropertyRevision?), AppError> {
        Repo.call(await api.send("POST revision/submit", "POST", "api/v1/properties/\(id)/revision/submit")) { ($0.message, PropertyRevision.from($0.data.obj("pendingRevision"))) }
    }
    func discardChanges(_ id: String) async -> Result<(String, PropertyRevision?), AppError> {
        Repo.call(await api.send("DELETE revision", "DELETE", "api/v1/properties/\(id)/revision")) { ($0.message, PropertyRevision.from($0.data.obj("pendingRevision"))) }
    }
    func review(_ id: String, approve: Bool, withoutProof: Bool, reason: String) async -> Result<ActionResult, AppError> {
        var b: [String: Any?] = ["decision": approve ? "APPROVE" : "REJECT"]
        if approve && withoutProof { b["withoutOwnershipDocument"] = true }
        if !approve { b["reason"] = reason.trimmed }
        return await action("POST property review", "POST", "api/v1/properties/\(id)/review", body: JSON.body(b))
    }
    func setUnitAvailability(_ id: String, unitId: String, version: Int, status: String) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH unit availability", "PATCH", "api/v1/properties/\(id)/units/\(unitId)", body: JSON(any: ["version": version, "availabilityStatus": status])))
    }
    func setBedAvailability(_ id: String, roomId: String, bedId: String, version: Int, status: String) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH bed availability", "PATCH", "api/v1/properties/\(id)/rooms/\(roomId)/beds/\(bedId)", body: JSON(any: ["version": version, "availabilityStatus": status])))
    }

    /// Current = ACTIVE; past = ENDED + TERMINATED (all pages, max 10 each).
    func leases(propertyId: String?, active: Bool) async -> Result<[Lease], AppError> {
        let statuses = active ? ["ACTIVE"] : ["ENDED", "TERMINATED"]
        var all: [Lease] = []
        for s in statuses {
            var page = 1
            while true {
                let r = await api.send("GET leases", "GET", "api/v1/leases", query: ["propertyId": propertyId, "status": s, "page": String(page)], noCache: true)
                switch r {
                case .failure(let e):
                    if all.isEmpty && s == statuses[0] { return .failure(e.withFieldIssues()) }
                case .success(let resp):
                    let items = resp.data.arrayAt("items", "leases").map { Lease.from($0) }
                    all += items
                    let pages = resp.meta.int("totalPages", page)
                    if page < pages && !items.isEmpty && page < 10 { page += 1; continue }
                }
                break
            }
        }
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.id).inserted }
        return .success(active ? unique : unique.sorted { ($0.exitDate ?? $0.endDate) > ($1.exitDate ?? $1.endDate) })
    }

    func invitations(propertyId: String, status: String) async -> Result<[Invitation], AppError> {
        Repo.call(await api.send("GET invitations", "GET", "api/v1/invitations", query: ["propertyId": propertyId, "status": status], noCache: true)) {
            $0.data.arrayAt("items", "invitations").map { Invitation.from($0) }
        }
    }
    func createInvitation(propertyId: String, _ input: CreateInvitation) async -> Result<InvitationCreated, AppError> {
        Repo.call(await api.send("POST invitation", "POST", "api/v1/properties/\(propertyId)/invitations", body: input.body)) { r in
            guard let inv = r.data.obj("invitation") else { return nil }
            return InvitationCreated(message: r.message, invitation: Invitation.from(inv), link: InvitationLink.from(r.data.obj("link")))
        }
    }
    func renewLink(invitationId: String, days: Int) async -> Result<InvitationLink, AppError> {
        Repo.call(await api.send("POST invitation link", "POST", "api/v1/invitations/\(invitationId)/link", body: JSON(any: ["expiresInDays": days]))) {
            InvitationLink.from($0.data.obj("link") ?? $0.data)
        }
    }
    func tenantDetails(invitationId: String) async -> Result<TenantDetailsView, AppError> {
        Repo.call(await api.send("GET invitation tenant details", "GET", "api/v1/invitations/\(invitationId)/tenant-details", noCache: true)) { TenantDetailsView.from($0.data) }
    }
    func revokeInvitation(_ id: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST invitation revoke", "POST", "api/v1/invitations/\(id)/revoke"))
    }
    func applications(propertyId: String, status: String) async -> Result<[RentalApplication], AppError> {
        Repo.call(await api.send("GET applications", "GET", "api/v1/applications", query: ["propertyId": propertyId, "status": status], noCache: true)) {
            $0.data.arrayAt("items", "applications").map { RentalApplication.from($0) }
        }
    }
    func decide(applicationId: String, _ d: ApplicationDecision) async -> Result<String, AppError> {
        var b: [String: Any?] = ["decision": d.approve ? "APPROVE" : "REJECT", "note": d.note.trimmed]
        if d.approve {
            b["startDate"] = d.startDate
            if let m = d.months { b["months"] = m }
            if let r = d.rentDueDay { b["rentDueDay"] = r }
        }
        return Repo.done(await api.send("POST application decision", "POST", "api/v1/applications/\(applicationId)/decision", body: JSON.body(b)))
    }
    func statusHistory(_ id: String, page: Int) async -> Result<Page<StatusChange>, AppError> {
        Repo.call(await api.send("GET status-history", "GET", "api/v1/properties/\(id)/status-history", query: ["page": String(page)], noCache: true)) {
            Page.from($0.data, $0.meta, requested: page) { StatusChange.from($0) }
        }
    }
}
