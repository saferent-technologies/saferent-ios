//
//  AddPropertyModel.swift
//  SafeRent
//
//  Add / edit property wizard state (Android AddPropertyViewModel): 10 steps, saved to the server
//  step by step (wizardStep), so web and app resume at the same place. Live listings are edited as a
//  change request; occupied flats / rooms are locked.
//

import Foundation
import Observation
import CoreLocation

struct FormEditor: Equatable { var id: String?; var version = 1; var values: [String: String] = [:]; var errors: [String: FieldError] = [:] }
struct FloorRow: Equatable { var floorNumber = "0", bedrooms = "", bathrooms = "", kitchens = "", livingRooms = "" }
struct FlatPanel: Equatable { var unitId: String?; var roomId: String?; var amenities: [String: String] = [:]; var custom: [String] = []; var saved = false }
struct PhotoTarget: Equatable { var category = "FRONT_VIEW"; var slot: Int? = nil; var unitId: String?; var roomId: String? }
struct VideoUploadState: Equatable, Identifiable { var id = UUID(); var unitId: String?; var roomId: String?; var failed = false; var done = false }

@Observable
final class AddPropertyModel {
    // Loading
    var loading = false
    var saving = false
    var drafts: [Property]?
    var step = WizardStep.category
    var editFromStep: Int?

    // Data
    var types: PropertyTypes?
    var selectedTypeKey: String?
    var listingType = "RENT"
    var property: Property?
    var revision: PropertyRevision?
    var locked = false

    // Forms
    var basic: [String: String] = [:]
    var address: [String: String] = [:]
    var latitude: Double?
    var longitude: Double?
    var accuracy: Double?
    var locating = false
    var locationNote: String?
    var askLocation = false
    var building: [String: String] = [:]
    var unitEditor: FormEditor?
    var roomEditor: FormEditor?
    var floors: [FloorRow] = []
    var floorsUnitId: String?
    var bedDraft: (roomId: String, number: String, rent: String)?
    var pricing: [String: String] = [:]
    var charges: [Charge] = []
    /// "Benefits for tenants" (free electricity units, free Wi-Fi …), max 10.
    var benefits: [String] = []
    var chargeErrors: [Int: ChargeError] = [:]
    var utilities: [String: String] = [:]
    var policies: [String: String] = [:]
    var rules: [(String, String)] = []
    var optionalLoadedFor: String?
    var amenityGroups: [AmenityGroup] = []
    var amenities: [String: String] = [:]
    var customAmenities: [String] = []
    var flatPanel: FlatPanel?

    // Media
    var photoTarget = PhotoTarget()
    var requiredShot: Set<RequiredPhoto> = []
    var uploading = 0
    var failedUploads = 0
    var videoUploads: [VideoUploadState] = []
    var missingVideoUnitIds: Set<String> = []
    var docType = "OWNERSHIP_PROOF"
    var documents: [PropertyDocument] = []
    var replacingDocId: String?
    var uploadingDocument = false
    var completeness: Completeness?

    // Ownership (step 10)
    var ownership = Ownership()
    var ownershipInfo: OwnershipInfo?
    var ownershipErrors: [String: String] = [:]
    var ownershipSaved = false
    var poaUploading = false

    // Submit
    var problems: [(String, Int)] = []
    var submitted = false
    var confirmSubmit = false
    var verifyOwnerSheet = false
    var ownerInReviewSheet = false
    var declaration: OwnershipDeclaration?
    var declareAgree = false
    var declaring = false
    var declarationOwnerOnly = false

    // Messages
    var fieldErrors: [String: FieldError] = [:]
    var banner: String?

    // MARK: Derived

