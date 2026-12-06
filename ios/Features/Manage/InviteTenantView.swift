//
//  InviteTenantView.swift
//  SafeRent
//
//  Invite a tenant to a flat / bed (Android invite sheet): find them on SafeRent by phone or SafeRent ID,
//  or fill in their details; lease terms; "Ask the tenant" requirements; create the link.
//

import SwiftUI

struct PersonPreview: Equatable {
    var id: String; var fullName = ""; var safeRentId = ""; var phoneMasked = ""; var city = ""; var verified = false; var memberSince = ""
    static func from(_ d: JSON) -> PersonPreview? {
        let o = d.obj("user") ?? d.obj("tenant") ?? d
        guard let id = o.textOrNil("id") else { return nil }
        return PersonPreview(id: id, fullName: o.text("fullName"), safeRentId: o.text("safeRentId"), phoneMasked: o.text("phoneMasked"),
                             city: o.text("city"), verified: o.bool("verified"), memberSince: o.text("memberSince"))
    }
}

enum PeopleLookup {
    /// Phone (digits, max 10) or SafeRent ID (with letters, max 24).
    static func clean(_ input: String) -> String {
        if input.contains(where: \.isLetter) { return String(input.prefix(24)) }
        let digits = input.filter(\.isNumber)
        let local = input.trimmingCharacters(in: .whitespaces).hasPrefix("+91") && digits.count > 10 ? String(digits.dropFirst(2)) : digits
        return String(local.prefix(10))
    }
    static func isPhone(_ s: String) -> Bool { s.range(of: "^[6-9]\\d{9}$", options: .regularExpression) != nil }

    /// 404 → nil ("not on SafeRent").
    static func lookup(_ q: String) async -> Result<PersonPreview?, AppError> {
        let query: [String: String?] = isPhone(q) ? ["phone": q] : ["safeRentId": q]
        switch await APIClient.shared.send("GET users/lookup", "GET", "api/v1/users/lookup", query: query, noCache: true) {
        case .success(let r): return .success(PersonPreview.from(r.data))
        case .failure(let e): return e.httpCode == 404 ? .success(nil) : .failure(e.withFieldIssues())
        }
    }
}

