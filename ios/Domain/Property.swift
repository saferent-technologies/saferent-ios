//
//  Property.swift
//  SafeRent
//
//  Property models, dynamic form definitions, mappers and rules (Android Property.kt, PropertyForms.kt,
//  PropertyMappers.kt, PropertyRules.kt).
//

import Foundation

// MARK: - Types

enum PropertyStructure: String {
    case multiUnit = "MULTI_UNIT", villa = "VILLA", singleUnit = "SINGLE_UNIT", duplex = "DUPLEX", roomsBeds = "ROOMS_BEDS"
    var usesRooms: Bool { self == .roomsBeds }
    var singleUnit: Bool { self == .singleUnit || self == .villa }
    static func of(_ v: String?) -> PropertyStructure { PropertyStructure(rawValue: (v ?? "").trimmed.uppercased()) ?? .multiUnit }
}

enum FieldType: String {
    case text = "TEXT", textarea = "TEXTAREA", integer = "INTEGER", decimal = "DECIMAL", money = "MONEY"
    case boolean = "BOOLEAN", disclosure = "DISCLOSURE", select = "SELECT", date = "DATE"
    var numeric: Bool { self == .integer || self == .decimal || self == .money }
    static func of(_ v: String?) -> FieldType { FieldType(rawValue: (v ?? "").trimmed.uppercased()) ?? .text }
}

struct RequiredWhen: Equatable { var field: String; var equals: String; var orEquals: Set<String> = [] }
struct ShownWhen: Equatable { var field: String; var anyOf: Set<String> = []; var noneOf: Set<String> = [] }

struct FieldDef: Equatable, Identifiable {
    var key: String
    var label: String
    var type: FieldType
    var required = false
    var maxLength: Int?
    var min: Double?
    var max: Double?
    var options: [String] = []
    var requiredWhen: RequiredWhen?
    var digitsOnly = false
    var shownWhen: ShownWhen?
    var id: String { key }

    static func from(_ j: JSON) -> FieldDef {
        let key = j.text("key")
        var rw: RequiredWhen?
        if let r = j.obj("requiredWhen"), !r.text("field").isEmpty {
            rw = RequiredWhen(field: r.text("field"), equals: r["equals"].map(enumText) ?? "")
        }
        return FieldDef(key: key, label: j.textOrNil("label") ?? key, type: .of(j.textOrNil("type")),
                        required: j.bool("required"), maxLength: j.int("maxLength"), min: j.double("min"), max: j.double("max"),
                        options: (j["options"]?.array ?? []).map(enumText).filter { !$0.isEmpty }, requiredWhen: rw)
    }
}

/// Server enum value: "X" or { value | key }.
func enumText(_ j: JSON) -> String {
    if let o = j.object { return (o["value"] ?? o["key"]).map(enumText) ?? "" }
    return j.string
}

struct PropertyTypeDef: Equatable, Identifiable {
    var key: String
    var label: String
    var category: String
    var structure: PropertyStructure
    var enabled = true
    var unitKind = ""
    var unitLabel = ""
    var listingTypes: [String] = []
    var floorWise = false
    var buildingFields: [FieldDef] = []
    var unitFields: [FieldDef] = []
    var id: String { key }
    var isFlat: Bool {
        [key, category, unitKind, unitLabel].contains { $0.uppercased().contains("FLAT") || $0.uppercased().contains("APARTMENT") }
    }
}

struct PropertyCategory: Equatable, Identifiable { var key: String; var label: String; var types: [PropertyTypeDef]; var id: String { key } }
struct WizardStepDef: Equatable { var step: Int; var key: String; var title: String }

struct PropertyTypes: Equatable {
    var categories: [PropertyCategory] = []
    var wizardSteps: [WizardStepDef] = []
    var enums: [String: [String]] = [:]
    func type(_ key: String?) -> PropertyTypeDef? { categories.flatMap(\.types).first { $0.key == key } }
    func `enum`(_ name: String, _ fallback: [String] = []) -> [String] { (enums[name]?.isEmpty == false) ? enums[name]! : fallback }

    static func from(_ d: JSON) -> PropertyTypes {
        var cats: [PropertyCategory] = []
        for c in d.arrayAt("categories") {
            let ck = c.text("key")
            let types: [PropertyTypeDef] = c.arrayAt("types").compactMap { t in
                guard !t.text("key").isEmpty, t.boolOrNil("enabled") ?? true else { return nil }
                var def = PropertyTypeDef(
                    key: t.text("key"), label: t.textOrNil("label") ?? t.text("key"),
                    category: t.textOrNil("category") ?? ck, structure: .of(t.textOrNil("structure")),
                    unitKind: t.text("unitKind"), unitLabel: t.text("unitLabel"),
                    listingTypes: t.strings("listingTypes"), floorWise: t.bool("floorWise"),
                    buildingFields: t.arrayAt("buildingFields").map { FieldDef.from($0) }.filter { !$0.key.isEmpty }
                        .filter { !FieldOverrides.hiddenInBuilding($0) }.map { FieldOverrides.adjust($0) },
                    unitFields: t.arrayAt("unitFields").map { FieldDef.from($0) }.filter { !$0.key.isEmpty }.map { FieldOverrides.adjust($0) })
                if def.isFlat { def.buildingFields = def.buildingFields.map { BuildingLimits.forFlats($0) } }
                return def
            }
            if !types.isEmpty { cats.append(PropertyCategory(key: ck, label: c.textOrNil("label") ?? ck, types: types)) }
        }
        let steps = d.arrayAt("wizardSteps").compactMap { s -> WizardStepDef? in
            guard let n = s.int("step") else { return nil }
            return WizardStepDef(step: n, key: s.text("key"), title: s.text("title"))
        }
        var enums: [String: [String]] = [:]
        for (k, v) in d.obj("enums")?.object ?? [:] {
            let list = (v.array ?? []).map(enumText).filter { !$0.isEmpty && $0 != "..." }
            if !list.isEmpty { enums[k] = list }
        }
        return PropertyTypes(categories: cats, wizardSteps: steps, enums: enums)
    }
}

