//
//  Tenant.swift
//  SafeRent
//
//  Tenant side: explore feed, listing detail, apply / enquire / report, applications, invitations
//  (accept with answers), leases, move out (exit), reviews (Android Browse.kt, Invitations.kt,
//  LeaseExit.kt + their repositories).
//

import Foundation

// MARK: - Feed

struct Listing: Equatable, Identifiable {
    var id: String
    var code = "", title = "", category = "", propertyType = "", propertyTypeLabel = "", listingType = "RENT"
    var locality = "", city = "", state = "", rentFrom = "", rentTo = ""
    var availableCount = 0, completenessScore = 0
    var verified = false, ownerVerified = false
    var coverImageId: String?
    var distanceKm: Double?

    static func from(_ o: JSON) -> Listing {
        Listing(id: o.text("id"), code: o.text("code"), title: o.textOrNil("title") ?? o.text("name"), category: o.text("category"),
                propertyType: o.text("propertyType"), propertyTypeLabel: o.text("propertyTypeLabel"), listingType: o.textOrNil("listingType") ?? "RENT",
                locality: o.text("locality"), city: o.text("city"), state: o.text("state"), rentFrom: o.text("rentFrom"), rentTo: o.text("rentTo"),
                availableCount: o.int("availableCount", 0), completenessScore: o.int("completenessScore", 0),
                verified: o.text("verificationStatus").uppercased() == "VERIFIED", ownerVerified: o.bool("ownerVerified"),
                coverImageId: o.textOrNil("coverImageId"), distanceKm: o.double("distanceKm"))
    }
}

enum BrowseSort: String, CaseIterable { case newest, rentAsc = "rent_asc", rentDesc = "rent_desc", completeness, nearest }

struct PlaceFilter: Equatable { var label: String; var city: String?; var locality: String?; var state: String? }
struct NearMe: Equatable { var latitude: Double; var longitude: Double; var radiusKm = 10 }

struct BrowseFilters: Equatable {
    var query = ""
    var place: PlaceFilter?
    var nearMe: NearMe?
    var listingType: String?
    var category: String?
    var propertyType: String?
    var minRent: Int?
    var maxRent: Int?
    var bedrooms: Int?
    var furnishing: String?
    var availableOnly = true
    var sort: BrowseSort = .newest

    static let budgetMax = 100_000, budgetStep = 1_000

    var activeCount: Int {
        [listingType, category, propertyType, furnishing].compactMap { $0 }.count + [minRent, maxRent, bedrooms].compactMap { $0 }.count + (availableOnly ? 0 : 1)
    }

    func query(page: Int, pageSize: Int = 20) -> [String: String?] {
        var q: [String: String?] = ["page": String(page), "pageSize": String(pageSize)]
        if let p = place { q["city"] = p.city; q["locality"] = p.locality; q["state"] = p.state }
        else if !query.trimmed.isEmpty { q["q"] = query.trimmed }
        q["listingType"] = listingType; q["category"] = category; q["propertyType"] = propertyType
        q["minRent"] = minRent.map(String.init); q["maxRent"] = maxRent.map(String.init); q["bedrooms"] = bedrooms.map(String.init)
        q["furnishing"] = furnishing
        q["availableOnly"] = availableOnly ? "true" : "false"
        if let n = nearMe {
            q["lat"] = String(format: "%.6f", n.latitude); q["lng"] = String(format: "%.6f", n.longitude); q["radiusKm"] = String(n.radiusKm)
        }
        q["sort"] = (sort == .nearest && nearMe == nil ? BrowseSort.newest : sort).rawValue
        return q
    }
}

struct LocationSuggestion: Equatable, Identifiable {
    var kind: String; var name: String; var label: String; var subLabel: String; var listingCount: Int; var filter: PlaceFilter
    var latitude: Double?; var longitude: Double?
    var id: String { kind + label }
    static func from(_ o: JSON) -> LocationSuggestion? {
        guard let name = o.textOrNil("name") else { return nil }
        let f = o.obj("filters")
        let filter = PlaceFilter(label: o.textOrNil("label") ?? name, city: f?.textOrNil("city"), locality: f?.textOrNil("locality"), state: f?.textOrNil("state"))
        let kind = o.text("kind").uppercased()
        let whereText = [o.text("city"), o.text("state")].filter { !$0.isEmpty }.joined(separator: ", ")
        let sub: String
        switch kind {
        case "LOCALITY": sub = ["Area", whereText].filter { !$0.isEmpty }.joined(separator: " · ")
        case "CITY": sub = ["City", whereText].filter { !$0.isEmpty }.joined(separator: " · ")
        case "STATE": sub = "State"
        default: sub = whereText
        }
        return LocationSuggestion(kind: kind, name: name, label: filter.label, subLabel: sub, listingCount: o.int("listingCount", 0), filter: filter,
                                  latitude: o.double("latitude"), longitude: o.double("longitude"))
    }
}

// MARK: - Listing detail

struct CostLine: Equatable { var label: String; var amount: String?; var frequency = "" }
struct CostBreakdown: Equatable {
    var monthlyTotal = "", moveInTotal = ""; var lines: [CostLine] = []
    static func from(_ o: JSON?) -> CostBreakdown? {
        guard let o else { return nil }
        return CostBreakdown(monthlyTotal: o.text("monthlyTotal"), moveInTotal: o.text("moveInTotal"),
                             lines: o.arrayAt("lines").map { CostLine(label: $0.text("label"), amount: $0.textOrNil("amount"), frequency: $0.text("frequency")) })
    }
}
struct Disclosure: Equatable, Identifiable { var key: String; var label: String; var status: String; var id: String { key + label } }