    var type: PropertyTypeDef? { types?.type(selectedTypeKey ?? property?.propertyType) }
    var structure: PropertyStructure { type?.structure ?? property?.structure ?? .multiUnit }
    var busy: Bool { loading || saving }
    var isLiveEdit: Bool { property.map { isLiveListing($0.publicationStatus) } ?? false }
    var needsSubmit: Bool { property == nil || ["DRAFT", "REJECTED"].contains(property!.publicationStatus) || isLiveEdit }
    var isUnitPriced: Bool {
        let t = (type?.key ?? property?.propertyType ?? "").uppercased()
        let villa = (building["villaListing"] ?? property?.building["villaListing"] ?? "").uppercased()
        return ["APARTMENT", "INDEPENDENT_BUILDING", "COMMERCIAL_COMPLEX"].contains(t) || (t == "VILLA" && villa == "COMMUNITY")
    }
    var isRoomPriced: Bool { structure.usesRooms }
    var unitWord: String {
        if let l = type?.unitLabel.trimmed, !l.isEmpty { return l }
        if structure.usesRooms { return "Room" }
        switch (type?.key ?? property?.propertyType ?? "").uppercased() {
        case "APARTMENT": return "Flat"; case "INDEPENDENT_BUILDING": return "Portion"; case "COMMERCIAL_COMPLEX": return "Shop"; case "VILLA": return "Villa"
        default: return "Unit"
        }
    }
    private var needsFrontView: Bool { type?.isFlat == true || isUnitPriced || isRoomPriced }
    private var insideCategory: String { (type?.category ?? "").uppercased() == "COMMERCIAL" ? "OTHER" : PhotoRequirements.livingRoom }
    var requiredPhotos: [RequiredPhoto] { property.map { PhotoRequirements.required($0, frontView: needsFrontView, insideCategory: insideCategory) } ?? [] }
    var missingRequiredPhotos: [RequiredPhoto] {
        (property.map { PhotoRequirements.missing($0, frontView: needsFrontView, insideCategory: insideCategory) } ?? []).filter { !requiredShot.contains($0) }
    }
    var unitFields: [FieldDef] {
        let f = type?.unitFields ?? []
        return UnitAvailability.formFields(f.isEmpty ? PropertyForms.defaultUnit() : f)
    }
    var roomFields: [FieldDef] { PropertyForms.room(types) }
    var pricingFields: [FieldDef] { PropertyForms.pricingFor(apartment: isUnitPriced || isRoomPriced, types) }
    var utilityFields: [FieldDef] { PropertyForms.utilities(types) }
    var policyFields: [FieldDef] { PropertyForms.policies(types, pg: structure.usesRooms) }
    var listingTypes: [String] { ListingTypes.rentalOnly(type?.listingTypes ?? []) }

    func stepTitle(_ s: Int) -> String {
        switch s {
        case WizardStep.category: return Str.step_category
        case WizardStep.basic: return Str.step_basic
        case WizardStep.location: return Str.step_location
        case WizardStep.building: return Str.step_building
        case WizardStep.units: return structure.usesRooms ? Str.step_rooms_beds : (isUnitPriced ? Str.step_flats : Str.step_units_only)
        case WizardStep.pricing: return isUnitPriced || isRoomPriced ? Str.apartment_common_charges : Str.step_pricing
        case WizardStep.optional: return Str.step_optional
        case WizardStep.photos: return Str.step_photos
        case WizardStep.documents: return Str.step_documents
        default: return Str.own_title
        }
    }

    // MARK: Open

    func open(_ req: AddPropertyRequest) async {
        loading = true
        if case .success(let t) = await PropertyRepository.shared.propertyTypes() { types = t }
        if let id = req.propertyId {
            await load(id, step: req.step)
        } else if case .success(let d) = await PropertyRepository.shared.drafts(), !d.isEmpty {
            drafts = d
        }
        loading = false
    }

    func continueDraft(_ id: String) async {
        drafts = nil
        loading = true
        await load(id, step: nil)
        loading = false
    }

    func startNew() { drafts = nil }

    private func load(_ id: String, step: Int?) async {
        switch await PropertyRepository.shared.property(id) {
        case .success(let p):
            apply(p, resume: true)
            if let s = step { self.step = s; editFromStep = s } else { self.step = min(max(p.wizardStep, WizardStep.basic), WizardStep.last) }
            if isLiveEdit, case .success(let d) = await ManageRepository.shared.detail(id) {
                revision = d.pendingRevision
                locked = d.pendingRevision?.inReview == true
            }
            await onEnterStep()
        case .failure(let e):
            banner = e.shown
        }
    }

    private func apply(_ p: Property, resume: Bool) {
        property = p
        selectedTypeKey = p.propertyType
        listingType = ListingTypes.safe(p.listingType)
        if resume {
            basic = ["title": p.title, "description": p.description]
            address = ["addressLine": p.addressLine, "locality": p.locality, "city": p.city, "state": p.state, "pincode": p.pincode]
            latitude = p.latitude; longitude = p.longitude
            building = p.building
            pricing = p.pricing
            charges = p.charges
            benefits = p.benefits
            amenities = Dictionary(p.amenities.filter { !$0.0.isEmpty }.map { ($0.0, $0.1.isEmpty ? "YES" : $0.1) }, uniquingKeysWith: { a, _ in a })
        }
    }

