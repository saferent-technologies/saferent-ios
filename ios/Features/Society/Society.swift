//
//  Society.swift
//  SafeRent
//
//  Society / RWA details, parking slots and the lease's society approval (Android Society.kt,
//  SocietyRepositoryImpl, SocietyScreens). Contacts reach tenants only after they move in.
//

import SwiftUI

struct SocietyRule: Equatable { var title = "", description = "" }
struct CommonArea: Equatable { var name = "", timings = "", notes = "" }

struct SocietyForm: Equatable {
    var isSociety = false
    var associationName = "", registrationNumber = "", contactName = ""; var contactRole: String?
    var contactPhone = "", contactEmail = "", officeHours = ""
    var maintenanceAmount = ""; var maintenanceFrequency: String?; var maintenanceMonthly: Double?; var maintenancePaidBy: String?; var maintenancePayTo: String?
    var rules: [SocietyRule] = []
    var visitorPolicy = ""; var gateAccessMethods: [String] = []; var gateContactName = "", gateContactPhone = ""
    var clubhouseRules = ""; var commonAreas: [CommonArea] = []
    var moveRequiresPermission: Bool?; var moveNoticeDays: Int?; var moveAllowedTimings = "", moveChargeAmount = "", moveDepositAmount = ""; var moveLiftBooking: Bool?; var moveNotes = ""

    static func from(_ o: JSON?) -> SocietyForm? {
        guard let o else { return nil }
        return SocietyForm(isSociety: o.boolOrNil("isSociety") ?? true, associationName: o.text("associationName"), registrationNumber: o.text("registrationNumber"),
                           contactName: o.text("contactName"), contactRole: o.textOrNil("contactRole")?.uppercased(), contactPhone: o.text("contactPhone"), contactEmail: o.text("contactEmail"),
                           officeHours: o.text("officeHours"), maintenanceAmount: o.double("maintenanceAmount").map { Money.plain($0) } ?? "", maintenanceFrequency: o.textOrNil("maintenanceFrequency")?.uppercased(),
                           maintenanceMonthly: o.double("maintenanceMonthly"), maintenancePaidBy: o.textOrNil("maintenancePaidBy")?.uppercased(), maintenancePayTo: o.textOrNil("maintenancePayTo")?.uppercased(),
                           rules: o.arrayAt("rules").map { SocietyRule(title: $0.text("title"), description: $0.text("description")) },
                           visitorPolicy: o.text("visitorPolicy"), gateAccessMethods: o.strings("gateAccessMethods").map { $0.uppercased() },
                           gateContactName: o.text("gateContactName"), gateContactPhone: o.text("gateContactPhone"), clubhouseRules: o.text("clubhouseRules"),
                           commonAreas: o.arrayAt("commonAreas").map { CommonArea(name: $0.text("name"), timings: $0.text("timings"), notes: $0.text("notes")) },
                           moveRequiresPermission: o.boolOrNil("moveRequiresPermission"), moveNoticeDays: o.int("moveNoticeDays"), moveAllowedTimings: o.text("moveAllowedTimings"),
                           moveChargeAmount: o.double("moveChargeAmount").map { Money.plain($0) } ?? "", moveDepositAmount: o.double("moveDepositAmount").map { Money.plain($0) } ?? "",
                           moveLiftBooking: o.boolOrNil("moveLiftBooking"), moveNotes: o.text("moveNotes"))
    }