struct UnitOption: Equatable, Identifiable {
    var id: String; var unitNumber: String
    var floorNumber: Int?, bedrooms: Int?, bathrooms: Int?
    var bhkType = "", furnishing = "", builtUpArea = "", availabilityStatus = "", monthlyRent = "", securityDeposit = ""
    var breakdown: CostBreakdown?
    var availableFrom = "", availabilityLabel = ""
    var availableNow: Bool?
    var amenities: [Disclosure] = []
    var imageIds: [String] = []
    var available: Bool { availabilityStatus.uppercased() == "AVAILABLE" }
}
struct BedOption: Equatable, Identifiable {
    var id: String; var roomNumber: String; var bedNumber: String; var sharingType = ""; var rent = ""; var availabilityStatus = ""
    var available: Bool { availabilityStatus.uppercased() == "AVAILABLE" }
}
struct RoomOption: Equatable, Identifiable {
    var id: String; var roomNumber: String; var sharingType = "", attachedBathroom = "", acAvailable = "", rentPerBed = "", securityDeposit = ""
    var totalBeds = 0, availableBeds = 0
    var beds: [BedOption] = []
    var imageIds: [String] = []
    var amenities: [Disclosure] = []
    var breakdown: CostBreakdown?
}
struct ListingPhoto: Equatable, Identifiable { var id: String; var category: String; var url: String; var unitId: String? }
struct MyApplicationRef: Equatable { var id: String; var status: String; var unitId: String?; var bedId: String? }

struct ListingDetail: Equatable {
    var id: String
    var code = "", propertyType = "", title = "", description = "", propertyTypeLabel = ""
    var structure: PropertyStructure = .multiUnit
    var listingType = "RENT"
    var locality = "", city = "", state = "", pincode = ""
    var latitude: Double?, longitude: Double?
    var building: [String: String] = [:]
    var verified = false, ownerVerified = false
    var completenessScore = 0
    var completenessNote = ""
    var missing: [String] = []
    var rentFrom = "", rentTo = ""
    var availableCount = 0
    var units: [UnitOption] = []
    var beds: [BedOption] = []
    var rooms: [RoomOption] = []
    var amenities: [Disclosure] = [], utilities: [Disclosure] = [], policies: [Disclosure] = []
    var photos: [ListingPhoto] = []
    var videos: [PropertyVideo] = []
    var safetyJSON: JSON?
    var societyJSON: JSON?
    var furnishingsJSON: JSON?
    var disclosureLegend: [String: String] = [:]
    var myApplication: MyApplicationRef?

    var usesBeds: Bool { structure.usesRooms }
    var isUnitPriced: Bool {
        let t = propertyType.uppercased()
        return (["APARTMENT", "INDEPENDENT_BUILDING", "COMMERCIAL_COMPLEX"].contains(t) || (t == "VILLA" && (building["villaListing"] ?? "").uppercased() == "COMMUNITY")) && !units.isEmpty
    }
    var isRoomPriced: Bool { structure.usesRooms && !rooms.isEmpty }
    var unitWord: String {
        if structure.usesRooms { return "Room" }
        switch propertyType.uppercased() { case "APARTMENT": return "Flat"; case "INDEPENDENT_BUILDING": return "Portion"; case "COMMERCIAL_COMPLEX": return "Shop"; case "VILLA": return "Villa"; default: return "Unit" }
    }