struct Bed: Equatable, Identifiable { var id: String; var bedNumber: String; var availabilityStatus = ""; var rent: String?; var version = 1 }

struct PropertyUnit: Equatable, Identifiable {
    var id: String
    var code = ""
    var version = 1
    var unitNumber = ""
    var values: [String: String] = [:]
    var amenities: [String: String] = [:]
    var imageIds: [String] = []
    var isOccupied: Bool { values["availabilityStatus"]?.uppercased() == "OCCUPIED" }
}

struct PropertyRoom: Equatable, Identifiable {
    var id: String
    var roomNumber = ""
    var version = 1
    var values: [String: String] = [:]
    var beds: [Bed] = []
    var amenities: [String: String] = [:]
    var imageIds: [String] = []
    var isFullyOccupied: Bool { !beds.isEmpty && beds.allSatisfy { $0.availabilityStatus.uppercased() == "OCCUPIED" } }
}

struct PropertyImage: Equatable, Identifiable {
    var id: String; var category: String; var slot: Int?; var status = ""; var url = ""; var displayOrder: Int?; var unitId: String?; var roomId: String?
}

struct PropertyVideo: Equatable, Identifiable {
    var id: String; var url: String; var thumbnailUrl = ""; var durationSec = 0; var status = "PENDING"; var unitId: String?; var roomId: String?; var rejectionReason = ""
}

struct PropertyDocument: Equatable, Identifiable { var id: String; var code = ""; var docType: String; var status = ""; var originalName = "" }

struct CompletenessSection: Equatable { var key: String; var label: String; var score: Int; var missing: [String] }
struct Completeness: Equatable {
    var score = 0; var sections: [CompletenessSection] = []; var note = ""
    static func from(_ j: JSON?) -> Completeness {
        guard let j else { return Completeness() }
        return Completeness(score: j.int("score", 0),
                            sections: j.arrayAt("sections").map { CompletenessSection(key: $0.text("key"), label: $0.textOrNil("label") ?? $0.text("key"), score: $0.int("score", 0), missing: $0.strings("missing")) },
                            note: j.text("note"))
    }
}

struct Charge: Equatable { var kind: String; var billing: String; var amount = ""; var frequency = "" }

struct AmenityItem: Equatable, Identifiable { var key: String; var label: String; var id: String { key } }
struct AmenityGroup: Equatable, Identifiable { var key: String; var label: String; var items: [AmenityItem]; var id: String { key } }

struct Property: Equatable, Identifiable {
    var id: String
    var code = ""
    var version = 1
    var propertyType = ""
    var propertyTypeLabel = ""
    var structure: PropertyStructure = .multiUnit
    var listingType = "RENT"
    var title = ""
    var description = ""
    var addressLine = ""
    var locality = ""
    var city = ""
    var state = ""
    var pincode = ""
    var latitude: Double?
    var longitude: Double?
    var building: [String: String] = [:]
    var pricing: [String: String] = [:]
    var charges: [Charge] = []
    /// Extras for tenants, e.g. "200 units of electricity free every month" (pricing.benefits).
    var benefits: [String] = []
    var units: [PropertyUnit] = []
    var rooms: [PropertyRoom] = []
    var images: [PropertyImage] = []
    var videos: [PropertyVideo] = []
    var videosFromServer = true
    var documents: [PropertyDocument] = []
    var publicationStatus = "DRAFT"
    var verificationStatus = ""
    var wizardStep = 1
    var completeness = Completeness()
    var activeStatus = "ACTIVE"
    var moderationNote = ""
    var rentFrom = ""
    var rentTo = ""
    var availableCount = 0
    var occupiedCount = 0
    var coverImageId: String?
    var amenities: [(String, String)] = []

    var hasTenants: Bool { units.contains { $0.isOccupied } || rooms.contains { $0.beds.contains { $0.availabilityStatus.uppercased() == "OCCUPIED" } } }
    var isApartment: Bool { propertyType.uppercased() == "APARTMENT" }

    static func == (a: Property, b: Property) -> Bool {
        a.id == b.id && a.version == b.version && a.title == b.title && a.publicationStatus == b.publicationStatus && a.activeStatus == b.activeStatus
            && a.units == b.units && a.rooms == b.rooms && a.images == b.images && a.videos == b.videos && a.documents == b.documents
            && a.building == b.building && a.pricing == b.pricing && a.charges == b.charges && a.wizardStep == b.wizardStep
            && a.addressLine == b.addressLine && a.city == b.city && a.description == b.description && a.completeness == b.completeness
    }