struct InviteTenantView: View {
    let propertyId: String
    let target: InviteTarget
    let onCreated: (InvitationLink?, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var lookup = ""
    @State private var found: PersonPreview?
    @State private var searched = false
    @State private var searching = false
    @State private var input = CreateInvitation()
    @State private var req = InviteRequirements()
    @State private var errors: [String: String] = [:]
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(Str.manage_invite_lookup, text: Binding(get: { lookup }, set: { lookup = PeopleLookup.clean($0); searched = false; found = nil }))
                            .textInputAutocapitalization(.characters)
                        Button(Str.manage_invite_find) { Task { await find() } }.disabled(lookup.count < 6 || searching)
                    }
                    if let p = found {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.fullName).font(.inter(15, .medium))
                            Text([p.safeRentId, p.phoneMasked, p.city].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                            Text(Str.manage_invite_found).font(.inter(12)).foregroundStyle(AppColors.green)
                            Button(Str.manage_invite_change_person) { found = nil; lookup = ""; searched = false }.font(.inter(13))
                        }
                    } else if searched {
                        Text(Str.manage_invite_not_found).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                }
                if found == nil {
                    Section {
                        LabeledField(label: Str.manage_invite_name, text: $input.recipientName, error: errors["name"])
                        LabeledField(label: Str.manage_invite_phone, text: Binding(get: { input.recipientPhone }, set: { input.recipientPhone = IndianPhone.sanitize($0) }), keyboard: .numberPad, error: errors["phone"])
                        LabeledField(label: Str.manage_invite_email, text: $input.recipientEmail, keyboard: .emailAddress)
                    }
                }
                Section {
                    LabeledField(label: Str.prop_field_monthly_rent, text: $input.monthlyRent.money(), keyboard: .decimalPad, error: errors["rent"])
                    LabeledField(label: Str.prop_field_security_deposit, text: $input.securityDeposit.money(), keyboard: .decimalPad)
                    LabeledField(label: Str.manage_invite_maintenance, text: $input.maintenanceCharges.money(), keyboard: .decimalPad)
                    DateField(label: Str.manage_invite_start, iso: $input.startDate, range: Calendar.current.startOfDay(for: Date())...Date().addingTimeInterval(365 * 86400), error: errors["start"])
                    DateField(label: Str.manage_invite_end, iso: $input.endDate)
                    LabeledField(label: Str.prop_field_notice_days, text: intText(\.noticePeriodDays), keyboard: .numberPad)
                    LabeledField(label: Str.prop_field_lock_in_months, text: intText(\.lockInMonths), keyboard: .numberPad)
                    LabeledField(label: Str.manage_invite_terms, text: $input.additionalTerms, axis: .vertical)
                }
                Section(Str.inv_ask_title) {
                    Toggle(isOn: $req.askDetails) {
                        VStack(alignment: .leading) { Text(Str.inv_ask_basic); Text(Str.inv_ask_basic_note).font(.inter(12)).foregroundStyle(AppColors.body) }
                    }
                    Picker(Str.inv_ask_company, selection: $req.companyName) {
                        Text(Str.inv_company_off).tag("OFF"); Text(Str.inv_company_optional).tag("OPTIONAL"); Text(Str.inv_company_required).tag("REQUIRED")
                    }
                    Picker(Str.inv_ask_references, selection: $req.references) {
                        Text(Str.inv_ref_none).tag(0); Text(Str.inv_ref_one).tag(1); Text(Str.inv_ref_two).tag(2)
                    }
                    Toggle(Str.inv_ask_background, isOn: $req.backgroundVerification)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Str.inv_ask_documents)
                        ForEach(["ID_PROOF", "PAN", "EMPLOYMENT_OR_STUDENT_ID", "OTHER"], id: \.self) { d in
                            Toggle(InviteLabels.document(d), isOn: Binding(get: { req.documents.contains(d) }, set: { on in
                                if on { if !req.documents.contains(d) && req.documents.count < 4 { req.documents.append(d) } } else { req.documents.removeAll { $0 == d } }
                            }))
                        }
                    }
                    Text(Str.inv_ask_privacy).font(.inter(12)).foregroundStyle(AppColors.body)
                }
                if let message { Section { Text(message).foregroundStyle(AppColors.error) } }
            }
            .tint(AppColors.orange)
            .navigationTitle(F(Str.manage_invite_for, target.label))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(Str.manage_invite_send) { Task { await send() } }.disabled(busy) }
            }
            .onAppear {
                input.unitId = target.unitId
                input.bedId = target.bedId
                if input.monthlyRent.isEmpty { input.monthlyRent = target.rent }
                if input.securityDeposit.isEmpty { input.securityDeposit = target.deposit }
                if input.startDate.isEmpty { input.startDate = SimpleDate.today().iso }
            }
        }
    }

    private func intText(_ kp: WritableKeyPath<CreateInvitation, Int?>) -> Binding<String> {
        Binding(get: { input[keyPath: kp].map(String.init) ?? "" }, set: { input[keyPath: kp] = Int($0.filter(\.isNumber).prefix(4)) })
    }

    private func find() async {
        searching = true
        let r = await PeopleLookup.lookup(lookup)
        searching = false
        searched = true
        switch r {
        case .success(let p): found = p
        case .failure(let e): message = e.shown
        }
    }

    private func send() async {
        var e: [String: String] = [:]
        if found == nil {
            if input.recipientName.trimmed.count < 2 { e["name"] = Str.manage_invite_error_name }
            if !IndianPhone.isValid(input.recipientPhone) { e["phone"] = Str.manage_invite_error_phone }
        }
        if (Double(input.monthlyRent) ?? 0) <= 0 { e["rent"] = Str.manage_invite_error_rent }
        if input.startDate.isEmpty { e["start"] = Str.manage_invite_error_start }
        errors = e
        guard e.isEmpty else { return }
        var body = input
        if let p = found { body.recipientUserId = p.id; body.recipientName = p.fullName; body.recipientPhone = "" }
        else { body.recipientPhone = IndianPhone.e164(input.recipientPhone) }
        body.requirements = req
        busy = true
        let r = await ManageRepository.shared.createInvitation(propertyId: propertyId, body)
        busy = false
        switch r {
        case .success(let c): onCreated(c.link, c.message)
        case .failure(let err):
            if case .fieldIssues(let m, let issues) = err {
                message = issues.values.first ?? m
            } else { message = err.shown }
        }
    }
}