    static func humanizeKey(_ k: String) -> String {
        if k.contains("_") || !k.contains(where: \.isLowercase) { return humanize(k) }
        return humanize(k.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression))
    }

    private static func disclosures(_ e: JSON?) -> [Disclosure] {
        guard let e else { return [] }
        if let o = e.object, e.array == nil {
            return o.compactMap { k, v in let s = enumText(v); return s.isEmpty ? nil : Disclosure(key: k, label: humanizeKey(k), status: s) }.sorted { $0.label < $1.label }
        }
        return e.arrayAt().compactMap { a in a.object == nil ? nil : Disclosure(key: a.text("key"), label: a.textOrNil("label") ?? humanizeKey(a.text("key")), status: a.textOrNil("status") ?? "YES") }
    }

    static func from(_ data: JSON) -> ListingDetail? {
        let p = data.obj("property") ?? data
        guard let id = p.textOrNil("id") else { return nil }
        let units = p.arrayAt("units").map { o -> UnitOption in
            let a = o.obj("attributes"), pr = o.obj("pricing")
            return UnitOption(id: o.text("id"), unitNumber: o.text("unitNumber"), floorNumber: o.int("floorNumber"),
                              bedrooms: o.int("bedrooms") ?? a?.int("bedrooms"), bathrooms: o.int("bathrooms") ?? a?.int("bathrooms"),
                              bhkType: a?.textOrNil("bhkType") ?? o.text("bhkType"), furnishing: o.textOrNil("furnishing") ?? a?.text("furnishing") ?? "",
                              builtUpArea: o.textOrNil("builtUpArea") ?? a?.text("builtUpArea") ?? "", availabilityStatus: o.text("availabilityStatus"),
                              monthlyRent: pr?.text("monthlyRent") ?? "", securityDeposit: pr?.text("securityDeposit") ?? "",
                              breakdown: .from(pr?.obj("breakdown")), availableFrom: o.text("availableFrom"), availabilityLabel: o.text("availabilityLabel"),
                              availableNow: o.textOrNil("availableNow").map { $0.lowercased() == "true" }, amenities: disclosures(o["amenities"]),
                              imageIds: (o["imageIds"]?.array ?? []).map(enumText))
        }
        let rooms = p.arrayAt("rooms").map { o -> RoomOption in
            let beds = o.arrayAt("beds").map { b in BedOption(id: b.text("id"), roomNumber: o.text("roomNumber"), bedNumber: b.text("bedNumber"), sharingType: o.text("sharingType"),
                                                             rent: b.textOrNil("rent") ?? o.text("rentPerBed"), availabilityStatus: b.text("availabilityStatus")) }
            return RoomOption(id: o.text("id"), roomNumber: o.text("roomNumber"), sharingType: o.text("sharingType"), attachedBathroom: o.text("attachedBathroom"),
                              acAvailable: o.text("acAvailable"), rentPerBed: o.textOrNil("rentPerBed") ?? o.obj("pricing")?.text("monthlyRent") ?? "",
                              securityDeposit: o.textOrNil("securityDeposit") ?? o.obj("pricing")?.text("securityDeposit") ?? "",
                              totalBeds: o.int("totalBeds") ?? o.int("bedCount") ?? beds.count, availableBeds: o.int("availableBeds") ?? 0, beds: beds,
                              imageIds: (o["imageIds"]?.array ?? []).map(enumText), amenities: disclosures(o["amenities"]), breakdown: .from(o.obj("pricing")?.obj("breakdown")))
        }
        var legend: [String: String] = [:]
        for (k, v) in p.obj("disclosureLegend")?.object ?? [:] { legend[k] = enumText(v) }
        let myJ = data.obj("myApplication") ?? data.arrayAt("myApplications").first
        let comp = p.obj("completeness")
        var building: [String: String] = [:]
        for (k, v) in p.obj("building")?.object ?? [:] { let t = enumText(v); if !t.isEmpty { building[k] = t } }
        return ListingDetail(
            id: id, code: p.text("code"), propertyType: p.text("propertyType"), title: p.textOrNil("title") ?? p.text("name"), description: p.text("description"),
            propertyTypeLabel: p.text("propertyTypeLabel"), structure: .of(p.textOrNil("structure")), listingType: p.textOrNil("listingType") ?? "RENT",
            locality: p.text("locality"), city: p.text("city"), state: p.text("state"), pincode: p.text("pincode"), latitude: p.double("latitude"), longitude: p.double("longitude"),
            building: building, verified: p.text("verificationStatus").uppercased() == "VERIFIED", ownerVerified: p.bool("ownerVerified"),
            completenessScore: comp?.int("score", 0) ?? p.int("completenessScore", 0), completenessNote: comp?.text("note") ?? "",
            missing: (comp?["missing"]?.array ?? []).map(enumText), rentFrom: p.text("rentFrom"), rentTo: p.text("rentTo"), availableCount: p.int("availableCount", 0),
            units: units, beds: rooms.flatMap(\.beds), rooms: rooms, amenities: disclosures(p["amenities"]), utilities: disclosures(p["utilities"]),
            policies: disclosures(p["policy"] ?? p["policies"]),
            photos: p.arrayAt("images").compactMap { i in i.textOrNil("id").map { ListingPhoto(id: $0, category: i.text("category"), url: i.textOrNil("url") ?? "/api/v1/files/property-images/\($0)", unitId: i.textOrNil("unitId")) } },
            videos: p.arrayAt("videos").compactMap { v in v.textOrNil("id").map { PropertyVideo(id: $0, url: v.textOrNil("url") ?? "/api/v1/files/property-videos/\($0)", thumbnailUrl: v.text("thumbnailUrl"), durationSec: v.int("durationSec", 0), status: v.textOrNil("status") ?? "APPROVED", unitId: v.textOrNil("unitId"), roomId: v.textOrNil("roomId")) } },
            safetyJSON: p.obj("safety"), societyJSON: p.obj("society"), furnishingsJSON: p,
            disclosureLegend: legend,
            myApplication: myJ.map { MyApplicationRef(id: $0.text("id"), status: $0.text("status"), unitId: $0.textOrNil("unitId"), bedId: $0.textOrNil("bedId")) })
    }
}

enum FlatSelection {
    static func `default`(_ d: ListingDetail, current: String? = nil) -> String? {
        d.units.first { $0.id == current }?.id ?? d.units.first { $0.available }?.id ?? d.units.first?.id
    }
    static func photos(_ d: ListingDetail, unitId: String?) -> [ListingPhoto] {
        guard d.isUnitPriced else { return d.photos }
        let unit = d.units.first { $0.id == unitId }
        let flat = d.photos.filter { p in unit.map { p.unitId == $0.id || $0.imageIds.contains(p.id) } ?? false }
        return flat.isEmpty ? d.photos.filter { $0.unitId == nil } : flat
    }
}

struct Review: Equatable, Identifiable { var id: String; var rating: Double?; var comment: String; var authorName: String; var createdAt: String; var place = ""; var tags: [String] = [] }
struct ReviewsPreview: Equatable { var average: Double?; var count: Int; var categories: [String: Double]; var reviews: [Review] }

struct ApplyInput { var unitId: String?; var bedId: String?; var proposedMoveIn: SimpleDate?; var occupants: Int; var message = "" }

enum ApplyRules {
    static func validate(_ i: ApplyInput, today: SimpleDate = .today()) -> String? {
        if i.unitId == nil && i.bedId == nil { return Str.listing_err_choose }
        guard let d = i.proposedMoveIn else { return Str.listing_err_move_in }
        if d < today { return Str.listing_err_move_in_past }
        if !(1...20).contains(i.occupants) { return Str.listing_err_occupants }
        return nil
    }
}

struct TenantApplication: Equatable, Identifiable {
    var id: String; var status: String; var proposedMoveIn = ""; var occupants: Int?; var propertyId = "", propertyTitle = "", city = "", place = "", createdAt = ""
    static func from(_ o: JSON) -> TenantApplication {
        let p = o.obj("property")
        return TenantApplication(id: o.text("id"), status: o.text("status"), proposedMoveIn: o.text("proposedMoveIn"), occupants: o.int("occupants"),
                                 propertyId: p?.text("id") ?? "", propertyTitle: p?.text("title") ?? "", city: p?.text("city") ?? "",
                                 place: [o.obj("unit")?.text("unitNumber"), o.obj("bed")?.text("bedNumber")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                 createdAt: o.text("createdAt"))
    }
}

// MARK: - Tenant invitations

struct DocumentOption: Equatable { var key: String; var label = ""; var vaultTypes: [String] = [] }
struct HouseRules: Equatable { var petsAllowed = "", smokingAllowed = ""; var lockInMonths: Int? }

struct TenantAnswers: Equatable {
    var tenantType = "", employmentType = "", companyName = ""
    var adults = "1", children = "0"
    var hasPets: Bool?
    var petDetails = ""
    var smokes: Bool?
    var stayMonths = ""
    var references: [TenantReference] = []
    var backgroundConsent = false
}

struct TenantInvitation: Equatable, Identifiable {
    var token: String
    var id = "", code = "", status = "PENDING", propertyId = "", propertyTitle = "", propertyType = "", place = ""
    var coverImageId: String?
    var target = "", landlordName = ""
    var landlordVerified = false
    var recipientName = "", monthlyRent = "", securityDeposit = "", maintenanceCharges = "", startDate = "", endDate = ""
    var rentDueDay: Int?, noticePeriodDays: Int?, lockInMonths: Int?
    var additionalTerms = "", expiresAt = ""
    var requirements: InviteRequirements?
    var documentOptions: [DocumentOption] = []
    var houseRules = HouseRules()
    var prefill: TenantAnswers?