    /// Primitive fields of an object → strings.
    static func primitives(_ j: JSON?, skip: Set<String> = []) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in j?.object ?? [:] where !skip.contains(k) {
            switch v { case .string, .number, .bool: out[k] = v.string; default: break }
        }
        return out
    }

    private static func amenityMap(_ j: JSON) -> [String: String] {
        var m: [String: String] = [:]
        for a in j.arrayAt("amenities") {
            let k = a.textOrNil("key") ?? a.textOrNil("label")
            if let k { m[k] = a.textOrNil("status") ?? "YES" }
        }
        return m
    }

    /// `data` may be the property, or { property: {...} }.
    static func from(_ data: JSON) -> Property {
        let j = data.obj("property") ?? data
        let pricing = j.obj("pricing")
        let charges = pricing?.arrayAt("charges").map { Charge(kind: $0.text("kind"), billing: $0.text("billing"), amount: $0.text("amount"), frequency: $0.text("frequency")) } ?? []
        let skip: Set<String> = ["id", "code", "version", "createdAt", "updatedAt"]
        let units = j.arrayAt("units").map { u -> PropertyUnit in
            var nested = primitives(u.obj("attributes")).merging(primitives(u.obj("pricing"))) { $1 }
            for (k, v) in primitives(u.obj("occupancy")) { nested["occupancy.\(k)"] = v }
            return PropertyUnit(id: u.text("id"), code: u.text("code"), version: u.int("version", 1), unitNumber: u.text("unitNumber"),
                                values: nested.merging(primitives(u, skip: skip)) { $1 }, amenities: amenityMap(u),
                                imageIds: (u["imageIds"]?.array ?? []).map(enumText))
        }
        let rooms = j.arrayAt("rooms").map { r in
            PropertyRoom(id: r.text("id"), roomNumber: r.text("roomNumber"), version: r.int("version", 1), values: primitives(r, skip: skip),
                         beds: r.arrayAt("beds").map { Bed(id: $0.text("id"), bedNumber: $0.text("bedNumber"), availabilityStatus: $0.text("availabilityStatus"), rent: $0.textOrNil("rent"), version: $0.int("version", 1)) },
                         amenities: amenityMap(r), imageIds: (r["imageIds"]?.array ?? []).map(enumText))
        }
        let images = j.arrayAt("images").map {
            PropertyImage(id: $0.text("id"), category: $0.text("category"), slot: $0.int("slot"), status: $0.text("status"), url: $0.text("url"),
                          displayOrder: $0.int("displayOrder"), unitId: $0.textOrNil("unitId"), roomId: $0.textOrNil("roomId"))
        }
        let videos = j.arrayAt("videos").filter { !$0.text("id").isEmpty }.map { v in
            PropertyVideo(id: v.text("id"), url: v.textOrNil("url") ?? "/api/v1/files/property-videos/\(v.text("id"))", thumbnailUrl: v.text("thumbnailUrl"),
                          durationSec: v.int("durationSec", 0), status: v.textOrNil("status") ?? "PENDING", unitId: v.textOrNil("unitId"), roomId: v.textOrNil("roomId"),
                          rejectionReason: v.text("rejectionReason"))
        }
        return Property(
            id: j.text("id"), code: j.text("code"), version: j.int("version", 1), propertyType: j.text("propertyType"),
            propertyTypeLabel: j.text("propertyTypeLabel"), structure: .of(j.textOrNil("structure")), listingType: j.textOrNil("listingType") ?? "RENT",
            title: j.text("title"), description: j.text("description"), addressLine: j.text("addressLine"), locality: j.text("locality"),
            city: j.text("city"), state: j.text("state"), pincode: j.text("pincode"), latitude: j.double("latitude"), longitude: j.double("longitude"),
            building: primitives(j.obj("building")), pricing: primitives(pricing, skip: ["charges", "benefits"]), charges: charges,
            benefits: (pricing?["benefits"]?.array ?? []).map(\.string).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }, units: units, rooms: rooms,
            images: images, videos: videos, videosFromServer: j["videos"]?.array != nil,
            documents: j.arrayAt("documents").map { PropertyDocument(id: $0.text("id"), code: $0.text("code"), docType: $0.text("docType"), status: $0.text("status"), originalName: $0.text("originalName")) },
            publicationStatus: j.textOrNil("publicationStatus") ?? "DRAFT", verificationStatus: j.text("verificationStatus"),
            wizardStep: j.int("wizardStep", 1), completeness: .from(j.obj("completeness")), activeStatus: j.textOrNil("activeStatus") ?? "ACTIVE",
            moderationNote: j.text("moderationNote"), rentFrom: j.text("rentFrom"), rentTo: j.text("rentTo"),
            availableCount: j.int("availableCount", 0), occupiedCount: j.int("occupiedCount", 0), coverImageId: j.textOrNil("coverImageId"),
            amenities: j.arrayAt("amenities").map { ($0.textOrNil("label") ?? $0.text("key"), $0.text("status")) })
    }
}

enum AmenityCatalog {
    static func groups(_ d: JSON) -> [AmenityGroup] {
        func item(_ e: JSON) -> AmenityItem? {
            if e.object == nil { let t = enumText(e); return t.isEmpty ? nil : AmenityItem(key: t, label: t) }
            guard let k = e.textOrNil("key") else { return nil }
            return AmenityItem(key: k, label: e.textOrNil("label") ?? k)
        }
        let groups = d.arrayAt("groups", "amenities", "items")
        if !groups.isEmpty, groups.allSatisfy({ $0["items"]?.array != nil }) {
            return groups.map { AmenityGroup(key: $0.text("key"), label: $0.textOrNil("label") ?? $0.text("key"), items: $0.arrayAt("items").compactMap(item)) }
                .filter { !$0.items.isEmpty }
        }
        let items = groups.compactMap(item)
        return items.isEmpty ? [] : [AmenityGroup(key: "ALL", label: "", items: items)]
    }
}

// MARK: - Rules

enum WizardStep {
    static let category = 1, basic = 2, location = 3, building = 4, units = 5, pricing = 6, optional = 7, photos = 8, documents = 9, ownership = 10
    static let last = ownership, count = 10
}

enum FieldError: Equatable {
    case required, tooLong(Int), belowMin(Double), aboveMax(Double), notANumber, server(String)
    var message: String {
        switch self {
        case .required: return "Required"
        case .tooLong(let n): return "At most \(n) characters"
        case .belowMin(let m): return "Must be at least \(Money.plain(m))"
        case .aboveMax(let m): return "Must be at most \(Money.plain(m))"
        case .notANumber: return "Enter a valid number"
        case .server(let m): return m
        }
    }
}

enum FormVisibility {
    static func isShown(_ f: FieldDef, _ values: [String: String], _ all: [FieldDef]) -> Bool {
        guard let rule = f.shownWhen else { return true }
        if let parent = all.first(where: { $0.key == rule.field }), !isShown(parent, values, all) { return false }
        let v = (values[rule.field] ?? "").trimmed.uppercased()
        if !rule.anyOf.isEmpty { return rule.anyOf.contains(v) }
        if !rule.noneOf.isEmpty { return !rule.noneOf.contains(v) }
        return !v.isEmpty
    }
    static func visible(_ fields: [FieldDef], _ values: [String: String]) -> [FieldDef] { fields.filter { isShown($0, values, fields) } }
    static func clean(_ fields: [FieldDef], _ values: [String: String]) -> [String: String] {
        let keys = Set(visible(fields, values).map(\.key))
        return values.filter { keys.contains($0.key) }
    }
    static func unanswered(_ fields: [FieldDef], _ values: [String: String]) -> Int {
        visible(fields, values).filter { (values[$0.key] ?? "").trimmed.isEmpty }.count
    }
}