    func reload() async {
        guard let id = property?.id else { return }
        if case .success(let p) = await PropertyRepository.shared.property(id) { property = p }
    }

    // MARK: Navigation

    func back() -> Bool {
        if let from = editFromStep, step <= from { return true }
        if step <= WizardStep.category || (property != nil && step <= WizardStep.basic && editFromStep != nil) { return true }
        step -= 1
        fieldErrors = [:]; banner = nil
        Task { await onEnterStep() }
        return false
    }

    func goTo(_ s: Int) async {
        guard !busy else { return }
        if !locked, let p = property { if !(await applyPatch(PropertyRepository.Patch(version: p.version, wizardStep: s))) { return } }
        step = s
        fieldErrors = [:]
        problems = []
        await onEnterStep()
    }

    func onEnterStep() async {
        guard let id = property?.id else { return }
        switch step {
        case WizardStep.optional:
            if amenityGroups.isEmpty, case .success(let g) = await PropertyRepository.shared.amenities() { amenityGroups = g }
            if optionalLoadedFor != id {
                if case .success(let u) = await PropertyRepository.shared.utilities(id) { utilities = u.merging(utilities) { $1 } }
                if case .success(let p) = await PropertyRepository.shared.policies(id) {
                    policies = p.values.merging(policies) { $1 }
                    if rules.isEmpty { rules = p.rules }
                }
                optionalLoadedFor = id
            }
        case WizardStep.documents:
            if case .success(let d) = await PropertyRepository.shared.documents(id) { documents = d }
            if isLiveEdit, case .success(let c) = await PropertyRepository.shared.completeness(id) { completeness = c }
        case WizardStep.ownership:
            if case .success(let info) = await OwnerRepository.shared.ownership(id) {
                ownershipInfo = info
                if let o = info.ownership { ownership = o; ownershipSaved = true }
            }
        default: break
        }
    }

    /// Next: validate + save the current step, then move on.
    func next() async {
        guard !busy else { return }
        if locked { if step < WizardStep.last { step += 1; await onEnterStep() }; return }
        let nextStep = min(step + 1, WizardStep.last)
        fieldErrors = [:]; banner = nil
        var ok = false
        switch step {
        case WizardStep.category: ok = await saveCategory(nextStep)
        case WizardStep.basic:
            ok = validate(PropertyForms.basic(), basic)
            if ok, let p = property {
                ok = await applyPatch(.init(version: p.version, wizardStep: nextStep, title: basic["title"] ?? "", description: basic["description"] ?? "", listingType: listingType))
            }
        case WizardStep.location: ok = await saveLocation(nextStep)
        case WizardStep.building:
            let fields = type?.buildingFields ?? []
            if let (k, e) = BuildingLimits.unitsError(building, property?.units.count ?? 0) { fieldErrors = [k: e]; ok = false }
            else if validate(fields, building), let p = property {
                ok = await applyPatch(.init(version: p.version, wizardStep: nextStep, building: (fields, FormVisibility.clean(fields, building))))
            }
        case WizardStep.units:
            let count = structure.usesRooms ? (property?.rooms.count ?? 0) : (property?.units.count ?? 0)
            if count == 0 { banner = Str.add_property_error_unit_required }
            else if let p = property { ok = await applyPatch(.init(version: p.version, wizardStep: nextStep)) }
        case WizardStep.pricing: ok = await savePricing(nextStep)
        case WizardStep.optional: ok = await saveOptional(nextStep)
        case WizardStep.photos:
            if uploading > 0 { banner = Str.add_property_error_wait_uploads }
            else if (property?.images.count ?? 0) == 0 { banner = Str.add_property_error_photo_required }
            else if !missingRequiredPhotos.isEmpty { banner = Str.add_property_error_bedroom_photos }
            else if let p = property { ok = await applyPatch(.init(version: p.version, wizardStep: nextStep)) }
        case WizardStep.documents:
            if let p = property { ok = await applyPatch(.init(version: p.version, wizardStep: nextStep)) }
        default: break
        }
        if ok { step = nextStep; await onEnterStep() }
    }

    private func validate(_ fields: [FieldDef], _ values: [String: String]) -> Bool {
        let e = FieldValidator.validate(fields, values)
        fieldErrors = e
        return e.isEmpty
    }