    var isPending: Bool { status.uppercased() == "PENDING" }
    var moveInTotal: String {
        guard let rent = Double(monthlyRent) else { return "" }
        return Money.plain(rent + (Double(securityDeposit) ?? 0) + (Double(maintenanceCharges) ?? 0))
    }

    static func documentOptions(_ e: JSON?) -> [DocumentOption] {
        (e?.array ?? []).compactMap { o in o.textOrNil("key").map { DocumentOption(key: $0, label: o.text("label"), vaultTypes: o.strings("vaultTypes").map { $0.uppercased() }) } }
    }

    static func from(_ data: JSON, token: String) -> TenantInvitation? {
        guard data.object != nil else { return nil }
        let inv = data.obj("invitation") ?? data
        let prop = inv.obj("property") ?? data.obj("property")
        let landlord = inv.obj("landlord") ?? data.obj("landlord") ?? prop?.obj("landlord") ?? prop?.obj("owner")
        let unit = inv.obj("unit") ?? data.obj("unit"), bed = inv.obj("bed") ?? data.obj("bed")
        let room = bed?.obj("room") ?? inv.obj("room") ?? data.obj("room")
        let target = inv.textOrNil("target") ?? [unit?.textOrNil("unitNumber"), room?.textOrNil("roomNumber").map { "Room \($0)" }, bed?.textOrNil("bedNumber").map { "Bed \($0)" }].compactMap { $0 }.joined(separator: " · ")
        let place = prop?.textOrNil("place") ?? [prop?.text("locality") ?? "", prop?.text("city") ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let cover = prop?.textOrNil("coverImageId") ?? prop?.obj("coverImage")?.textOrNil("id") ?? prop?.arrayAt("images").first?.textOrNil("id")
        let expires = inv.text("expiresAt")
        let raw = inv.textOrNil("status")?.uppercased() ?? "PENDING"
        let expired = raw == "PENDING" && (ISODate.parse(expires).map { $0 < Date() } ?? false)
        let req = InviteRequirements.from(inv.obj("requirements") ?? data.obj("requirements")).flatMap { $0.asksAnything ? $0 : nil }
        let h = data.obj("houseRules") ?? inv.obj("houseRules")
        let pf = data.obj("prefill") ?? inv.obj("prefill")
        return TenantInvitation(
            token: token, id: inv.text("id"), code: inv.text("code"), status: expired ? "EXPIRED" : raw,
            propertyId: inv.textOrNil("propertyId") ?? prop?.text("id") ?? "", propertyTitle: prop?.textOrNil("title") ?? inv.text("propertyTitle"),
            propertyType: prop?.text("propertyType") ?? "", place: place, coverImageId: cover, target: target,
            landlordName: landlord?.textOrNil("fullName") ?? landlord?.textOrNil("name") ?? inv.text("landlordName"),
            landlordVerified: landlord?.bool("verified") == true || landlord?.text("kycStatus").uppercased() == "VERIFIED",
            recipientName: inv.text("recipientName"), monthlyRent: inv.text("monthlyRent"), securityDeposit: inv.text("securityDeposit"),
            maintenanceCharges: inv.text("maintenanceCharges"), startDate: inv.text("startDate"), endDate: inv.text("endDate"),
            rentDueDay: inv.int("rentDueDay"), noticePeriodDays: inv.int("noticePeriodDays"), lockInMonths: inv.int("lockInMonths"),
            additionalTerms: inv.text("additionalTerms"), expiresAt: expires, requirements: req,
            documentOptions: documentOptions(inv["documentOptions"] ?? data["documentOptions"]),
            houseRules: h.map { HouseRules(petsAllowed: $0.text("petsAllowed").uppercased(), smokingAllowed: $0.text("smokingAllowed").uppercased(), lockInMonths: $0.int("lockInMonths")) } ?? HouseRules(lockInMonths: inv.int("lockInMonths")),
            prefill: pf.map { p in TenantAnswers(tenantType: p.text("tenantType").uppercased(), employmentType: p.text("employmentType").uppercased(), companyName: p.text("companyName"),
                                                 adults: p.int("adults").map(String.init) ?? "1", children: p.int("children").map(String.init) ?? "0",
                                                 hasPets: p.boolOrNil("hasPets"), petDetails: p.text("petDetails"), smokes: p.boolOrNil("smokes"), stayMonths: p.int("stayMonths").map(String.init) ?? "") })
    }
}

struct InvitationDecision { var message: String; var leaseId: String?; var documentsToShare: [DocumentOption] = [] }

enum InviteAnswerRules {
    static let tenantTypes = ["STUDENT", "WORKING_PROFESSIONAL", "FAMILY", "OTHER"]
    static let employmentTypes = ["SALARIED", "SELF_EMPLOYED", "STUDENT", "NOT_WORKING", "OTHER"]
    static func phoneOk(_ raw: String) -> Bool { OwnerRules.phoneOk(raw) }
    static func companyRequired(_ r: InviteRequirements, _ a: TenantAnswers) -> Bool { r.companyName == "REQUIRED" && !["STUDENT", "NOT_WORKING"].contains(a.employmentType) }
    static func start(_ r: InviteRequirements, _ prefill: TenantAnswers?) -> TenantAnswers {
        var a = prefill ?? TenantAnswers()
        a.backgroundConsent = false
        a.references = Array(repeating: TenantReference(), count: min(max(r.references, 0), 2))
        return a
    }
    static func validate(_ r: InviteRequirements, _ a: TenantAnswers) -> [String: String] {
        var e: [String: String] = [:]
        if r.askDetails {
            if !tenantTypes.contains(a.tenantType) { e["details.tenantType"] = Str.inv_err_required }
            if !employmentTypes.contains(a.employmentType) { e["details.employmentType"] = Str.inv_err_required }
            if let n = Int(a.adults), (1...20).contains(n) {} else { e["details.adults"] = Str.inv_err_range }
            if let n = Int(a.children.isEmpty ? "0" : a.children), (0...20).contains(n) {} else { e["details.children"] = Str.inv_err_range }
            if a.hasPets == nil { e["details.hasPets"] = Str.inv_err_required }
            if a.hasPets == true && a.petDetails.trimmed.count > 120 { e["details.petDetails"] = Str.inv_err_length }
            if a.smokes == nil { e["details.smokes"] = Str.inv_err_required }
            if !a.stayMonths.isEmpty { if let m = Int(a.stayMonths), (1...120).contains(m) {} else { e["details.stayMonths"] = Str.inv_err_range } }
        }
        if r.companyName != "OFF" {
            let c = a.companyName.trimmed
            if c.count > 120 { e["details.companyName"] = Str.inv_err_length } else if c.isEmpty && companyRequired(r, a) { e["details.companyName"] = Str.inv_err_required }
        }
        for (i, ref) in a.references.prefix(r.references).enumerated() {
            if !(2...120).contains(ref.name.trimmed.count) { e["details.references.\(i).name"] = Str.inv_err_length }
            if !(2...40).contains(ref.relation.trimmed.count) { e["details.references.\(i).relation"] = Str.inv_err_length }
            if !phoneOk(ref.phone) { e["details.references.\(i).phone"] = Str.owner_err_phone }
        }
        if r.backgroundVerification && !a.backgroundConsent { e["details.backgroundConsent"] = Str.inv_err_consent }
        return e
    }
    static func warnings(_ r: InviteRequirements, _ a: TenantAnswers, _ h: HouseRules) -> [String] {
        guard r.askDetails else { return [] }
        var w: [String] = []
        if a.hasPets == true && h.petsAllowed == "NO" { w.append(Str.inv_warn_pets) }
        if a.smokes == true && h.smokingAllowed == "NO" { w.append(Str.inv_warn_smoking) }
        if let s = Int(a.stayMonths), let l = h.lockInMonths, s < l { w.append(F(Str.inv_warn_lock_in, l)) }
        return w
    }
    static func body(_ r: InviteRequirements, _ a: TenantAnswers) -> JSON {
        var d: [String: Any] = [:]
        if r.askDetails {
            d["tenantType"] = a.tenantType; d["employmentType"] = a.employmentType
            d["adults"] = Int(a.adults) ?? 1; d["children"] = Int(a.children.isEmpty ? "0" : a.children) ?? 0
            d["hasPets"] = a.hasPets == true
            d["petDetails"] = a.hasPets == true && !a.petDetails.trimmed.isEmpty ? a.petDetails.trimmed : NSNull()
            d["smokes"] = a.smokes == true
            d["stayMonths"] = Int(a.stayMonths).map { $0 as Any } ?? NSNull()
        }
        if r.companyName != "OFF" { d["companyName"] = a.companyName.trimmed.isEmpty ? NSNull() : a.companyName.trimmed }
        if r.references > 0 {
            d["references"] = a.references.prefix(r.references).map { ["name": $0.name.trimmed, "relation": $0.relation.trimmed, "phone": $0.phone.filter { !" -()".contains($0) }] }
        }
        if r.backgroundVerification { d["backgroundConsent"] = a.backgroundConsent }
        return JSON(any: ["details": d])
    }
}

// MARK: - Leases

struct LeaseSummary: Equatable, Identifiable {
    var id: String
    var propertyId = "", status = "", propertyTitle = "", place = "", monthlyRent = "", securityDeposit = ""
    var rentDueDay: Int?
    var startDate = "", endDate = "", otherName = "", address = "", otherPhone = "", endedOn = ""
    var isActive: Bool { status.isEmpty || ["ACTIVE", "CLOSE_REQUESTED", "NOTICE"].contains(status) }