enum FieldValidator {
    static func isRequired(_ f: FieldDef, _ values: [String: String]) -> Bool {
        guard let rule = f.requiredWhen else { return f.required }
        let v = (values[rule.field] ?? "").trimmed
        if rule.equals == "*" { return !v.isEmpty }
        return v.caseInsensitiveCompare(rule.equals) == .orderedSame || rule.orEquals.contains { $0.caseInsensitiveCompare(v) == .orderedSame }
    }

    static func validate(_ fields: [FieldDef], _ values: [String: String]) -> [String: FieldError] {
        var e: [String: FieldError] = [:]
        for f in FormVisibility.visible(fields, values) {
            let v = (values[f.key] ?? "").trimmed
            if v.isEmpty { if isRequired(f, values) { e[f.key] = .required }; continue }
            if let m = f.maxLength, v.count > m { e[f.key] = .tooLong(m) }
            if f.digitsOnly && !v.allSatisfy(\.isNumber) { e[f.key] = .notANumber }
            else if f.digitsOnly && !f.type.numeric, let n = Double(v) {
                if let mx = f.max, n > mx { e[f.key] = .aboveMax(mx) }
                if let mn = f.min, n < mn { e[f.key] = .belowMin(mn) }
            }
            if f.type.numeric {
                if let n = Double(v) {
                    if f.type == .integer && n.truncatingRemainder(dividingBy: 1) != 0 { e[f.key] = .notANumber }
                    else if let mn = f.min, n < mn { e[f.key] = .belowMin(mn) }
                    else if let mx = f.max, n > mx { e[f.key] = .aboveMax(mx) }
                } else { e[f.key] = .notANumber }
            }
        }
        return e
    }

    /// Form values → typed JSON (blank values left out).
    static func json(_ fields: [FieldDef], _ values: [String: String]) -> [String: Any] {
        let types = Dictionary(fields.map { ($0.key, $0.type) }, uniquingKeysWith: { a, _ in a })
        var out: [String: Any] = [:]
        for (k, raw) in values {
            let v = raw.trimmed
            if v.isEmpty || k.hasPrefix("_") { continue }
            switch types[k] {
            case .integer: out[k] = Int(v).map { $0 as Any } ?? v
            case .decimal: out[k] = Double(v).map { $0 as Any } ?? v
            case .boolean: out[k] = v.lowercased() == "true"
            default: out[k] = v
            }
        }
        return out
    }
}

enum ChargeError { case amountRequired, amountNotAllowed, notANumber
    var message: String {
        switch self {
        case .amountRequired: return "Enter the amount"
        case .amountNotAllowed: return "No amount for this billing type"
        case .notANumber: return "Enter a valid number"
        }
    }
}

enum ChargeRules {
    static func needsAmount(_ b: String) -> Bool { ["FIXED_MONTHLY", "ONE_TIME"].contains(b) }
    static func amountAllowed(_ b: String) -> Bool { !["INCLUDED_IN_RENT", "NOT_APPLICABLE", "NOT_DISCLOSED"].contains(b) }
    static func validate(_ charges: [Charge]) -> [Int: ChargeError] {
        var m: [Int: ChargeError] = [:]
        for (i, c) in charges.enumerated() {
            let a = c.amount.trimmed
            if needsAmount(c.billing) && a.isEmpty { m[i] = .amountRequired }
            else if !amountAllowed(c.billing) && !a.isEmpty { m[i] = .amountNotAllowed }
            else if !a.isEmpty && Double(a) == nil { m[i] = .notANumber }
        }
        return m
    }
}

enum SubmitProblems {
    static func stepFor(_ problem: String, apartment: Bool = false) -> Int {
        let p = problem.lowercased()
        func any(_ words: [String]) -> Bool { words.contains { p.contains($0) } }
        if apartment && any(["rent", "deposit", "price"]) && !p.contains("charge") { return WizardStep.units }
        if any(["pin", "address", "locality", "city", "state", "location", "latitude", "longitude"]) { return WizardStep.location }
        if any(["photo", "image"]) { return WizardStep.photos }
        if any(["power of attorney", "representative", "co-owner", "co owner", "ownership details", "owner share", "your share", "company name"]) { return WizardStep.ownership }
        if any(["document", "ownership", "deed"]) { return WizardStep.documents }
        if any(["rent", "deposit", "price", "charge", "maintenance"]) { return WizardStep.pricing }
        if any(["flat", "unit", "room", "bed", "villa", "house"]) { return WizardStep.units }
        if any(["title", "description", "listing"]) { return WizardStep.basic }
        if any(["building", "floor", "apartment name"]) { return WizardStep.building }
        if any(["utilit", "rule", "amenit", "polic"]) { return WizardStep.optional }
        if any(["type", "category"]) { return WizardStep.category }
        return WizardStep.last
    }
}

/// "FOUR_SHARING" → "Four sharing".
func humanize(_ v: String) -> String {
    let s = v.lowercased().replacingOccurrences(of: "_", with: " ")
    return s.prefix(1).uppercased() + s.dropFirst()
}

enum FieldOverrides {
    static let parkingOptions = ["BIKE", "CAR", "BOTH", "NONE"]
    static func hiddenInBuilding(_ f: FieldDef) -> Bool { f.key.range(of: "parking", options: .caseInsensitive) != nil }
    static func adjust(_ f: FieldDef) -> FieldDef {
        var f = f
        if ["unitNumber", "flatNumber"].contains(f.key) { f.type = .text; f.digitsOnly = true; return f }
        if f.key == "waterAvailability" { f.type = .text; f.digitsOnly = true; f.maxLength = 2; f.min = 0; f.max = 24; return f }
        let isParking = f.key.range(of: "parking", options: .caseInsensitive) != nil
        let isCount = f.key.range(of: "slot|count|number|spaces|total", options: [.regularExpression, .caseInsensitive]) != nil
        if isParking && !isCount && [.disclosure, .boolean, .select, .text].contains(f.type) { f.type = .select; f.options = parkingOptions }
        return f
    }
}