    private func saveCategory(_ next: Int) async -> Bool {
        guard let key = selectedTypeKey else { return false }
        if let p = property { return await applyPatch(.init(version: p.version, wizardStep: next, listingType: listingType)) }
        saving = true
        // New property: no live plan for this type and no free property left → "Plan needed" sheet first.
        guard await planCovers(key) else { saving = false; return false }
        let r = await PropertyRepository.shared.create(typeKey: key, listingType: listingType, title: basic["title"])
        saving = false
        switch r {
        case .success(let p):
            apply(p, resume: false)
            return await applyPatch(.init(version: p.version, wizardStep: next))
        case .failure(let e):
            showError(e); return false
        }
    }

    /// Billing check before the form (Android AddPropertyViewModel.planCovers). Any failure → let it
    /// through (the server answers 402 TYPE_NOT_COVERED / FREE_USED_UP while enforcement is on).
    private func planCovers(_ typeKey: String) async -> Bool {
        guard case .success(let me) = await BillingRepository.shared.me(), me.enforcement else { return true }
        if ["AVAILABLE", "RESET"].contains(me.free?.status ?? "") { return true }
        let plans = (try? await BillingRepository.shared.plans().get()) ?? []
        let group = BillingGroups.groupOf(typeKey: typeKey, category: types?.type(typeKey)?.category, plans: plans)
        if me.covered(group: group, typeKey: typeKey) { return true }
        BillingRouter.shared.show(PlanRequiredInfo(message: "", feature: nil, suggestedPlan: nil, reason: "PLAN_NEEDED", group: group,
                                                   groupLabel: plans.first { $0.family == group }?.groupLabel.nilIfEmpty,
                                                   typeLabel: types?.type(typeKey)?.label.nilIfEmpty))
        return false
    }

    private func saveLocation(_ next: Int) async -> Bool {
        guard validate(PropertyForms.address(), address) else { return false }
        if !PropertyForms.isValidPincode(address["pincode"] ?? "") { fieldErrors = ["pincode": .required]; banner = Str.add_property_error_pin; return false }
        guard let p = property else { return false }
        return await applyPatch(.init(version: p.version, wizardStep: next, addressLine: address["addressLine"] ?? "", locality: address["locality"] ?? "",
                                      city: address["city"] ?? "", state: address["state"] ?? "", pincode: address["pincode"] ?? "",
                                      latitude: latitude, longitude: longitude))
    }

    private func savePricing(_ next: Int) async -> Bool {
        guard let id = property?.id else { return false }
        let fields = pricingFields
        chargeErrors = ChargeRules.validate(charges)
        guard validate(fields, pricing), chargeErrors.isEmpty else { return false }
        guard await mutate({ await PropertyRepository.shared.savePricing(id, fields: fields, values: FormVisibility.clean(fields, self.pricing), charges: self.charges,
                                                                            // Sent when there are benefits, or to clear ones saved before.
                                                                            benefits: (!self.benefits.isEmpty || self.property?.benefits.isEmpty == false) ? self.benefits : nil) }) else { return false }
        guard let p = property else { return false }
        return await applyPatch(.init(version: p.version, wizardStep: next))
    }

    private func saveOptional(_ next: Int) async -> Bool {
        guard let id = property?.id else { return false }
        let uf = utilityFields, pf = policyFields
        let u = FormVisibility.clean(uf, utilities).filter { !$0.value.trimmed.isEmpty }
        let po = FormVisibility.clean(pf, policies).filter { !$0.value.trimmed.isEmpty }
        guard validate(uf + pf, u.merging(po) { $1 }) else { return false }
        if !u.isEmpty, !(await mutate({ await PropertyRepository.shared.saveUtilities(id, fields: uf, values: u) })) { return false }
        let r = Array(rules.map { ($0.0.trimmed, $0.1.trimmed) }.filter { $0.0.count >= 2 }.prefix(PropertyForms.rulesMax))
        if !po.isEmpty || !r.isEmpty, !(await mutate({ await PropertyRepository.shared.savePolicies(id, fields: pf, values: po, rules: r) })) { return false }
        if !amenities.isEmpty || !customAmenities.isEmpty, !(await mutate({ await PropertyRepository.shared.saveAmenities(id, items: self.amenities, custom: self.customAmenities) })) { return false }
        guard let p = property else { return false }
        return await applyPatch(.init(version: p.version, wizardStep: next))
    }