    var body: JSON {
        guard isSociety else { return JSON(any: ["isSociety": false]) }
        func s(_ v: String) -> Any { v.trimmed.isEmpty ? NSNull() : v.trimmed }
        func o<T>(_ v: T?) -> Any { v.map { $0 as Any } ?? NSNull() }
        let perm = moveRequiresPermission == true
        let tenantPays = maintenancePaidBy == "TENANT"
        return JSON(any: [
            "isSociety": true, "associationName": s(associationName), "registrationNumber": s(registrationNumber), "contactName": s(contactName), "contactRole": o(contactRole),
            "contactPhone": o(SafetyRules.phoneForApi(contactPhone)), "contactEmail": s(contactEmail), "officeHours": s(officeHours),
            "maintenanceAmount": o(Double(maintenanceAmount)), "maintenanceFrequency": maintenanceAmount.isEmpty ? NSNull() : o(maintenanceFrequency),
            "maintenancePaidBy": o(maintenancePaidBy), "maintenancePayTo": tenantPays ? o(maintenancePayTo) : NSNull(),
            "rules": rules.filter { !$0.title.trimmed.isEmpty }.map { ["title": $0.title.trimmed, "description": $0.description.trimmed] },
            "visitorPolicy": s(visitorPolicy), "gateAccessMethods": gateAccessMethods, "gateContactName": s(gateContactName), "gateContactPhone": o(SafetyRules.phoneForApi(gateContactPhone)),
            "clubhouseRules": s(clubhouseRules),
            "commonAreas": commonAreas.filter { !$0.name.trimmed.isEmpty }.map { ["name": $0.name.trimmed, "timings": s($0.timings), "notes": s($0.notes)] as [String: Any] },
            "moveRequiresPermission": o(moveRequiresPermission), "moveNoticeDays": perm ? o(moveNoticeDays) : NSNull(), "moveAllowedTimings": s(moveAllowedTimings),
            "moveChargeAmount": perm ? o(Double(moveChargeAmount)) : NSNull(), "moveDepositAmount": perm ? o(Double(moveDepositAmount)) : NSNull(),
            "moveLiftBooking": o(moveLiftBooking), "moveNotes": s(moveNotes),
        ])
    }
}

struct ParkingSlot: Equatable, Identifiable { var id = ""; var slotNumber = ""; var unitId: String?; var unitLabel: String?; var vehicleType = "CAR"; var covered = false; var notes = ""
    static func from(_ o: JSON) -> ParkingSlot? {
        let x = o.obj("slot") ?? o
        guard let id = x.textOrNil("id") else { return nil }
        return ParkingSlot(id: id, slotNumber: x.text("slotNumber"), unitId: x.textOrNil("unitId"), unitLabel: x.textOrNil("unitLabel"), vehicleType: x.textOrNil("vehicleType")?.uppercased() ?? "CAR", covered: x.bool("covered"), notes: x.text("notes"))
    }
}

enum SocietyRules {
    static let roles = ["SECRETARY", "PRESIDENT", "MANAGER", "FACILITY_MANAGER", "OTHER"]
    static let frequencies = ["MONTHLY", "QUARTERLY", "HALF_YEARLY", "YEARLY"]
    static let gates = ["MYGATE", "NOBROKERHOOD", "ADDA", "APNACOMPLEX", "ACCESS_CARD", "BIOMETRIC", "GUARD_REGISTER", "OTHER"]
    static let areaSuggestions = ["Gym", "Swimming pool", "Terrace", "Kids play area", "Clubhouse", "Party hall"]
    static func months(_ f: String?) -> Int? { ["MONTHLY": 1, "QUARTERLY": 3, "HALF_YEARLY": 6, "YEARLY": 12][f ?? ""] }
    static func monthly(_ amount: Double?, _ f: String?) -> Double? { guard let a = amount, let m = months(f) else { return nil }; return (a / Double(m) * 100).rounded() / 100 }
    static func emailOk(_ t: String) -> Bool { t.trimmed.isEmpty || t.trimmed.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil }
    static func roleLabel(_ r: String) -> String { ["SECRETARY": Str.soc_role_secretary, "PRESIDENT": Str.soc_role_president, "MANAGER": Str.soc_role_manager, "FACILITY_MANAGER": Str.soc_role_facility][r] ?? Str.soc_role_other }
    static func freqLabel(_ f: String) -> String { ["MONTHLY": Str.soc_freq_monthly, "QUARTERLY": Str.soc_freq_quarterly, "HALF_YEARLY": Str.soc_freq_half_yearly][f] ?? Str.soc_freq_yearly }
    static func gateLabel(_ g: String) -> String {
        ["MYGATE": Str.soc_gate_mygate, "NOBROKERHOOD": Str.soc_gate_nobrokerhood, "ADDA": Str.soc_gate_adda, "APNACOMPLEX": Str.soc_gate_apnacomplex,
         "ACCESS_CARD": Str.soc_gate_card, "BIOMETRIC": Str.soc_gate_biometric, "GUARD_REGISTER": Str.soc_gate_register][g] ?? Str.soc_gate_other
    }
    static func vehicleLabel(_ v: String) -> String { v == "BIKE" ? Str.soc_vehicle_bike : (v == "BOTH" ? Str.soc_vehicle_both : Str.soc_vehicle_car) }
    static func paidByLabel(_ p: String) -> String { p == "TENANT" ? Str.soc_paid_tenant : (p == "OWNER" ? Str.soc_paid_owner : Str.soc_paid_included) }