    static func from(_ root: JSON, id: String) -> LeaseSummary {
        let l = root.obj("lease") ?? root
        let prop = l.obj("property"), unit = l.obj("unit"), bed = l.obj("bed")
        let other = l.obj("counterparty") ?? l.obj("landlord") ?? l.obj("tenant")
        return LeaseSummary(
            id: l.textOrNil("id") ?? id, propertyId: l.textOrNil("propertyId") ?? prop?.text("id") ?? "", status: l.text("status").uppercased(),
            propertyTitle: prop?.text("title") ?? "",
            place: l.textOrNil("place") ?? [unit?.text("unitNumber"), bed?.text("bedNumber"), prop?.text("city")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            monthlyRent: l.text("monthlyRent"), securityDeposit: l.text("securityDeposit"), rentDueDay: l.int("rentDueDay"),
            startDate: l.text("startDate"), endDate: l.text("endDate"), otherName: other?.textOrNil("fullName") ?? other?.text("name") ?? "",
            address: l.textOrNil("address") ?? [prop?.text("addressLine") ?? "", prop?.text("locality") ?? "", prop?.text("city") ?? "", prop?.text("pincode") ?? ""].filter { !$0.isEmpty }.joined(separator: ", "),
            otherPhone: other?.text("phone") ?? "", endedOn: l.textOrNil("endedAt") ?? l.textOrNil("closedAt") ?? l.text("exitDate"))
    }
}

struct ExitUndo: Equatable { var id = "", requestedByRole = "", requestedBy = "", reason = "", status = "PENDING", createdAt = ""; var canRespond = false, canCancel = false
    var isPending: Bool { status == "PENDING" }
}

struct LeaseExitRequest: Equatable, Identifiable {
    var id: String
    var leaseId = "", requestedByRole = "", requestedBy = "", reason = "", moveOutDate = "", status = "PENDING"
    var respondedBy: String?, respondedAt: String?, responseNote: String?, completedAt: String?
    var createdAt = ""
    var hasMyReview = false, canRespond = false, canCancel = false, canUndo = false
    var undo: ExitUndo?
    var isPending: Bool { status == "PENDING" }
    var isAccepted: Bool { status == "ACCEPTED" }