    func skip() async {
        guard let p = property, step == WizardStep.optional else { return }
        if await applyPatch(.init(version: p.version, wizardStep: step + 1)) { step += 1; await onEnterStep() }
    }

    @discardableResult
    private func applyPatch(_ patch: PropertyRepository.Patch) async -> Bool {
        guard let id = property?.id else { return false }
        saving = true
        let r = await PropertyRepository.shared.patch(id, patch)
        saving = false
        switch r {
        case .success(let p):
            property = p
            if isLiveEdit { await reload() }
            return true
        case .failure(let e):
            showError(e); return false
        }
    }

    /// A call that only needs to succeed; the property is reloaded after.
    private func mutate(_ call: () async -> Result<String, AppError>) async -> Bool {
        saving = true
        let r = await call()
        saving = false
        switch r {
        case .success: await reload(); return true
        case .failure(let e): showError(e); return false
        }
    }

    private func showError(_ e: AppError) {
        switch e {
        case .fieldIssues(let m, let issues):
            var fe: [String: FieldError] = [:]
            for (k, v) in issues { fe[String(k.split(separator: ".").last ?? Substring(k))] = .server(v) }
            fieldErrors = fe
            banner = m
        case .conflict(let m, let version):
            if version { Task { await reload() }; banner = Str.add_property_error_conflict } else { banner = m }
        case .invalidState(let m, _, let code):
            if code == "VIDEO_REQUIRED" {
                banner = F(Str.video_required_banner, missingVideoUnitIds.isEmpty ? unitWord : missingVideoUnitIds.joined(separator: ", "))
            } else {
                if m.range(of: "being verified", options: .caseInsensitive) != nil { locked = true }
                banner = m
            }
        case .accountBlocked: break
        case .server(_, _, _, let m, _): banner = m
        default: banner = e.shown ?? Str.add_property_error_generic
        }
    }

    // MARK: Location

    func useMyLocation() async {
        let loc = LocationHelper.shared
        if !loc.isAllowed {
            if loc.needsAsk { askLocation = true } else { locationNote = Str.add_property_location_needed }
            return
        }
        locating = true
        locationNote = nil
        guard let fix = await loc.fix(accuracy: kCLLocationAccuracyBest) else { locating = false; locationNote = Str.add_property_no_fix; return }
        latitude = fix.coordinate.latitude
        longitude = fix.coordinate.longitude
        accuracy = fix.horizontalAccuracy
        let low = fix.horizontalAccuracy > PropertyForms.maxAccuracyMeters
        switch await loc.place(for: fix) {
        case .success(let g):
            address["locality"] = g.locality
            address["city"] = g.city
            address["state"] = OwnerRules.stateOf(g.state) ?? g.state
            address["pincode"] = g.postalCode.filter(\.isNumber)
            if (address["addressLine"] ?? "").trimmed.isEmpty, !g.street.isEmpty { address["addressLine"] = g.street }
            locationNote = low ? Str.add_property_low_accuracy : nil
        case .failure:
            locationNote = low ? Str.add_property_low_accuracy : Str.add_property_lookup_unavailable
        }
        locating = false
    }

    // MARK: Units

    func newUnit() {
        guard BuildingLimits.canAddUnit(building, property?.units.count ?? 0) || structure.usesRooms else { banner = Str.add_property_error_units_limit; return }
        if structure.usesRooms { roomEditor = FormEditor() }
        else { unitEditor = FormEditor(values: UnitAvailability.prefill([:])) }
    }

    func editUnit(_ u: PropertyUnit) {
        if u.isOccupied { banner = Str.add_property_error_occupied; return }
        unitEditor = FormEditor(id: u.id, version: u.version, values: UnitAvailability.prefill(u.values))
    }

    func editRoom(_ r: PropertyRoom) {
        if r.isFullyOccupied { banner = Str.add_property_error_occupied; return }
        roomEditor = FormEditor(id: r.id, version: r.version, values: r.values)
    }