    static func validate(_ s: SocietyForm) -> [String: String] {
        var e: [String: String] = [:]
        guard s.isSociety else { return e }
        if s.associationName.trimmed.count > 150 || s.registrationNumber.trimmed.count > 60 { e["associationName"] = Str.soc_err_too_long }
        if !SafetyRules.phoneOk(s.contactPhone) { e["contactPhone"] = Str.safety_err_phone }
        if !s.contactPhone.isEmpty && s.contactName.trimmed.isEmpty { e["contactName"] = Str.soc_err_contact_name }
        if !emailOk(s.contactEmail) { e["contactEmail"] = Str.soc_err_email }
        if !s.maintenanceAmount.isEmpty && Double(s.maintenanceAmount) == nil { e["maintenanceAmount"] = Str.comp_err_amount }
        if !s.maintenanceAmount.isEmpty && s.maintenanceFrequency == nil { e["maintenanceFrequency"] = Str.soc_err_frequency }
        if s.maintenancePaidBy == "TENANT" && s.maintenancePayTo == nil { e["maintenancePayTo"] = Str.soc_err_pay_to }
        for (i, r) in s.rules.enumerated() where !(r.title.isEmpty && r.description.isEmpty) {
            if !(2...80).contains(r.title.trimmed.count) { e["rules.\(i)"] = Str.soc_err_rule_title }
            if r.description.trimmed.count > 500 { e["rules.\(i)"] = Str.soc_err_too_long }
        }
        if s.visitorPolicy.trimmed.count > 1000 { e["visitorPolicy"] = Str.soc_err_too_long }
        if s.clubhouseRules.trimmed.count > 1000 { e["clubhouseRules"] = Str.soc_err_too_long }
        if !SafetyRules.phoneOk(s.gateContactPhone) { e["gateContactPhone"] = Str.safety_err_phone }
        if !s.gateContactPhone.isEmpty && s.gateContactName.trimmed.isEmpty { e["gateContactName"] = Str.soc_err_gate_name }
        for (i, a) in s.commonAreas.enumerated() where a.name.trimmed.isEmpty && (!a.timings.isEmpty || !a.notes.isEmpty) { e["commonAreas.\(i)"] = Str.soc_err_area_name }
        if s.moveRequiresPermission == true {
            if !s.moveChargeAmount.isEmpty && Double(s.moveChargeAmount) == nil { e["moveChargeAmount"] = Str.comp_err_amount }
            if !s.moveDepositAmount.isEmpty && Double(s.moveDepositAmount) == nil { e["moveDepositAmount"] = Str.comp_err_amount }
            if let d = s.moveNoticeDays, !(0...90).contains(d) { e["moveNoticeDays"] = Str.soc_err_notice }
        }
        return e
    }
}