    static func from(_ o: JSON) -> LeaseExitRequest {
        let u = o.obj("undo").map { u in ExitUndo(id: u.text("id"), requestedByRole: u.text("requestedByRole").uppercased(), requestedBy: u.text("requestedBy"), reason: u.text("reason"),
                                                status: u.textOrNil("status")?.uppercased() ?? "PENDING", createdAt: u.text("createdAt"), canRespond: u.bool("canRespond"), canCancel: u.bool("canCancel")) }
        return LeaseExitRequest(id: o.text("id"), leaseId: o.text("leaseId"), requestedByRole: o.text("requestedByRole").uppercased(), requestedBy: o.text("requestedBy"),
                                reason: o.text("reason"), moveOutDate: o.text("moveOutDate"), status: o.textOrNil("status")?.uppercased() ?? "PENDING",
                                respondedBy: o.textOrNil("respondedBy"), respondedAt: o.textOrNil("respondedAt"), responseNote: o.textOrNil("responseNote"),
                                completedAt: o.textOrNil("completedAt"), createdAt: o.text("createdAt"), hasMyReview: o.bool("hasMyReview"),
                                canRespond: o.bool("canRespond"), canCancel: o.bool("canCancel"), canUndo: o.bool("canUndo"), undo: u?.isPending == true ? u : nil)
    }
}

struct LeaseExitState: Equatable {
    var leaseStatus = "ACTIVE"
    var side: String?
    var noticePeriodDays: Int?
    var endDate: String?
    var canRequest = false
    var open: LeaseExitRequest?
    var history: [LeaseExitRequest] = []
    var isTenant: Bool { side == "TENANT" }
    var isClosed: Bool { ["ENDED", "TERMINATED"].contains(leaseStatus) }
    var needsMyResponse: Bool { open?.canRespond == true && open?.isPending == true }

    static func from(_ o: JSON) -> LeaseExitState {
        LeaseExitState(leaseStatus: o.textOrNil("leaseStatus")?.uppercased() ?? "ACTIVE", side: o.textOrNil("side")?.uppercased(), noticePeriodDays: o.int("noticePeriodDays"),
                       endDate: o.textOrNil("endDate"), canRequest: o.bool("canRequest"), open: o.obj("open").map { LeaseExitRequest.from($0) },
                       history: o.arrayAt("history").map { LeaseExitRequest.from($0) })
    }
}

struct ReviewCategory: Equatable { var key: String; var label: String; var required = false }
struct ReviewForm: Equatable {
    var categories: [ReviewCategory] = []; var tags: [String] = []
    static let overall = "overall"
    var allCategories: [ReviewCategory] { categories.contains { $0.key == Self.overall } ? categories : [ReviewCategory(key: Self.overall, label: "Overall", required: true)] + categories }
}
struct LeaseReviewInfo: Equatable { var eligible = false; var hasMyReview = false; var form = ReviewForm() }
struct ReviewDraft: Equatable {
    var ratings: [String: Int] = [:]; var text = ""; var tags: Set<String> = []
    var isComplete: Bool { (1...5).contains(ratings[ReviewForm.overall] ?? 0) }
    var json: JSON {
        var d: [String: Any] = ["ratings": ratings.filter { (1...5).contains($0.value) }]
        if !text.trimmed.isEmpty { d["text"] = String(text.trimmed.prefix(3000)) }
        if !tags.isEmpty { d["tags"] = Array(tags.prefix(8)) }
        return JSON(any: d)
    }
}

struct PendingReview: Equatable, Identifiable {
    var leaseId: String
    var propertyId = "", propertyTitle = "", place = ""
    var unitId: String?, bedId: String?
    var otherName = "", endedAt = "", depositAmount = ""
    var id: String { leaseId }
    var asksDeposit: Bool { (Double(depositAmount) ?? 0) > 0 }
    static func from(_ o: JSON) -> PendingReview? {
        let lease = o.obj("lease")
        guard let id = o.textOrNil("leaseId") ?? lease?.textOrNil("id") else { return nil }
        let prop = o.obj("property") ?? lease?.obj("property")
        let other = o.obj("counterparty") ?? o.obj("landlord") ?? o.obj("tenant")
        return PendingReview(leaseId: id, propertyId: o.textOrNil("propertyId") ?? prop?.text("id") ?? "", propertyTitle: prop?.text("title") ?? "",
                             place: o.textOrNil("place") ?? lease?.text("place") ?? "",
                             unitId: o.textOrNil("unitId") ?? lease?.textOrNil("unitId") ?? o.obj("unit")?.textOrNil("id"),
                             bedId: o.textOrNil("bedId") ?? lease?.textOrNil("bedId") ?? o.obj("bed")?.textOrNil("id"),
                             otherName: other?.textOrNil("fullName") ?? o.text("otherName"), endedAt: o.textOrNil("endedAt") ?? lease?.text("endDate") ?? "",
                             depositAmount: o.textOrNil("securityDeposit") ?? lease?.text("securityDeposit") ?? "")
    }
}

enum LeaseExitRules {
    static let reasonMin = 10, reasonMax = 2000, declineMin = 5, noteMax = 1000
    static func defaultMoveOut(_ notice: Int?) -> SimpleDate { SimpleDate.from(Date().addingTimeInterval(Double(notice ?? 30) * 86400)) }
    static func isShortNotice(_ d: SimpleDate, notice: Int?) -> Bool {
        guard let n = notice, n > 0 else { return false }
        return d < SimpleDate.from(Date().addingTimeInterval(Double(n) * 86400))
    }
    static func reasonOk(_ r: String) -> Bool { (reasonMin...reasonMax).contains(r.trimmed.count) }
    static func declineOk(_ r: String) -> Bool { (declineMin...noteMax).contains(r.trimmed.count) }
    static let tenantReasons = ["Job transfer", "Moving to own house", "Rent too high", "Maintenance issues", "Personal reasons"]
    static let landlordReasons = ["Selling the property", "Family moving in", "Renovation", "Rent not paid", "Personal reasons"]
}

// MARK: - Repositories

final class BrowseRepository {
    static let shared = BrowseRepository()
    private let api = APIClient.shared