    func saveUnit() async {
        guard var ed = unitEditor, let id = property?.id else { return }
        var fields = unitFields
        if isUnitPriced { fields += PropertyForms.flatPricing() }
        var errors = FieldValidator.validate(fields, ed.values)
        for (k, m) in UnitAvailability.validate(ed.values) { errors[k] = .server(m) }
        if !errors.isEmpty { ed.errors = errors; unitEditor = ed; return }
        var values = FormVisibility.clean(unitFields, ed.values).filter { !isUnitPriced || !PropertyForms.flatPriceKeys.contains($0.key) }
        for (k, v) in UnitAvailability.body(ed.values, isNew: ed.id == nil) { values[k] = v }
        let sendFields = fields + UnitAvailability.sentFields
        let price = isUnitPriced ? ApartmentRules.flatPricingBody(ed.values) : [:]
        let ok = await mutate {
            if let uid = ed.id { return await PropertyRepository.shared.updateUnit(id, unitId: uid, version: ed.version, fields: sendFields, values: values, pricing: price) }
            return await PropertyRepository.shared.addUnit(id, fields: sendFields, values: values, pricing: price)
        }
        if ok { unitEditor = nil }
    }

    func saveRoom() async {
        guard var ed = roomEditor, let id = property?.id else { return }
        let fields = roomFields
        let errors = FieldValidator.validate(fields, ed.values)
        if !errors.isEmpty { ed.errors = errors; roomEditor = ed; return }
        let values = FormVisibility.clean(fields, ed.values)
        let ok = await mutate {
            if let rid = ed.id { return await PropertyRepository.shared.updateRoom(id, roomId: rid, version: ed.version, fields: fields, values: values) }
            return await PropertyRepository.shared.addRoom(id, fields: fields, values: values)
        }
        if ok { roomEditor = nil }
    }

    func deleteUnit(_ u: PropertyUnit) async {
        guard let id = property?.id else { return }
        if u.isOccupied { banner = Str.add_property_error_occupied; return }
        _ = await mutate { await PropertyRepository.shared.deleteUnit(id, unitId: u.id) }
    }

    func saveBed() async {
        guard let d = bedDraft, let id = property?.id, !d.number.trimmed.isEmpty else { return }
        if await mutate({ await PropertyRepository.shared.addBed(id, roomId: d.roomId, bedNumber: d.number, rent: d.rent) }) { bedDraft = nil }
    }

    func editFloors(_ u: PropertyUnit) {
        floorsUnitId = u.id
        floors = [FloorRow(floorNumber: "0", bedrooms: u.values["bedrooms"] ?? "", bathrooms: u.values["bathrooms"] ?? "", kitchens: u.values["kitchens"] ?? "", livingRooms: u.values["livingRooms"] ?? "")]
    }

    func saveFloors() async {
        guard let id = property?.id, let uid = floorsUnitId else { return }
        let input = floors.map { PropertyRepository.FloorInput(floorNumber: Int($0.floorNumber) ?? 0, bedrooms: Int($0.bedrooms) ?? 0, bathrooms: Int($0.bathrooms) ?? 0, kitchens: Int($0.kitchens) ?? 0, livingRooms: Int($0.livingRooms) ?? 0) }
        if await mutate({ await PropertyRepository.shared.saveFloors(id, unitId: uid, floors: input) }) { floorsUnitId = nil; floors = [] }
    }

    // Flat / room panel (amenities)
    func openPanel(unitId: String?, roomId: String?) async {
        if amenityGroups.isEmpty, case .success(let g) = await PropertyRepository.shared.amenities() { amenityGroups = g }
        let current = unitId.flatMap { id in property?.units.first { $0.id == id }?.amenities } ?? roomId.flatMap { id in property?.rooms.first { $0.id == id }?.amenities } ?? [:]
        let known = Set(amenityGroups.flatMap { $0.items.map(\.key) })
        flatPanel = FlatPanel(unitId: unitId, roomId: roomId, amenities: current.filter { known.contains($0.key) }, custom: current.keys.filter { !known.contains($0) }.sorted())
    }

    func addBenefit(_ text: String) {
        let b = String(text.trimmed.prefix(PropertyForms.benefitMax))
        guard !b.isEmpty, benefits.count < PropertyForms.benefitsMax, !benefits.contains(where: { $0.caseInsensitiveCompare(b) == .orderedSame }) else { return }
        benefits.append(b)
    }

    /// Flat / room: drop an amenity saved earlier (e.g. "Lift", now a building amenity).
    func removePanelAmenity(_ key: String) {
        flatPanel?.amenities[key] = nil
        flatPanel?.saved = false
    }

    func cyclePanel(_ key: String) {
        guard var p = flatPanel else { return }
        p.amenities[key] = FlatAmenityCycle.next(p.amenities[key])
        p.saved = false
        flatPanel = p
    }