final class SocietyRepository {
    static let shared = SocietyRepository()
    private let api = APIClient.shared
    typealias Data_ = (society: SocietyForm?, slots: [ParkingSlot], rulesDoc: (id: String, shared: Bool)?)
    private func parse(_ o: JSON) -> Data_ {
        let rd = o.obj("rulesDocument").flatMap { r in r.textOrNil("documentId").map { (id: $0, shared: r.bool("sharedWithTenant")) } }
        return (SocietyForm.from(o.obj("society")), o.arrayAt("parkingSlots").compactMap { ParkingSlot.from($0) }, rd)
    }
    func load(_ pid: String) async -> Result<Data_, AppError> { Repo.call(await api.send("GET society", "GET", "api/v1/properties/\(pid)/society", noCache: true)) { self.parse($0.data) } }
    func save(_ pid: String, _ s: SocietyForm) async -> Result<(String, Data_), AppError> {
        Repo.call(await api.send("PUT society", "PUT", "api/v1/properties/\(pid)/society", body: s.body)) { ($0.message, self.parse($0.data)) }
    }
    private func slotBody(_ s: ParkingSlot) -> JSON {
        JSON(any: ["slotNumber": s.slotNumber.trimmed, "unitId": s.unitId as Any? ?? NSNull(), "vehicleType": s.vehicleType, "covered": s.covered, "notes": s.notes.trimmed.isEmpty ? NSNull() : s.notes.trimmed])
    }
    func saveSlot(_ pid: String, _ s: ParkingSlot) async -> Result<String, AppError> {
        s.id.isEmpty ? Repo.done(await api.send("POST parking slot", "POST", "api/v1/properties/\(pid)/parking-slots", body: slotBody(s)))
                     : Repo.done(await api.send("PATCH parking slot", "PATCH", "api/v1/properties/\(pid)/parking-slots/\(s.id)", body: slotBody(s)))
    }
    func deleteSlot(_ pid: String, _ id: String) async -> Result<String, AppError> { Repo.done(await api.send("DELETE parking slot", "DELETE", "api/v1/properties/\(pid)/parking-slots/\(id)")) }
    func shareRules(_ docId: String, _ shared: Bool) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH document share", "PATCH", "api/v1/documents/\(docId)", body: JSON(any: ["sharedWithTenant": shared])))
    }
    func lease(_ id: String) async -> Result<JSON, AppError> { Repo.call(await api.send("GET lease society", "GET", "api/v1/leases/\(id)/society", noCache: true)) { $0.data } }
    func saveApproval(_ id: String, status: String, date: String?, note: String) async -> Result<String, AppError> {
        let dated = status == "APPROVED" || status == "REJECTED"
        return Repo.done(await api.send("PUT society approval", "PUT", "api/v1/leases/\(id)/society-approval",
                                        body: JSON(any: ["status": status, "date": dated ? (date as Any? ?? NSNull()) : NSNull(), "note": note.trimmed.isEmpty ? NSNull() : note.trimmed])))
    }
}

// MARK: - Owner screen

struct SocietyView: View {
    let propertyId: String
    @State private var tab = 0
    @State private var form = SocietyForm()
    @State private var slots: [ParkingSlot] = []
    @State private var rulesDoc: (id: String, shared: Bool)?
    @State private var units: [PropertyUnit] = []
    @State private var errors: [String: String] = [:]
    @State private var editing: ParkingSlot?
    @State private var deleting: ParkingSlot?
    @State private var snack: String?

    var body: some View {
        Form {
            Picker("", selection: $tab) { Text(Str.soc_tab_details).tag(0); Text(F(Str.soc_tab_parking, slots.count)).tag(1) }.pickerStyle(.segmented)
            if tab == 0 { details } else { parking }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.soc_title)
        .toolbar { if tab == 0 { ToolbarItem(placement: .confirmationAction) { Button(Str.soc_save) { Task { await save() } } } } }
        .task { await load() }
        .snackbar($snack)
        .sheet(item: $editing) { s in SlotEditor(slot: s, units: units) { saved in Task { await saveSlot(saved) } } }
        .confirmationDialog(F(Str.soc_slot_delete_title, deleting?.slotNumber ?? ""), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(Str.delete, role: .destructive) { if let d = deleting { Task { await remove(d) } } }
        }
    }