    func browse(_ f: BrowseFilters, page: Int) async -> Result<Page<Listing>, AppError> {
        Repo.call(await api.send("GET browse", "GET", "api/v1/browse", query: f.query(page: page), noCache: page == 1)) { r in
            let items = r.data.arrayAt("items", "listings").map { Listing.from($0) }.filter { !$0.id.isEmpty }
            let p = r.meta.int("page", page)
            return Page(items: items, page: p, totalPages: r.meta.int("totalPages", p), total: r.meta.int("total", items.count))
        }
    }
    func locations(_ q: String) async -> Result<[LocationSuggestion], AppError> {
        Repo.call(await api.send("GET browse/locations", "GET", "api/v1/browse/locations", query: ["q": q, "limit": "8"])) { $0.data.arrayAt("items").compactMap { LocationSuggestion.from($0) } }
    }
    func listing(_ id: String) async -> Result<ListingDetail, AppError> {
        Repo.call(await api.send("GET browse/{id}", "GET", "api/v1/browse/\(id)", noCache: true)) { ListingDetail.from($0.data) }
    }
    func reviews(_ propertyId: String, unitId: String?, bedId: String?) async -> Result<ReviewsPreview, AppError> {
        Repo.call(await api.send("GET property reviews", "GET", "api/v1/properties/\(propertyId)/reviews", query: ["limit": "5", "unitId": unitId, "bedId": bedId])) { r in
            let stats = r.meta.obj("stats")
            let reviews = r.data.arrayAt("items", "reviews").map { o in
                Review(id: o.text("id"), rating: o.double("rating") ?? o.double("overallRating"), comment: o.textOrNil("comment") ?? o.text("text"),
                       authorName: o.obj("author")?.textOrNil("fullName") ?? o.text("authorName"), createdAt: o.text("createdAt"),
                       place: o.textOrNil("place") ?? o.obj("unit")?.text("unitNumber") ?? "", tags: o.strings("tags"))
            }
            var cats: [String: Double] = [:]
            for (k, v) in stats?.obj("categories")?.object ?? [:] { if let d = v.double { cats[k] = d } }
            return ReviewsPreview(average: stats?.double("average") ?? stats?.double("averageRating"), count: stats?.int("count", reviews.count) ?? reviews.count, categories: cats, reviews: reviews)
        }
    }
    func apply(_ propertyId: String, _ i: ApplyInput) async -> Result<String, AppError> {
        var b: [String: Any?] = ["occupants": i.occupants]
        if let u = i.unitId { b["unitId"] = u }
        if let bd = i.bedId { b["bedId"] = bd }
        if let d = i.proposedMoveIn { b["proposedMoveIn"] = d.iso }
        if !i.message.trimmed.isEmpty { b["message"] = i.message.trimmed }
        return Repo.done(await api.send("POST browse/apply", "POST", "api/v1/browse/\(propertyId)/apply", body: JSON.body(b)))
    }
    func enquire(_ propertyId: String, message: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST browse/enquire", "POST", "api/v1/browse/\(propertyId)/enquire", body: JSON(any: ["message": message.trimmed])))
    }
    func report(_ propertyId: String, reason: String, details: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST fraud-reports", "POST", "api/v1/fraud-reports", body: JSON(any: ["propertyId": propertyId, "reason": reason, "details": details.trimmed])))
    }
    func activeLease() async -> Result<LeaseSummary?, AppError> {
        switch await api.send("GET leases (active)", "GET", "api/v1/leases", query: ["status": "ACTIVE", "pageSize": "1"], noCache: true) {
        case .success(let r): return .success(r.data.arrayAt("items", "leases").first.map { LeaseSummary.from($0, id: "") })
        case .failure(let e): return .failure(e)
        }
    }
    func myApplications(status: String = "ALL") async -> Result<[TenantApplication], AppError> {
        Repo.call(await api.send("GET applications", "GET", "api/v1/applications", query: ["status": status], noCache: true)) { $0.data.arrayAt("items", "applications").map { TenantApplication.from($0) } }
    }
    func withdraw(_ id: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST applications/withdraw", "POST", "api/v1/applications/\(id)/withdraw"))
    }
}

final class LeaseRepository {
    static let shared = LeaseRepository()
    private let api = APIClient.shared