enum BuildingLimits {
    private static let floors = "^(total|no_?of|numberOf)_?floors?$|^floors?_?(count|total)$"
    private static let unitsRx = "^(total|no_?of|numberOf)_?(flats?|units?|apartments?)$|^(flats?|units?|apartments?)_?(count|total)$"
    static func isTotalFloors(_ k: String) -> Bool { k.range(of: floors, options: [.regularExpression, .caseInsensitive]) != nil }
    static func isTotalUnits(_ k: String) -> Bool { k.range(of: unitsRx, options: [.regularExpression, .caseInsensitive]) != nil }
    static func forFlats(_ f: FieldDef) -> FieldDef {
        guard isTotalFloors(f.key) || isTotalUnits(f.key) else { return f }
        var f = f
        if !f.type.numeric { f.type = .integer }
        f.required = true
        f.min = Swift.max(f.min ?? 1, 1)
        return f
    }
    static func maxUnits(_ b: [String: String]) -> Int? {
        guard let e = b.first(where: { isTotalUnits($0.key) }), let n = Double(e.value.trimmed), n > 0 else { return nil }
        return Int(n)
    }
    static func canAddUnit(_ b: [String: String], _ current: Int) -> Bool { maxUnits(b).map { current < $0 } ?? true }
    static func unitsError(_ b: [String: String], _ current: Int) -> (String, FieldError)? {
        guard let e = b.first(where: { isTotalUnits($0.key) }), let n = Double(e.value.trimmed) else { return nil }
        return current > Int(n) ? (e.key, .belowMin(Double(current))) : nil
    }
}

struct RequiredPhoto: Equatable, Hashable {
    var unitId: String?; var unitNumber: String; var slot: Int; var category = PhotoRequirements.bedroom; var roomId: String?
}

enum PhotoRequirements {
    static let bedroom = "BEDROOM", bathroom = "BATHROOM", balcony = "BALCONY", frontView = "FRONT_VIEW", livingRoom = "LIVING_ROOM", kitchen = "KITCHEN"
    static let counted = [livingRoom, bedroom, kitchen, bathroom, balcony]
    private static let countKeys: [String: [String]] = [
        bedroom: ["bedrooms", "bedroomCount", "noOfBedrooms"],
        bathroom: ["bathrooms", "bathroomCount", "noOfBathrooms"],
        balcony: ["balconies", "balconyCount", "noOfBalconies"],
        kitchen: ["kitchens", "kitchenCount", "noOfKitchens"],
        livingRoom: ["livingRooms", "livingRoomCount", "halls", "hallCount", "noOfHalls", "noOfLivingRooms"],
    ]