    private func err(_ k: String) -> some View { Group { if let e = errors[k] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) } } }

    @ViewBuilder private var details: some View {
        Section {
            Toggle(Str.soc_is_society, isOn: $form.isSociety)
            Text(Str.soc_is_society_note).font(.inter(11)).foregroundStyle(AppColors.body)
        }
        if form.isSociety {
            Section(Str.soc_association) {
                TextField(Str.soc_name_hint, text: $form.associationName); err("associationName")
                TextField(Str.soc_reg_no, text: $form.registrationNumber)
                TextField(Str.soc_contact_name, text: $form.contactName); err("contactName")
                Picker(Str.soc_contact_name, selection: Binding(get: { form.contactRole ?? "" }, set: { form.contactRole = $0.isEmpty ? nil : $0 })) {
                    Text(Str.safety_not_set).tag(""); ForEach(SocietyRules.roles, id: \.self) { Text(SocietyRules.roleLabel($0)).tag($0) }
                }
                TextField(Str.soc_contact_phone, text: $form.contactPhone).keyboardType(.phonePad); err("contactPhone")
                TextField(Str.soc_contact_email, text: $form.contactEmail).keyboardType(.emailAddress).textInputAutocapitalization(.never); err("contactEmail")
                TextField(Str.soc_office_hours_hint, text: $form.officeHours)
            }
            Section(Str.soc_maintenance) {
                TextField(Str.soc_maint_amount, text: $form.maintenanceAmount.money()).keyboardType(.decimalPad); err("maintenanceAmount")
                Picker(Str.soc_maintenance, selection: Binding(get: { form.maintenanceFrequency ?? "" }, set: { form.maintenanceFrequency = $0.isEmpty ? nil : $0 })) {
                    Text(Str.safety_not_set).tag(""); ForEach(SocietyRules.frequencies, id: \.self) { Text(SocietyRules.freqLabel($0)).tag($0) }
                }
                err("maintenanceFrequency")
                if let m = SocietyRules.monthly(Double(form.maintenanceAmount), form.maintenanceFrequency), form.maintenanceFrequency != "MONTHLY" { Text(F(Str.soc_per_month, Money.rupees(Money.plain(m)))).font(.inter(12)).foregroundStyle(AppColors.body) }
                Picker(Str.soc_who_pays, selection: Binding(get: { form.maintenancePaidBy ?? "" }, set: { form.maintenancePaidBy = $0.isEmpty ? nil : $0 })) {
                    Text(Str.safety_not_set).tag(""); ForEach(["INCLUDED_IN_RENT", "TENANT", "OWNER"], id: \.self) { Text(SocietyRules.paidByLabel($0)).tag($0) }
                }
                if form.maintenancePaidBy == "TENANT" {
                    Picker(Str.soc_pays_to, selection: Binding(get: { form.maintenancePayTo ?? "" }, set: { form.maintenancePayTo = $0.isEmpty ? nil : $0 })) {
                        Text(Str.safety_not_set).tag(""); Text(Str.soc_pay_society).tag("SOCIETY"); Text(Str.soc_pay_owner).tag("OWNER")
                    }
                    err("maintenancePayTo")
                }
            }
            Section(Str.soc_rules) {
                ForEach(form.rules.indices, id: \.self) { i in
                    VStack(alignment: .leading) {
                        HStack { TextField(Str.soc_rule_title, text: $form.rules[i].title); Button(role: .destructive) { form.rules.remove(at: i) } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.borderless) }
                        TextField(Str.soc_rule_desc, text: $form.rules[i].description, axis: .vertical).font(.inter(13))
                        err("rules.\(i)")
                    }
                }
                if form.rules.count < 30 { Button(Str.soc_add_rule) { form.rules.append(SocietyRule()) } }
                HStack {
                    Text(rulesDoc == nil ? Str.soc_rules_pdf : Str.soc_rules_pdf_uploaded).font(.inter(13))
                    Spacer()
                    DocumentUploadButton(propertyId: propertyId, docType: "SOCIETY_RULES", title: Str.soc_upload_pdf) { r in switch r { case .success: Task { await load() }; case .failure(let e): snack = e.shown } }
                }
                if let d = rulesDoc {
                    Toggle(Str.soc_share_rules, isOn: Binding(get: { d.shared }, set: { v in
                        rulesDoc = (d.id, v)
                        Task { if case .failure(let e) = await SocietyRepository.shared.shareRules(d.id, v) { rulesDoc = d; snack = e.shown } }
                    }))
                }
            }
            Section(Str.soc_visitors) {
                TextField(Str.soc_visitor_policy_hint, text: $form.visitorPolicy, axis: .vertical); err("visitorPolicy")
                ForEach(SocietyRules.gates, id: \.self) { g in
                    Toggle(SocietyRules.gateLabel(g), isOn: Binding(get: { form.gateAccessMethods.contains(g) }, set: { on in
                        if on { form.gateAccessMethods.append(g) } else { form.gateAccessMethods.removeAll { $0 == g } }
                    }))
                }
                TextField(Str.soc_gate_name_hint, text: $form.gateContactName); err("gateContactName")
                TextField(Str.soc_gate_phone, text: $form.gateContactPhone).keyboardType(.phonePad); err("gateContactPhone")
            }
            Section(Str.soc_amenities) {
                ForEach(form.commonAreas.indices, id: \.self) { i in
                    VStack(alignment: .leading) {
                        HStack { TextField(Str.soc_area_name, text: $form.commonAreas[i].name); Button(role: .destructive) { form.commonAreas.remove(at: i) } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.borderless) }
                        TextField(Str.soc_area_timings_hint, text: $form.commonAreas[i].timings).font(.inter(13))
                        TextField(Str.soc_area_notes, text: $form.commonAreas[i].notes).font(.inter(13))
                        err("commonAreas.\(i)")
                    }
                }
                if form.commonAreas.count < 15 {
                    Menu(Str.soc_add_area) {
                        ForEach(SocietyRules.areaSuggestions.filter { s in !form.commonAreas.contains { $0.name == s } }, id: \.self) { s in Button(s) { form.commonAreas.append(CommonArea(name: s)) } }
                        Button(Str.soc_role_other) { form.commonAreas.append(CommonArea()) }
                    }
                }
                TextField(Str.soc_clubhouse_rules, text: $form.clubhouseRules, axis: .vertical); err("clubhouseRules")
            }
            Section(Str.soc_move) {
                Toggle(Str.soc_move_permission, isOn: Binding(get: { form.moveRequiresPermission ?? false }, set: { form.moveRequiresPermission = $0 }))
                if form.moveRequiresPermission == true {
                    Stepper("\(Str.soc_move_notice): \(Plural.soc_days(form.moveNoticeDays ?? 0))", value: Binding(get: { form.moveNoticeDays ?? 0 }, set: { form.moveNoticeDays = $0 }), in: 0...90)
                    TextField(Str.soc_move_charge, text: $form.moveChargeAmount.money()).keyboardType(.decimalPad); err("moveChargeAmount")
                    TextField(Str.soc_move_deposit, text: $form.moveDepositAmount.money()).keyboardType(.decimalPad); err("moveDepositAmount")
                }
                TextField(Str.soc_move_timings_hint, text: $form.moveAllowedTimings)
                Toggle(Str.soc_move_lift, isOn: Binding(get: { form.moveLiftBooking ?? false }, set: { form.moveLiftBooking = $0 }))
                TextField(Str.soc_move_notes, text: $form.moveNotes, axis: .vertical)
            }
        }
    }

    @ViewBuilder private var parking: some View {
        Section {
            if slots.isEmpty { Text(Str.soc_parking_empty).foregroundStyle(AppColors.body) }
            ForEach(slots) { s in
                Button { editing = s } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.slotNumber).font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                        Text([s.unitLabel ?? Str.soc_unallocated, SocietyRules.vehicleLabel(s.vehicleType), s.covered ? Str.soc_covered : Str.soc_open].joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                }
                .swipeActions { Button(Str.delete, role: .destructive) { deleting = s } }
            }
            Button(Str.soc_add_slot) { editing = ParkingSlot() }
        }
    }

    private func apply(_ d: SocietyRepository.Data_) { form = d.society ?? SocietyForm(); slots = d.slots; rulesDoc = d.rulesDoc }
    private func load() async {
        if case .success(let d) = await SocietyRepository.shared.load(propertyId) { apply(d) }
        if units.isEmpty, case .success(let p) = await PropertyRepository.shared.property(propertyId) { units = p.units }
    }
    private func save() async {
        errors = SocietyRules.validate(form)
        guard errors.isEmpty else { return }
        switch await SocietyRepository.shared.save(propertyId, form) { case .success(let r): snack = r.0.nilIfEmpty ?? Str.soc_saved; apply(r.1); case .failure(let e): snack = e.shown }
    }
    private func saveSlot(_ s: ParkingSlot) async {
        switch await SocietyRepository.shared.saveSlot(propertyId, s) { case .success(let m): snack = m.nilIfEmpty; editing = nil; await load(); case .failure(let e): snack = e.shown }
    }
    private func remove(_ s: ParkingSlot) async {
        deleting = nil
        switch await SocietyRepository.shared.deleteSlot(propertyId, s.id) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }
}