    func lease(_ id: String) async -> Result<LeaseSummary, AppError> {
        Repo.call(await api.send("GET lease", "GET", "api/v1/leases/\(id)", noCache: true)) { LeaseSummary.from($0.data, id: id) }
    }
    func myLeases() async -> Result<[LeaseSummary], AppError> {
        Repo.call(await api.send("GET leases (tenant)", "GET", "api/v1/leases", query: ["role": "tenant"], noCache: true)) {
            $0.data.arrayAt("leases", "items").map { LeaseSummary.from($0, id: "") }.filter { !$0.id.isEmpty }
        }
    }
    func exitState(_ id: String) async -> Result<LeaseExitState, AppError> {
        Repo.call(await api.send("GET lease exit", "GET", "api/v1/leases/\(id)/exit", noCache: true)) { LeaseExitState.from($0.data) }
    }
    private func action(_ name: String, _ path: String, _ body: [String: Any] = [:]) async -> Result<(String, Bool), AppError> {
        switch await api.send(name, "POST", path, body: JSON(any: body)) {
        case .success(let r): return .success((r.message, r.data.bool("closed")))
        case .failure(let e): return .failure(e.withFieldIssues())
        }
    }
    func requestExit(_ id: String, reason: String, moveOut: SimpleDate, review: ReviewDraft?) async -> Result<(String, Bool), AppError> {
        var b: [String: Any] = ["reason": reason.trimmed, "moveOutDate": moveOut.iso]
        if let r = review { b["review"] = r.json.any }
        return await action("POST lease exit", "api/v1/leases/\(id)/exit", b)
    }
    func acceptExit(_ id: String, note: String, review: ReviewDraft?) async -> Result<(String, Bool), AppError> {
        var b: [String: Any] = [:]
        if !note.trimmed.isEmpty { b["note"] = note.trimmed }
        if let r = review { b["review"] = r.json.any }
        return await action("POST lease exit/accept", "api/v1/leases/\(id)/exit/accept", b)
    }
    func declineExit(_ id: String, note: String) async -> Result<(String, Bool), AppError> { await action("POST lease exit/decline", "api/v1/leases/\(id)/exit/decline", ["note": note.trimmed]) }
    func cancelExit(_ id: String) async -> Result<(String, Bool), AppError> { await action("POST lease exit/cancel", "api/v1/leases/\(id)/exit/cancel") }
    func requestUndo(_ id: String, reason: String) async -> Result<(String, Bool), AppError> { await action("POST lease exit/undo", "api/v1/leases/\(id)/exit/undo", ["reason": reason.trimmed]) }
    func acceptUndo(_ id: String) async -> Result<(String, Bool), AppError> { await action("POST lease exit/undo/accept", "api/v1/leases/\(id)/exit/undo/accept") }
    func declineUndo(_ id: String, note: String) async -> Result<(String, Bool), AppError> { await action("POST lease exit/undo/decline", "api/v1/leases/\(id)/exit/undo/decline", ["note": note.trimmed]) }
    func cancelUndo(_ id: String) async -> Result<(String, Bool), AppError> { await action("POST lease exit/undo/cancel", "api/v1/leases/\(id)/exit/undo/cancel") }

    func reviewInfo(_ id: String) async -> Result<LeaseReviewInfo, AppError> {
        Repo.call(await api.send("GET lease review", "GET", "api/v1/leases/\(id)/review", noCache: true)) { r in
            let f = r.data.obj("form")
            let hasMine: Bool = { if let m = r.data["myReview"], !m.isNull { return true }; return false }()
            return LeaseReviewInfo(eligible: r.data.bool("eligible"), hasMyReview: hasMine,
                                   form: ReviewForm(categories: f?.arrayAt("categories").compactMap { c in c.textOrNil("key").map { ReviewCategory(key: $0, label: c.textOrNil("label") ?? $0, required: c.bool("required")) } } ?? [],
                                                    tags: (f?["tags"]?.array ?? []).map(enumText).filter { !$0.isEmpty }))
        }
    }
    func postReview(_ id: String, _ r: ReviewDraft) async -> Result<(String, Bool), AppError> {
        await action("POST lease review", "api/v1/leases/\(id)/review", (r.json.any as? [String: Any]) ?? [:])
    }
    func pendingReviews() async -> Result<[PendingReview], AppError> {
        Repo.call(await api.send("GET reviews/pending", "GET", "api/v1/reviews/pending", noCache: true)) { $0.data.arrayAt("items", "reviews", "leases").compactMap { PendingReview.from($0) } }
    }
    /// refunded: YES / PARTIAL / NO.
    func depositRefund(_ id: String, answer: String, amount: String) async -> Result<(String, Bool), AppError> {
        var b: [String: Any] = ["refunded": answer]
        if answer == "PARTIAL", let a = Double(amount) { b["amount"] = a }
        return await action("POST lease deposit-refund", "api/v1/leases/\(id)/deposit-refund", b)
    }
}

final class InvitationRepository {
    static let shared = InvitationRepository()
    private let api = APIClient.shared

    func invitation(token: String) async -> Result<TenantInvitation, AppError> {
        Repo.call(await api.send("GET invitations/token", "GET", "api/v1/invitations/token/\(token)", noCache: true)) { TenantInvitation.from($0.data, token: token) }
    }
    func mine() async -> Result<[TenantInvitation], AppError> {
        Repo.call(await api.send("GET invitations/mine", "GET", "api/v1/invitations/mine", noCache: true)) { r in
            r.data.arrayAt("items", "invitations").compactMap { e in e.textOrNil("token").flatMap { TenantInvitation.from(e, token: $0) } }.filter(\.isPending)
        }
    }
    private func decide(_ name: String, _ path: String, _ body: JSON) async -> Result<InvitationDecision, AppError> {
        switch await api.send(name, "POST", path, body: body) {
        case .success(let r):
            return .success(InvitationDecision(message: r.message, leaseId: r.data.textOrNil("leaseId") ?? r.data.obj("lease")?.textOrNil("id"),
                                               documentsToShare: TenantInvitation.documentOptions(r.data["documentsToShare"])))
        case .failure(let e):
            if case .server(400, _, _, let m, let details) = e {
                var issues: [String: String] = [:]
                for i in details?.arrayAt("issues") ?? [] {
                    let path = i["path"]?.array.map { $0.map(\.string).joined(separator: ".") } ?? i.text("path")
                    if !path.isEmpty { issues[path] = i.textOrNil("message") ?? m }
                }
                return .failure(.fieldIssues(message: m, issues: issues))
            }
            return .failure(e.withFieldIssues())
        }
    }
    func accept(token: String, answers: TenantAnswers?, requirements: InviteRequirements?) async -> Result<InvitationDecision, AppError> {
        let body = (answers != nil && requirements != nil) ? InviteAnswerRules.body(requirements!, answers!) : JSON.object([:])
        return await decide("POST invitations/token/accept", "api/v1/invitations/token/\(token)/accept", body)
    }
    func reject(token: String, reason: String) async -> Result<InvitationDecision, AppError> {
        var b: [String: Any] = [:]
        if !reason.trimmed.isEmpty { b["reason"] = String(reason.trimmed.prefix(500)) }
        return await decide("POST invitations/token/reject", "api/v1/invitations/token/\(token)/reject", JSON(any: b))
    }
}