    func savePanel() async {
        guard let p = flatPanel, let id = property?.id else { return }
        if await mutate({ await PropertyRepository.shared.saveAmenities(id, items: p.amenities, custom: p.custom, unitId: p.unitId, roomId: p.roomId) }) {
            flatPanel?.saved = true
        }
    }

    // MARK: Photos / videos / documents

    func selectRequired(_ r: RequiredPhoto) {
        photoTarget = PhotoTarget(category: r.category, slot: r.slot, unitId: r.unitId, roomId: r.roomId)
    }

    func uploadPhoto(_ jpeg: Data) async {
        guard let id = property?.id else { return }
        if (property?.images.count ?? 0) + uploading >= 40 { banner = Str.add_property_error_max_photos; return }
        let t = photoTarget
        let key = requiredPhotos.first { $0.category == t.category && $0.slot == (t.slot ?? 0) && $0.unitId == t.unitId && $0.roomId == t.roomId }
        if let key { requiredShot.insert(key) }
        uploading += 1
        let r = await PropertyRepository.shared.uploadImage(id, jpeg: jpeg, category: t.category, slot: t.slot, unitId: t.unitId, roomId: t.roomId)
        uploading -= 1
        switch r {
        case .success: await reload()
        case .failure(let e):
            if let key { requiredShot.remove(key) }
            failedUploads += 1
            banner = F(Str.add_property_upload_failed, humanize(t.category)) + (e.shown.map { "\n\($0)" } ?? "")
        }
        // Next missing required photo is ready to shoot.
        if let nextMissing = missingRequiredPhotos.first { selectRequired(nextMissing) }
    }

    func deleteImage(_ img: PropertyImage) async {
        guard let id = property?.id else { return }
        _ = await mutate { await PropertyRepository.shared.deleteImage(id, imageId: img.id) }
    }

    func setCover(_ img: PropertyImage) async {
        guard let id = property?.id else { return }
        _ = await mutate { await PropertyRepository.shared.setImageOrder(id, imageId: img.id, order: 0) }
    }

    func uploadVideo(_ url: URL, seconds: Int, unitId: String?, roomId: String?) async {
        guard let id = property?.id else { return }
        var up = VideoUploadState(unitId: unitId, roomId: roomId)
        videoUploads.append(up)
        let data = await VideoTools.mp4(url)
        guard let mp4 = data else { up.failed = true; replace(up); return }
        switch await PropertyRepository.shared.uploadVideo(id, mp4: mp4, durationSec: seconds, unitId: unitId, roomId: roomId) {
        case .success:
            up.done = true
            replace(up)
            if let u = unitId { missingVideoUnitIds.remove(u) }
            await reload()
        case .failure(let e):
            up.failed = true; replace(up); banner = e.shown ?? Str.video_failed_upload
        }
    }

    private func replace(_ u: VideoUploadState) { if let i = videoUploads.firstIndex(where: { $0.id == u.id }) { videoUploads[i] = u } }

    func deleteVideo(_ v: PropertyVideo) async {
        guard let id = property?.id else { return }
        _ = await mutate { await PropertyRepository.shared.deleteVideo(id, videoId: v.id) }
    }

    func uploadDocument(_ jpeg: Data) async {
        guard let id = property?.id else { return }
        uploadingDocument = true
        let r: Result<PropertyDocument, AppError>
        if let doc = replacingDocId { r = await PropertyRepository.shared.replaceDocument(doc, jpeg: jpeg) }
        else { r = await PropertyRepository.shared.uploadDocument(id, jpeg: jpeg, docType: docType) }
        uploadingDocument = false
        replacingDocId = nil
        switch r {
        case .success: if case .success(let d) = await PropertyRepository.shared.documents(id) { documents = d }
        case .failure(let e): showError(e)
        }
    }

    // MARK: Ownership

    func saveOwnership() async -> Bool {
        guard let id = property?.id else { return false }
        ownershipErrors = OwnershipRules.validate(ownership)
        guard ownershipErrors.isEmpty else { return false }
        saving = true
        let r = await OwnerRepository.shared.saveOwnership(id, ownership)
        saving = false
        switch r {
        case .success(let (m, o)):
            if let o { ownership = o }
            ownershipSaved = true
            banner = m.nilIfEmpty
            if case .success(let info) = await OwnerRepository.shared.ownership(id) { ownershipInfo = info }
            return true
        case .failure(let e):
            if case .fieldIssues(let m, let issues) = e { ownershipErrors = issues; banner = m } else { showError(e) }
            return false
        }
    }

