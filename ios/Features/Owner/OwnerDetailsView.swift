//
//  OwnerDetailsView.swift
//  SafeRent
//
//  Landlord owner details (Android OwnerDetailsScreen): alternate number, communication address
//  (auto fill from location with the device geocoder), language, contact method, emergency contact.
//  Only changed fields are sent. Nothing here is logged.
//

import SwiftUI

struct OwnerDetailsView: View {
    @State private var original = OwnerDetails()
    @State private var form = OwnerDetails()
    @State private var loaded = false
    @State private var errors: [String: String] = [:]
    @State private var busy = false
    @State private var locating = false
    @State private var askLocation = false
    @State private var snack: String?
    @State private var relationOther = false

    var body: some View {
        Form {
            Section(Str.owner_verified_name) {
                Text(form.fullName).font(.inter(15, .medium))
                if !form.phoneNumber.isEmpty { Text(form.phoneNumber).font(.inter(13)).foregroundStyle(AppColors.body) }
            }
            Section(Str.owner_alt_title) {
                field(Str.owner_alt_phone, \.alternatePhone, "alternatePhone", .phonePad)
            }
            Section(Str.owner_address_title) {
                Button { useLocation() } label: { Label(locating ? Str.owner_locating : Str.owner_use_location, systemImage: "location.fill") }.disabled(locating)
                field(Str.owner_address, \.address, "address")
                field(Str.owner_city, \.city, "city")
                Picker(Str.owner_state, selection: $form.state) {
                    Text(Str.inv_choose).tag("")
                    ForEach(OwnerRules.states, id: \.self) { Text($0).tag($0) }
                    if !form.state.isEmpty && !OwnerRules.states.contains(form.state) { Text(form.state).tag(form.state) }
                }
                field(Str.owner_pincode, \.pincode, "pincode", .numberPad)
            }
            Section(Str.owner_prefs_title) {
                Picker(Str.owner_language, selection: $form.preferredLanguage) {
                    Text(Str.inv_choose).tag("")
                    ForEach(OwnerRules.languages, id: \.0) { Text($0.1).tag($0.0) }
                }
                Picker(Str.owner_contact_method, selection: $form.preferredContactMethod) {
                    Text(Str.inv_choose).tag("")
                    Text(Str.owner_cm_call).tag("CALL"); Text(Str.owner_cm_sms).tag("SMS"); Text(Str.owner_cm_whatsapp).tag("WHATSAPP")
                    Text(Str.owner_cm_email).tag("EMAIL"); Text(Str.owner_cm_in_app).tag("IN_APP")
                }
            }
            Section(Str.owner_emergency_title) {
                field(Str.owner_ec_name, \.emergencyContactName, "emergencyContactName")
                field(Str.owner_ec_phone, \.emergencyContactPhone, "emergencyContactPhone", .phonePad)
                Picker(Str.owner_ec_relation, selection: Binding(get: { relationOther ? "__other" : form.emergencyContactRelation }, set: { v in
                    if v == "__other" { relationOther = true; form.emergencyContactRelation = "" } else { relationOther = false; form.emergencyContactRelation = v }
                })) {
                    Text(Str.inv_choose).tag("")
                    ForEach(OwnerRules.relations, id: \.self) { Text($0).tag($0) }
                    Text(Str.owner_rel_other).tag("__other")
                }
                if relationOther { field(Str.owner_ec_relation_other, \.emergencyContactRelation, "emergencyContactRelation") }
            }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.owner_title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Str.owner_save) { Task { await save() } }.disabled(busy || !loaded || OwnerRules.changes(original, form).isEmpty)
            }
        }
        .task {
            guard !loaded else { return }
            if case .success(let d) = await OwnerRepository.shared.ownerDetails() {
                original = d; form = d
                relationOther = !d.emergencyContactRelation.isEmpty && !OwnerRules.relations.contains(d.emergencyContactRelation)
                if OwnerRulesExtra.addressEmpty(d) && LocationHelper.shared.isAllowed { useLocation(onlyEmpty: true, quiet: true) }
            }
            loaded = true
        }
        .snackbar($snack)
        .sheet(isPresented: $askLocation) {
            PermissionSheet.location(onAllow: {
                askLocation = false
                Task { if await LocationHelper.shared.requestPermission() { useLocation() } }
            }, onNotNow: { askLocation = false })
        }
    }

    private func field(_ label: String, _ kp: WritableKeyPath<OwnerDetails, String>, _ key: String, _ kb: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(label, text: Binding(get: { form[keyPath: kp] }, set: { form[keyPath: kp] = $0; errors[key] = nil })).keyboardType(kb)
            if let e = errors[key] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
        }
    }

    private func useLocation(onlyEmpty: Bool = false, quiet: Bool = false) {
        let loc = LocationHelper.shared
        if !loc.isAllowed { if loc.needsAsk { askLocation = true } else if !quiet { snack = Str.owner_location_no_fix }; return }
        locating = true
        Task {
            let r = await loc.currentPlace()
            locating = false
            switch r {
            case .success(let g): form = OwnerRules.withLocation(form, g, onlyEmpty: onlyEmpty); if !quiet { snack = Str.owner_location_filled }
            case .failure(let e): if !quiet { snack = e == .notFound ? Str.owner_location_no_address : Str.owner_location_no_fix }
            }
        }
    }

    private func save() async {
        errors = OwnerRules.validate(form)
        guard errors.isEmpty else { return }
        busy = true
        let r = await OwnerRepository.shared.saveOwnerDetails(OwnerRules.changes(original, form))
        busy = false
        switch r {
        case .success(let (m, d)): original = d.fullName.isEmpty ? form : d; form = original; snack = m.nilIfEmpty
        case .failure(let e):
            if case .fieldIssues(let m, let issues) = e { errors = issues; snack = m } else { snack = e.shown }
        }
    }
}

enum OwnerRulesExtra {
    static func addressEmpty(_ d: OwnerDetails) -> Bool { d.address.isEmpty && d.city.isEmpty && d.state.isEmpty && d.pincode.isEmpty }
}