    static func count(_ u: PropertyUnit, _ category: String) -> Int {
        let fromField = (countKeys[category] ?? []).lazy.compactMap { u.values[$0].flatMap { Double($0.trimmed) }.map(Int.init) }.first
        let bhk = (u.values["bhkType"] ?? "").uppercased()
        var fromBhk: Int?
        switch category {
        case bedroom:
            if let r = bhk.range(of: #"(\d+)\s*BHK"#, options: .regularExpression) { fromBhk = Int(bhk[r].filter(\.isNumber)) }
        case livingRoom: fromBhk = bhk.contains("BHK") ? 1 : nil
        case kitchen: fromBhk = bhk.contains("BHK") || bhk.contains("RK") ? 1 : nil
        default: break
        }
        return Swift.min(Swift.max(fromField ?? fromBhk ?? 0, 0), 20)
    }

    static func required(_ p: Property, frontView: Bool = false, insideCategory: String = livingRoom) -> [RequiredPhoto] {
        let front = frontView ? [RequiredPhoto(unitId: nil, unitNumber: "", slot: 1, category: Self.frontView)] : []
        if p.structure.usesRooms { return front + p.rooms.map { RequiredPhoto(unitId: nil, unitNumber: $0.roomNumber, slot: 1, category: bedroom, roomId: $0.id) } }
        return front + p.units.flatMap { u -> [RequiredPhoto] in
            let c = counted.flatMap { cat in (0..<count(u, cat)).map { RequiredPhoto(unitId: u.id, unitNumber: u.unitNumber, slot: $0 + 1, category: cat) } }
            return c.isEmpty ? [RequiredPhoto(unitId: u.id, unitNumber: u.unitNumber, slot: 1, category: insideCategory)] : c
        }
    }

    static func missing(_ p: Property, frontView: Bool = false, insideCategory: String = livingRoom) -> [RequiredPhoto] {
        let req = required(p, frontView: frontView, insideCategory: insideCategory)
        var groups: [[RequiredPhoto]] = []
        var index: [String: Int] = [:]
        for r in req {
            let k = "\(r.category)|\(r.unitId ?? "")|\(r.roomId ?? "")"
            if let i = index[k] { groups[i].append(r) } else { index[k] = groups.count; groups.append([r]) }
        }
        let firstUnit = p.units.first?.id
        return groups.flatMap { needs -> [RequiredPhoto] in
            let n0 = needs[0]
            let photos = p.images.filter { img in
                if let rid = n0.roomId { return img.roomId == rid }
                return img.category == n0.category && (n0.unitId == nil || img.unitId == n0.unitId || (img.unitId == nil && n0.unitId == firstUnit))
            }
            let slots = Set(photos.compactMap(\.slot))
            let needSlots = Set(needs.map(\.slot))
            var spare = photos.filter { $0.slot == nil || !needSlots.contains($0.slot!) }.count
            return needs.sorted { $0.slot < $1.slot }.filter { n in
                if slots.contains(n.slot) { return false }
                if spare > 0 { spare -= 1; return false }
                return true
            }
        }
    }
}

enum ApartmentRules {
    static func flatPricingBody(_ values: [String: String]) -> [String: String] {
        var m: [String: String] = [:]
        for k in ["monthlyRent", "securityDeposit"] { if let v = values[k]?.trimmed, !v.isEmpty { m[k] = v } }
        return m
    }
    static func flatsWithoutPrice(_ units: [PropertyUnit]) -> [PropertyUnit] { units.filter { (Double($0.values["monthlyRent"] ?? "") ?? 0) <= 0 } }
    static func roomsWithoutPrice(_ rooms: [PropertyRoom]) -> [PropertyRoom] {
        rooms.filter { r in (Double(r.values["rentPerBed"] ?? "") ?? 0) <= 0 && !r.beds.contains { (Double($0.rent ?? "") ?? 0) > 0 } }
    }
    static let buildingCategories = ["FRONT_VIEW", "ENTRANCE", "BUILDING_EXTERIOR", "PARKING", "COMMON_AREA", "OTHER"]
}

enum FlatAmenityCycle {
    static func next(_ c: String?) -> String? {
        switch (c ?? "").uppercased() { case "": return "YES"; case "YES": return "NO"; case "NO": return "NOT_DISCLOSED"; default: return nil }
    }
}

enum UnitAvailability {
    static let status = "availabilityStatus", from = "availableFrom", notReadyKey = "_notReady", occupied = "OCCUPIED"
    static let notReadyStatuses = ["UNDER_MAINTENANCE", "RESERVED", "NOT_AVAILABLE"]
    static func formFields(_ f: [FieldDef]) -> [FieldDef] { f.filter { $0.key != status && $0.key != from } }
    /// Sent with every flat save (they are hidden from the form but still go to the server).
    static let sentFields: [FieldDef] = [
        FieldDef(key: from, label: from, type: .date),
        FieldDef(key: status, label: status, type: .select, options: ["AVAILABLE"] + notReadyStatuses),
    ]
    static func isOccupied(_ v: [String: String]) -> Bool { v[status]?.uppercased() == occupied }
    static func notReady(_ v: [String: String]) -> Bool { v[notReadyKey] == "true" }
    static func prefill(_ v: [String: String], today: SimpleDate = .today()) -> [String: String] {
        if isOccupied(v) { return v }
        let d = SimpleDate.parse(String((v[from] ?? "").prefix(10))).flatMap { $0 >= today ? $0 : nil } ?? today
        let s = (v[status] ?? "").uppercased()
        let nr = notReadyStatuses.contains(s)
        return v.merging([from: d.iso, status: nr ? s : "", notReadyKey: nr ? "true" : ""]) { $1 }
    }
    static func validate(_ v: [String: String], today: SimpleDate = .today()) -> [String: String] {
        if isOccupied(v) { return [:] }
        var e: [String: String] = [:]
        if let d = SimpleDate.parse(v[from] ?? ""), d >= today {} else { e[from] = "Pick today or a later date" }
        if notReady(v) && !notReadyStatuses.contains((v[status] ?? "").uppercased()) { e[status] = "Choose why it isn't ready" }
        return e
    }
    static func body(_ v: [String: String], isNew: Bool, today: SimpleDate = .today()) -> [String: String] {
        if isOccupied(v) { return [:] }
        let d = SimpleDate.parse(v[from] ?? "").flatMap { $0 >= today ? $0 : nil } ?? today
        var out = [from: d.iso]
        if notReady(v), notReadyStatuses.contains((v[status] ?? "").uppercased()) { out[status] = (v[status] ?? "").uppercased() }
        else if !isNew { out[status] = "AVAILABLE" }
        return out
    }
}

enum ListingTypes {
    static let rental = ["RENT", "LEASE"]
    static func rentalOnly(_ t: [String]) -> [String] {
        var seen: [String] = []
        for x in t.map({ $0.uppercased() }) where rental.contains(x) && !seen.contains(x) { seen.append(x) }
        return seen.isEmpty ? ["RENT"] : seen
    }
    static func safe(_ t: String?) -> String { t.map { $0.uppercased() }.flatMap { rental.contains($0) ? $0 : nil } ?? "RENT" }
}

// MARK: - App-side forms

enum PropertyForms {
    static let disclosureDefault = ["YES", "NO", "NOT_APPLICABLE", "NOT_DISCLOSED"]
    private static func f(_ key: String, _ type: FieldType, required: Bool = false, maxLength: Int? = nil, min: Double? = nil, max: Double? = nil,
                          options: [String] = [], requiredWhen: RequiredWhen? = nil, shownWhen: ShownWhen? = nil, digitsOnly: Bool = false) -> FieldDef {
        FieldDef(key: key, label: PropertyLabels.label(key), type: type, required: required, maxLength: maxLength, min: min, max: max,
                 options: options, requiredWhen: requiredWhen, digitsOnly: digitsOnly, shownWhen: shownWhen)
    }
    static func disclosure(_ t: PropertyTypes?) -> [String] { t?.enum("disclosure", disclosureDefault) ?? disclosureDefault }
    private static func show(_ field: String, _ v: String...) -> ShownWhen { ShownWhen(field: field, anyOf: Set(v)) }

    static func basic() -> [FieldDef] { [f("title", .text, required: true, maxLength: 150), f("description", .textarea, maxLength: 5000)] }
    static let locationAddressKeys: Set<String> = ["locality", "city", "state", "pincode"]
    static func address() -> [FieldDef] {
        [f("addressLine", .text, required: true, maxLength: 250), f("locality", .text, maxLength: 120), f("city", .text, required: true, maxLength: 100),
         f("state", .text, required: true, maxLength: 100), f("pincode", .text, required: true, maxLength: 6)]
    }
    static func defaultUnit() -> [FieldDef] { [f("unitNumber", .text, required: true, maxLength: 30, digitsOnly: true)] }
    static func room(_ t: PropertyTypes?) -> [FieldDef] {
        let d = disclosure(t)
        return [f("roomNumber", .text, required: true, maxLength: 30), f("floorNumber", .integer, min: -5, max: 200),
                f("sharingType", .select, required: true, options: t?.enum("sharingTypes", ["SINGLE", "DOUBLE", "TRIPLE", "FOUR_SHARING", "CUSTOM"]) ?? ["SINGLE", "DOUBLE", "TRIPLE", "FOUR_SHARING", "CUSTOM"]),
                f("customSharing", .integer, min: 1, max: 20, requiredWhen: RequiredWhen(field: "sharingType", equals: "CUSTOM")),
                f("attachedBathroom", .disclosure, options: d), f("acAvailable", .disclosure, options: d),
                f("rentPerBed", .money, required: true, min: 0), f("securityDeposit", .money, min: 0)]
    }
    /// "Benefits for tenants": at most 10, each up to 100 characters.
    static let benefitsMax = 10
    static let benefitMax = 100