    func uploadPoa(_ data: Data, mime: String) async {
        guard let id = property?.id else { return }
        poaUploading = true
        let r = await OwnerRepository.shared.uploadPropertyDocument(id, data: data, mime: mime, docType: "POWER_OF_ATTORNEY")
        poaUploading = false
        switch r {
        case .success: ownershipInfo?.powerOfAttorneyUploaded = true
        case .failure(let e): showError(e)
        }
    }

    // MARK: Submit

    /// Last step button: local checks, owner identity, declaration, then "Are you sure?".
    func askSubmit() async -> Bool {
        guard let p = property, !busy else { return false }
        if locked { banner = Str.changes_wizard_locked; return false }
        if !needsSubmit { return uploading == 0 }
        if uploading > 0 { banner = Str.add_property_error_wait_uploads; return false }
        if !missingRequiredPhotos.isEmpty { banner = Str.add_property_error_bedroom_photos; return false }
        if !isLiveEdit && (!ownershipSaved || ownershipInfo?.ownership == nil) { banner = Str.own_save_first; return false }
        if OwnershipRules.needsPoa(ownership, uploaded: ownershipInfo?.powerOfAttorneyUploaded ?? false) { banner = Str.own_poa_title; return false }
        await reload()
        if let fresh = property, fresh.videosFromServer, isUnitPriced {
            let withVideo = Set(fresh.videos.compactMap(\.unitId)).union(videoUploads.filter { !$0.failed }.compactMap(\.unitId))
            let missing = fresh.units.filter { !withVideo.contains($0.id) }
            if !missing.isEmpty {
                missingVideoUnitIds = Set(missing.map(\.id))
                banner = F(Str.video_required_banner, missing.map { $0.unitNumber.isEmpty ? $0.id : $0.unitNumber }.joined(separator: ", "))
                return false
            }
        }
        if let stage = await KycStage.current() {
            if stage != "APPROVED" && stage != "SUBMITTED" { verifyOwnerSheet = true; return false }
            if stage == "SUBMITTED" { ownerInReviewSheet = true; return false }
        }
        await confirmOrDeclare(p.id)
        return false
    }

    func confirmOrDeclare(_ id: String) async {
        if isLiveEdit { confirmSubmit = true; return }
        if let d = await OwnerRepository.shared.declaration(id), !d.current, !d.text.isEmpty {
            declaration = d; declareAgree = false; declarationOwnerOnly = false
        } else {
            confirmSubmit = true
        }
    }

    func declare() async {
        guard let id = property?.id, let d = declaration, declareAgree, !declaring else { return }
        declaring = true
        let r = await OwnerRepository.shared.declare(id, version: d.version)
        declaring = false
        switch r {
        case .success: declaration = nil; declareAgree = false; await submit()
        case .failure(let e):
            if e.httpCode == 403 { declarationOwnerOnly = true; declareAgree = false }
            if case .fieldIssues = e, let fresh = await OwnerRepository.shared.declaration(id) { declaration = fresh; declareAgree = false }
            banner = e.shown
        }
    }

    func submit() async {
        guard let id = property?.id, !busy else { return }
        saving = true
        problems = []
        banner = nil
        if isLiveEdit {
            let r = await ManageRepository.shared.submitChanges(id)
            saving = false
            switch r {
            case .success(let (_, rev)): revision = rev; submitted = true; locked = true
            case .failure(let e): handleSubmitError(e)
            }
            return
        }
        let r = await PropertyRepository.shared.submit(id)
        saving = false
        switch r {
        case .success(let p): property = p; submitted = true
        case .failure(let e): handleSubmitError(e)
        }
    }

    private func handleSubmitError(_ e: AppError) {
        if case .invalidState(let m, let list, let code) = e, code != "VIDEO_REQUIRED", !list.isEmpty {
            let needsDeclaration = list.contains { $0.range(of: "ownership declaration", options: .caseInsensitive) != nil }
            let rest = list.filter { $0.range(of: "ownership declaration", options: .caseInsensitive) == nil }
            problems = rest.map { ($0, SubmitProblems.stepFor($0, apartment: isUnitPriced || isRoomPriced)) }
            banner = rest.isEmpty ? nil : m
            if needsDeclaration, let id = property?.id { Task { if let d = await OwnerRepository.shared.declaration(id) { declaration = d } } }
        } else {
            showError(e)
        }
    }
}