private struct SlotEditor: View {
    @State var slot: ParkingSlot
    let units: [PropertyUnit]
    let onSave: (ParkingSlot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField(Str.soc_slot_number_hint, text: Binding(get: { slot.slotNumber }, set: { slot.slotNumber = String($0.prefix(20)) }))
                if let error { Text(error).font(.inter(12)).foregroundStyle(AppColors.error) }
                Picker(Str.soc_slot_flat, selection: Binding(get: { slot.unitId ?? "" }, set: { slot.unitId = $0.isEmpty ? nil : $0 })) {
                    Text(Str.soc_not_allocated).tag("")
                    ForEach(units) { u in Text(u.unitNumber.isEmpty ? Str.soc_flat : u.unitNumber).tag(u.id) }
                }
                Picker(Str.soc_vehicle, selection: $slot.vehicleType) { ForEach(["CAR", "BIKE", "BOTH"], id: \.self) { Text(SocietyRules.vehicleLabel($0)).tag($0) } }.pickerStyle(.segmented)
                Toggle(Str.soc_covered, isOn: $slot.covered)
                TextField(Str.soc_slot_notes, text: $slot.notes)
            }
            .tint(AppColors.orange)
            .navigationTitle(slot.id.isEmpty ? Str.soc_add_slot : Str.soc_edit_slot)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.soc_save) {
                        guard !slot.slotNumber.trimmed.isEmpty else { error = Str.soc_err_slot; return }
                        onSave(slot)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Lease (tenant and landlord)

struct LeaseSocietyView: View {
    let leaseId: String
    @State private var data: JSON?
    @State private var status = ""
    @State private var date = ""
    @State private var note = ""
    @State private var error: String?
    @State private var snack: String?
    @State private var showAll = false
    private var isLandlord: Bool { Prefs.activeRole == UserRole.landlord.rawValue }

    var body: some View {
        Form {
            if let o = data {
                let s = SocietyForm.from(o.obj("society"))
                if let s, s.isSociety {
                    Section(s.associationName.isEmpty ? Str.soc_l_title : s.associationName) {
                        if !s.contactName.isEmpty { KeyValueRow(key: SocietyRules.roleLabel(s.contactRole ?? "OTHER"), value: s.contactName) }
                        if !s.contactPhone.isEmpty, let u = Links.call(s.contactPhone) { Link(s.contactPhone, destination: u) }
                        if !s.contactEmail.isEmpty, let u = URL(string: "mailto:\(s.contactEmail)") { Link(Str.soc_email, destination: u) }
                        if !s.officeHours.isEmpty { KeyValueRow(key: Str.soc_office_hours, value: s.officeHours) }
                        if let a = Double(s.maintenanceAmount), let f = s.maintenanceFrequency {
                            KeyValueRow(key: Str.soc_maintenance, value: "\(Money.rupees(Money.plain(a))) \(SocietyRules.freqLabel(f).lowercased())")
                            if let by = s.maintenancePaidBy { Text(SocietyRules.paidByLabel(by)).font(.inter(12)).foregroundStyle(AppColors.body) }
                        }
                    }
                    let mine = o.arrayAt("myParking").compactMap { ParkingSlot.from($0) }
                    if !mine.isEmpty {
                        Section(Str.soc_your_parking) { ForEach(mine) { p in Text("\(p.slotNumber) · \(SocietyRules.vehicleLabel(p.vehicleType)) · \(p.covered ? Str.soc_covered : Str.soc_open)") } }
                    }
                    if !s.rules.isEmpty {
                        Section(Str.soc_rules) {
                            ForEach(Array((showAll ? s.rules : Array(s.rules.prefix(3))).enumerated()), id: \.offset) { _, r in
                                VStack(alignment: .leading, spacing: 2) { Text(r.title).font(.inter(14, .medium)); if !r.description.isEmpty { Text(r.description).font(.inter(12)).foregroundStyle(AppColors.body) } }
                            }
                            if s.rules.count > 3 { Button(showAll ? Str.soc_l_less : F(Str.soc_l_see_all, s.rules.count)) { showAll.toggle() } }
                        }
                    }
                    if o.obj("rulesDocument") != nil { NavigationLink(Str.soc_rules_open) { SharedDocumentsView(leaseId: leaseId) } }
                    if !s.visitorPolicy.isEmpty || !s.gateAccessMethods.isEmpty || !s.gateContactPhone.isEmpty {
                        Section(Str.soc_visitors) {
                            if !s.visitorPolicy.isEmpty { Text(s.visitorPolicy).font(.inter(13)) }
                            if !s.gateAccessMethods.isEmpty { KeyValueRow(key: Str.soc_gate_access, value: s.gateAccessMethods.map { SocietyRules.gateLabel($0) }.joined(separator: ", ")) }
                            if !s.gateContactPhone.isEmpty, let u = Links.call(s.gateContactPhone) { Link("\(Str.soc_gate): \(s.gateContactName)", destination: u) }
                        }
                    }
                    if !s.commonAreas.isEmpty || !s.clubhouseRules.isEmpty {
                        Section(Str.soc_amenities) {
                            ForEach(Array(s.commonAreas.enumerated()), id: \.offset) { _, a in
                                VStack(alignment: .leading, spacing: 2) { Text(a.name).font(.inter(14, .medium)); Text([a.timings, a.notes].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body) }
                            }
                            if !s.clubhouseRules.isEmpty { Text(s.clubhouseRules).font(.inter(13)) }
                        }
                    }
                    if s.moveRequiresPermission != nil || !s.moveAllowedTimings.isEmpty {
                        Section(Str.soc_l_moving_in) {
                            Text(s.moveRequiresPermission == true ? Str.soc_l_permission_needed : Str.soc_l_no_permission).font(.inter(13))
                            if let d = s.moveNoticeDays, s.moveRequiresPermission == true { KeyValueRow(key: Str.soc_l_notice, value: Plural.soc_days(d)) }
                            if let c = Double(s.moveChargeAmount) { KeyValueRow(key: Str.soc_l_charges, value: Money.rupees(Money.plain(c))) }
                            if let c = Double(s.moveDepositAmount) { KeyValueRow(key: Str.soc_l_deposit, value: Money.rupees(Money.plain(c))) }
                            if !s.moveAllowedTimings.isEmpty { KeyValueRow(key: Str.soc_l_timings, value: s.moveAllowedTimings) }
                            if !s.moveNotes.isEmpty { Text(s.moveNotes).font(.inter(12)).foregroundStyle(AppColors.body) }
                        }
                    }
                } else { Text(Str.soc_not_applicable).foregroundStyle(AppColors.body) }

                Section(Str.soc_approval_title) {
                    let a = o.obj("approval")
                    let st = a?.textOrNil("status")?.uppercased()
                    if let st { StatusChip(text: approvalLabel(st), tone: st == "APPROVED" ? .green : (st == "REJECTED" ? .red : .amber)) }
                    if st == "REJECTED", let n = a?.textOrNil("note") { Text(F(Str.soc_rejected_note, n)).font(.inter(12)).foregroundStyle(AppColors.error) }
                    if o.obj("can")?.bool("editApproval") == true && isLandlord {
                        Picker(Str.soc_update_approval, selection: $status) {
                            Text(Str.safety_not_set).tag(""); ForEach(["PENDING", "APPROVED", "REJECTED", "NOT_REQUIRED"], id: \.self) { Text(approvalLabel($0)).tag($0) }
                        }
                        if status == "APPROVED" || status == "REJECTED" { DateField(label: Str.soc_approval_date, iso: $date, range: Date().addingTimeInterval(-3 * 365 * 86400)...Date()) }
                        TextField(status == "REJECTED" ? Str.soc_approval_note_required : Str.soc_approval_note, text: $note, axis: .vertical)
                        if let error { Text(error).font(.inter(12)).foregroundStyle(AppColors.error) }
                        Button(Str.soc_save) { Task { await saveApproval() } }.buttonStyle(.borderedProminent).disabled(status.isEmpty)
                    }
                }
            } else { ProgressView() }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.soc_l_title)
        .task { await load() }
        .refreshable { await load() }
        .snackbar($snack)
    }

    private func approvalLabel(_ s: String) -> String {
        ["APPROVED": Str.soc_appr_approved, "REJECTED": Str.soc_appr_rejected, "NOT_REQUIRED": Str.soc_appr_not_required][s] ?? Str.soc_appr_pending
    }
    private func load() async {
        switch await SocietyRepository.shared.lease(leaseId) {
        case .success(let o):
            data = o
            let a = o.obj("approval")
            status = a?.textOrNil("status")?.uppercased() ?? ""; date = String((a?.text("date") ?? "").prefix(10)); note = a?.text("note") ?? ""
        case .failure(let e): snack = e.shown
        }
    }
    private func saveApproval() async {
        if (status == "APPROVED" || status == "REJECTED") && date.isEmpty { error = Str.soc_err_date; return }
        if status == "REJECTED" && note.trimmed.isEmpty { error = Str.soc_err_note; return }
        error = nil
        switch await SocietyRepository.shared.saveApproval(leaseId, status: status, date: date.nilIfEmpty, note: note) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }
}