    static func pricing(_ t: PropertyTypes?) -> [FieldDef] {
        let d = disclosure(t)
        return [f("monthlyRent", .money, required: true, min: 0), f("securityDeposit", .money, min: 0),
                // No "advance rent": the security deposit is the advance (Dec 2026).
                f("lockInPeriodMonths", .integer, min: 0, max: 120),
                f("noticePeriodDays", .integer, min: 0, max: 365), f("rentNegotiable", .disclosure, options: d),
                f("lateFeePolicy", .textarea, maxLength: 500), f("rentIncreasePolicy", .textarea, maxLength: 500),
                f("agreementCharges", .money, min: 0),
                f("agreementChargesPaidBy", .select, options: ["LANDLORD", "TENANT", "SHARED", "NOT_DISCLOSED"],
                  requiredWhen: RequiredWhen(field: "agreementCharges", equals: "*"), shownWhen: ShownWhen(field: "agreementCharges")),
                f("refundPolicy", .textarea, maxLength: 5000), f("depositUsableAsRent", .boolean), f("otherTerms", .textarea, maxLength: 5000)]
    }
    static let flatPriceKeys: Set<String> = ["monthlyRent", "securityDeposit"]
    static func pricingFor(apartment: Bool, _ t: PropertyTypes?) -> [FieldDef] { apartment ? pricing(t).filter { !flatPriceKeys.contains($0.key) } : pricing(t) }
    static func flatPricing() -> [FieldDef] { [f("monthlyRent", .money, required: true, min: 0), f("securityDeposit", .money, required: true, min: 0)] }

    static func utilities(_ t: PropertyTypes?) -> [FieldDef] {
        let d = disclosure(t)
        return [
            f("separateElectricityMeter", .disclosure, options: d),
            f("meterNumber", .text, maxLength: 40, shownWhen: show("separateElectricityMeter", "YES")),
            f("meterPaymentType", .select, options: ["PREPAID", "POSTPAID", "NOT_DISCLOSED"], shownWhen: show("separateElectricityMeter", "YES")),
            f("electricityBillingType", .select, options: ["ACTUAL_BILL", "FIXED", "INCLUDED_IN_RENT", "NOT_APPLICABLE", "NOT_DISCLOSED"]),
            f("electricityRatePerUnit", .decimal, min: 0, max: 100, shownWhen: show("electricityBillingType", "ACTUAL_BILL", "FIXED")),
            f("separateWaterMeter", .disclosure, options: d),
            f("waterSupplyType", .select, options: ["MUNICIPAL", "BOREWELL", "TANKER", "MIXED", "NOT_APPLICABLE", "NOT_DISCLOSED"]),
            f("waterChargesType", .select, options: chargeBilling(t)),
            f("waterChargesAmount", .money, min: 0, requiredWhen: RequiredWhen(field: "waterChargesType", equals: "FIXED_MONTHLY", orEquals: ["ONE_TIME"]),
              shownWhen: show("waterChargesType", "FIXED_MONTHLY", "ONE_TIME", "USAGE_BASED")),
            f("waterAvailability", .text, maxLength: 2, min: 0, max: 24, digitsOnly: true),
            f("gasConnectionType", .select, options: ["PIPED", "CYLINDER", "NONE", "NOT_DISCLOSED"]),
            f("internetAvailable", .disclosure, options: d),
            f("internetCharges", .money, min: 0, shownWhen: show("internetAvailable", "YES")),
            f("powerBackup", .disclosure, options: d), f("generatorAvailable", .disclosure, options: d),
            f("sewageFacilities", .disclosure, options: d), f("wasteCollection", .disclosure, options: d),
            f("notes", .textarea, maxLength: 1000),
        ]
    }
    static func utilityExtras(_ v: [String: String]) -> [String: String] {
        var m: [String: String] = [:]
        if v["electricityBillingType"] == "INCLUDED_IN_RENT" { m["electricityIncludedInRent"] = "YES" }
        if v["waterChargesType"] == "INCLUDED_IN_RENT" { m["waterIncludedInRent"] = "YES" }
        return m
    }
    static func policies(_ t: PropertyTypes?, pg: Bool = false) -> [FieldDef] {
        let d = disclosure(t)
        var list = [
            f("guestsAllowed", .disclosure, options: d),
            f("overnightGuestsAllowed", .disclosure, options: d, shownWhen: ShownWhen(field: "guestsAllowed", noneOf: ["NO"])),
            f("maximumGuestStayDays", .integer, min: 1, max: 365, shownWhen: show("overnightGuestsAllowed", "YES")),
            f("guestRegistrationRequired", .disclosure, options: d),
            f("visitorTimingRestrictions", .text, maxLength: 255, shownWhen: show("guestRegistrationRequired", "YES")),
            f("landlordApprovalRequired", .disclosure, options: d),
            f("guestParkingAvailable", .disclosure, options: d),
            f("guestChargesApplicable", .disclosure, options: d),
            f("guestChargeAmount", .money, min: 0, requiredWhen: RequiredWhen(field: "guestChargesApplicable", equals: "YES"), shownWhen: show("guestChargesApplicable", "YES")),
            f("petsAllowed", .disclosure, options: d), f("smokingAllowed", .disclosure, options: d), f("partiesAllowed", .disclosure, options: d),
        ]
        if pg { list.append(f("cookingAllowed", .disclosure, options: d)) }
        list += [f("sublettingAllowed", .disclosure, options: d), f("loudMusicPolicy", .text, maxLength: 255)]
        return list
    }
    static let ruleTitleMax = 80, ruleDescriptionMax = 500, rulesMax = 30

    static func chargeKinds(_ t: PropertyTypes?) -> [String] { t?.enum("chargeKinds", ["MAINTENANCE", "ELECTRICITY", "WATER", "GAS", "PARKING", "INTERNET", "OTHER"]) ?? ["MAINTENANCE", "ELECTRICITY", "WATER", "GAS", "PARKING", "INTERNET", "OTHER"] }
    static func chargeBilling(_ t: PropertyTypes?) -> [String] { t?.enum("chargeBilling", ["INCLUDED_IN_RENT", "FIXED_MONTHLY", "USAGE_BASED", "ONE_TIME", "NOT_APPLICABLE", "NOT_DISCLOSED"]) ?? ["INCLUDED_IN_RENT", "FIXED_MONTHLY", "USAGE_BASED", "ONE_TIME", "NOT_APPLICABLE", "NOT_DISCLOSED"] }
    static func chargeFrequency(_ t: PropertyTypes?) -> [String] { t?.enum("chargeFrequency", ["MONTHLY", "QUARTERLY", "HALF_YEARLY", "YEARLY", "ONE_TIME"]) ?? ["MONTHLY", "QUARTERLY", "HALF_YEARLY", "YEARLY", "ONE_TIME"] }
    static let defaultImageCategories = ["FRONT_VIEW", "ENTRANCE", "LIVING_ROOM", "BEDROOM", "KITCHEN", "BATHROOM", "BALCONY", "PARKING", "BUILDING_EXTERIOR", "COMMON_AREA", "OTHER"]
    static func imageCategories(_ t: PropertyTypes?) -> [String] { t?.enum("imageCategories", defaultImageCategories) ?? defaultImageCategories }
    static let ownershipDocTypes = ["OWNERSHIP_PROOF", "SALE_DEED", "PROPERTY_TAX_RECEIPT"]
    static let defaultDocTypes = ["OWNERSHIP_PROOF", "SALE_DEED", "PROPERTY_TAX_RECEIPT", "ELECTRICITY_BILL", "BUILDING_PERMISSION", "RENTAL_AGREEMENT", "LANDLORD_IDENTITY", "OTHER"]
    static func documentTypes(_ t: PropertyTypes?) -> [String] {
        let all = t?.enum("documentTypes", defaultDocTypes) ?? defaultDocTypes
        return ownershipDocTypes.filter { all.contains($0) } + all.filter { !ownershipDocTypes.contains($0) }
    }
    static func isValidPincode(_ v: String) -> Bool { v.trimmed.range(of: "^[1-9][0-9]{5}$", options: .regularExpression) != nil }
    static let maxAccuracyMeters = 50.0
}

/// Labels for app-side field keys (server fields bring their own label).
enum PropertyLabels {
    private static let map: [String: String] = [
        "title": "Listing title", "description": "Description", "addressLine": "House / flat no., street", "locality": "Locality",
        "city": "City", "state": "State", "pincode": "PIN code", "unitNumber": "Flat number", "roomNumber": "Room number",
        "floorNumber": "Floor", "sharingType": "Sharing", "customSharing": "Beds in the room", "attachedBathroom": "Attached bathroom",
        "acAvailable": "AC", "rentPerBed": "Rent per bed (₹/month)", "securityDeposit": "Security deposit (₹)", "monthlyRent": "Monthly rent (₹)",
        "advanceRentMonths": "Advance rent (months)", "lockInPeriodMonths": "Lock-in period (months)", "noticePeriodDays": "Notice period (days)",
        "rentNegotiable": "Rent negotiable?", "lateFeePolicy": "Late fee policy", "rentIncreasePolicy": "Rent increase policy",
        "agreementCharges": "Agreement charges (₹)", "agreementChargesPaidBy": "Agreement charges paid by", "refundPolicy": "Deposit refund policy",
        "depositUsableAsRent": "Tenant may pay a month's rent from the deposit", "otherTerms": "Other terms",
        "separateElectricityMeter": "Separate electricity meter?", "meterNumber": "Meter number", "meterPaymentType": "Meter type",
        "electricityBillingType": "Electricity billing", "electricityRatePerUnit": "Rate per unit (₹)", "separateWaterMeter": "Separate water meter?",
        "waterSupplyType": "Water supply", "waterChargesType": "Water charges", "waterChargesAmount": "Water charges amount (₹)",
        "waterAvailability": "Water available (hours a day)", "gasConnectionType": "Gas connection", "internetAvailable": "Internet available?",
        "internetCharges": "Internet charges (₹)", "powerBackup": "Power backup?", "generatorAvailable": "Generator?", "sewageFacilities": "Sewage connection?",
        "wasteCollection": "Waste collection?", "notes": "Notes", "guestsAllowed": "Guests allowed?", "overnightGuestsAllowed": "Overnight guests allowed?",
        "maximumGuestStayDays": "Longest guest stay (days)", "guestRegistrationRequired": "Visitors must register?", "visitorTimingRestrictions": "Visiting hours",
        "landlordApprovalRequired": "Landlord approval for guests?", "guestParkingAvailable": "Guest parking?", "guestChargesApplicable": "Guest charges?",
        "guestChargeAmount": "Guest charge (₹)", "petsAllowed": "Pets allowed?", "smokingAllowed": "Smoking allowed?", "partiesAllowed": "Parties allowed?",
        "cookingAllowed": "Cooking allowed?", "sublettingAllowed": "Subletting allowed?", "loudMusicPolicy": "Loud music rule",
    ]
    static func label(_ key: String) -> String { map[key] ?? humanize(key.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression)) }
}

nonisolated enum Money {
    /// 12000 → "12,000" (Indian grouping).
    static func format(_ v: String) -> String {
        guard let d = Double(v.trimmingCharacters(in: .whitespacesAndNewlines)) else { return v }
        return format(d)
    }
    static func format(_ d: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_IN")
        f.maximumFractionDigits = d.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2
        return f.string(from: NSNumber(value: d)) ?? String(d)
    }
    static func rupees(_ v: String) -> String { "₹" + format(v) }
    static func plain(_ d: Double) -> String { d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d) }
}
