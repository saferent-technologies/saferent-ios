//
//  AddPropertyView.swift
//  SafeRent
//
//  Add / edit property wizard screens (Android AddPropertyScreen + steps). Native controls,
//  live camera only for photos and document scans.
//

import SwiftUI
import UniformTypeIdentifiers

struct AddPropertyView: View {
    let request: AddPropertyRequest
    let onClose: () -> Void
    @State private var model = AddPropertyModel()
    @State private var takePhoto = false
    @State private var scanDoc = false
    @State private var videoFor: (unitId: String?, roomId: String?)?
    @State private var recordVideo = false
    @State private var newBenefit = ""
    @State private var pickPoa = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Group {
                if model.loading { ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if let drafts = model.drafts { draftsList(drafts) }
                else if model.submitted { submittedView }
                else { wizard }
            }
            .appBackground()
            .navigationTitle(model.drafts != nil || model.submitted ? Str.add_property_title : model.stepTitle(model.step))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.property == nil || model.submitted ? Str.add_property_close : Str.add_property_save_exit) { onClose() }
                }
            }
        }
        .tint(AppColors.orange)
        .task { await model.open(request) }
        .camera(isPresented: $takePhoto) { data in Task { await model.uploadPhoto(data) } }
        .camera(isPresented: $scanDoc) { data in Task { await model.uploadDocument(data) } }
        .camera(isPresented: $recordVideo, mode: .video(maxSeconds: 60), onPhoto: { _ in }, onVideo: { url, s in
            let t = videoFor
            Task { await model.uploadVideo(url, seconds: s, unitId: t?.unitId, roomId: t?.roomId) }
        })
        .sheet(isPresented: $model.askLocation) {
            PermissionSheet.location(onAllow: {
                model.askLocation = false
                Task { if await LocationHelper.shared.requestPermission() { await model.useMyLocation() } }
            }, onNotNow: { model.askLocation = false })
        }
        .fileImporter(isPresented: $pickPoa, allowedContentTypes: [.pdf, .jpeg, .png]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            let mime = url.pathExtension.lowercased() == "pdf" ? "application/pdf" : (url.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg")
            Task { await model.uploadPoa(data, mime: mime) }
        }
        .confirmationDialog(Str.add_property_confirm_submit_title, isPresented: $model.confirmSubmit, titleVisibility: .visible) {
            Button(Str.add_property_confirm_submit_yes) { Task { await model.submit() } }
            Button(Str.add_property_cancel, role: .cancel) {}
        } message: {
            Text(model.isLiveEdit ? Str.changes_confirm_body : (model.property?.publicationStatus == "REJECTED" ? Str.add_property_confirm_resubmit_body : Str.add_property_confirm_submit_body))
        }
        .sheet(isPresented: Binding(get: { model.declaration != nil }, set: { if !$0 { model.declaration = nil } })) { declarationSheet }
        .alert(Str.approval_verify_identity_title, isPresented: $model.verifyOwnerSheet) {
            Button(Str.approval_contact_support) { if let u = URL(string: "mailto:\(ConfigStore.shared.current.support.email)") { openURL(u) } }
            Button(Str.add_property_cancel, role: .cancel) {}
        } message: { Text(Str.approval_verify_sheet_body) }
        .alert(Str.addprop_kyc_review_title, isPresented: $model.ownerInReviewSheet) {
            Button(Str.add_property_submit) { if let id = model.property?.id { Task { await model.confirmOrDeclare(id) } } }
            Button(Str.add_property_cancel, role: .cancel) {}
        } message: { Text(Str.addprop_kyc_review_body) }
    }

    // MARK: Drafts / submitted

    private func draftsList(_ drafts: [Property]) -> some View {
        List {
            Section(Str.add_property_drafts_title) {
                ForEach(drafts) { d in
                    Button(F(Str.add_property_continue_draft, d.title.isEmpty ? d.propertyTypeLabel : d.title)) { Task { await model.continueDraft(d.id) } }
                }
            }
            Section { Button(Str.add_property_start_new) { model.startNew() } }
        }
    }

    private var submittedView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(AppColors.green)
            Text(model.isLiveEdit ? Str.changes_sent_title : Str.add_property_submitted_title).font(.jakarta(24)).foregroundStyle(AppColors.ink)
            Text(model.isLiveEdit ? Str.changes_sent_body : Str.add_property_submitted_body).font(.inter(15)).foregroundStyle(AppColors.body).multilineTextAlignment(.center)
            Spacer()
            PrimaryButton(title: model.isLiveEdit ? Str.changes_back_to_property : Str.add_property_back_to_dashboard, action: onClose)
        }
        .padding(24)
    }

    // MARK: Wizard shell

    private var wizard: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(F(Str.add_property_step_of, model.step, WizardStep.count)).font(.inter(12, .medium)).foregroundStyle(AppColors.body)
                ProgressView(value: Double(model.step), total: Double(WizardStep.count)).tint(AppColors.orange)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.isLiveEdit {
                        Text(model.locked ? Str.changes_wizard_locked : (model.revision?.status == .rejected ? F(Str.changes_wizard_rejected, model.revision?.moderationNote ?? "") : Str.changes_wizard_info))
                            .font(.inter(13)).foregroundStyle(AppColors.ink).cardStyle(padding: 12, fill: AppColors.cream, stroke: AppColors.creamBorder)
                    }
                    if let b = model.banner {
                        Text(b).font(.inter(13)).foregroundStyle(AppColors.error).cardStyle(padding: 12, fill: AppColors.error.opacity(0.08), stroke: AppColors.error.opacity(0.3))
                            .onTapGesture { model.banner = nil }
                    }
                    if !model.problems.isEmpty { problemsCard }
                    stepContent
                        .disabled(model.locked)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)

            footer
        }
        .overlay { if model.saving { ProgressView().controlSize(.large).padding(24).background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial)) } }
    }

    private var problemsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Str.add_property_fix_before_submit).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
            ForEach(Array(model.problems.enumerated()), id: \.offset) { _, p in
                Button { Task { await model.goTo(p.1) } } label: {
                    HStack { Text(p.0).font(.inter(13)).multilineTextAlignment(.leading); Spacer(); Text(Str.add_property_fix).font(.inter(13, .medium)) }
                }
                .tint(AppColors.orangeText)
            }
        }
        .cardStyle()
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.step > WizardStep.category && !(model.property != nil && model.step == WizardStep.basic && model.editFromStep != nil) {
                SecondaryButton(title: Str.add_property_back, fullWidth: false) { if model.back() { onClose() } }
            }
            if model.step == WizardStep.optional && !model.locked {
                Button(Str.add_property_skip_step) { Task { await model.skip() } }.tint(AppColors.body)
            }
            if model.step == WizardStep.last {
                PrimaryButton(title: model.isLiveEdit ? Str.changes_submit_for_verification : (model.needsSubmit ? Str.add_property_submit : Str.add_property_save_changes),
                              enabled: !model.locked, loading: model.saving) {
                    Task { if await model.askSubmit() { onClose() } }
                }
            } else {
                PrimaryButton(title: Str.add_property_next, trailingImage: "arrow.right", enabled: canGoNext, loading: model.saving) { Task { await model.next() } }
            }
        }
        .padding(16)
        .background(AppColors.background)
    }

    private var canGoNext: Bool {
        switch model.step {
        case WizardStep.category: return model.selectedTypeKey != nil
        default: return true
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case WizardStep.category: categoryStep
        case WizardStep.basic: basicStep
        case WizardStep.location: locationStep
        case WizardStep.building: buildingStep
        case WizardStep.units: UnitsStep(model: model, recordVideo: { u, r in videoFor = (u, r); recordVideo = true })
        case WizardStep.pricing: pricingStep
        case WizardStep.optional: OptionalStep(model: model)
        case WizardStep.photos: PhotosStep(model: model, takePhoto: { takePhoto = true }, recordVideo: { u, r in videoFor = (u, r); recordVideo = true })
        case WizardStep.documents: documentsStep
        default: OwnershipStep(model: model, pickPoa: { pickPoa = true })
        }
    }

    // MARK: Steps 1 to 4

    private var categoryStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.property != nil { Text(Str.add_property_type_locked).font(.inter(12)).foregroundStyle(AppColors.body) }
            ForEach(model.types?.categories ?? []) { c in
                SectionTitle(text: c.label)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(c.types) { t in
                        let sel = model.selectedTypeKey == t.key
                        Button { model.selectedTypeKey = t.key; model.listingType = ListingTypes.rentalOnly(t.listingTypes).first ?? "RENT" } label: {
                            Text(t.label).font(.inter(14, .medium)).foregroundStyle(AppColors.ink).multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .background(RoundedRectangle(cornerRadius: 12).fill(sel ? AppColors.orangeSoft : AppColors.card))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(sel ? AppColors.orange : AppColors.border, lineWidth: sel ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.property != nil)
                    }
                }
            }
            if model.listingTypes.count > 1 {
                Text(Str.add_property_listing_type).font(.inter(14, .medium))
                Picker(Str.add_property_listing_type, selection: $model.listingType) { ForEach(model.listingTypes, id: \.self) { Text(humanize($0)).tag($0) } }.pickerStyle(.segmented)
            }
        }
    }

    private var basicStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            DynamicFieldForm(fields: PropertyForms.basic(), values: $model.basic, errors: model.fieldErrors)
            let n = (model.basic["description"] ?? "").trimmed.count
            if n < 30 { Text(F(Str.add_property_description_hint, n)).font(.inter(12)).foregroundStyle(AppColors.body) }
        }
    }

    private var locationStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Str.add_property_location_hint).font(.inter(13)).foregroundStyle(AppColors.body)
            PrimaryButton(title: model.locating ? Str.add_property_locating : Str.owner_use_location, systemImage: "location.fill", loading: model.locating) {
                Task { await model.useMyLocation() }
            }
            if let a = model.accuracy, model.latitude != nil { Text(F(Str.add_property_pin_saved, Int(a))).font(.inter(12)).foregroundStyle(AppColors.green) }
            if let n = model.locationNote { Text(n).font(.inter(12)).foregroundStyle(AppColors.amber) }
            DynamicFieldForm(fields: PropertyForms.address(), values: $model.address, errors: model.fieldErrors,
                             readOnlyKeys: model.latitude != nil ? PropertyForms.locationAddressKeys.subtracting(emptyAddressKeys) : [])
        }
    }

    /// Location fields stay editable when the geocoder left them empty.
    private var emptyAddressKeys: Set<String> { Set(PropertyForms.locationAddressKeys.filter { (model.address[$0] ?? "").isEmpty }) }

    private var buildingStep: some View {
        let fields = model.type?.buildingFields ?? []
        return Group {
            if fields.isEmpty { Text(Str.add_property_no_building_fields).font(.inter(14)).foregroundStyle(AppColors.body) }
            else { DynamicFieldForm(fields: fields, values: $model.building, errors: model.fieldErrors) }
        }
    }

    // MARK: Pricing

    private var pricingStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.isUnitPriced || model.isRoomPriced { Text(F(Str.apartment_common_charges_hint, model.unitWord.lowercased())).font(.inter(12)).foregroundStyle(AppColors.body) }
            DynamicFieldForm(fields: model.pricingFields, values: $model.pricing, errors: model.fieldErrors)
            SectionTitle(text: Str.add_property_charges)
            Text(Str.add_property_charges_rule).font(.inter(12)).foregroundStyle(AppColors.body)
            ForEach(Array(model.charges.enumerated()), id: \.offset) { i, _ in chargeRow(i) }
            Menu {
                ForEach(PropertyForms.chargeKinds(model.types), id: \.self) { k in
                    Button(humanize(k)) { model.charges.append(Charge(kind: k, billing: "FIXED_MONTHLY", amount: "", frequency: "MONTHLY")) }
                }
            } label: { Label(Str.add_property_add_charge, systemImage: "plus") }
            .buttonStyle(.bordered).tint(AppColors.orangeText)

            // Benefits for tenants ("200 units of electricity free every month" …).
            SectionTitle(text: Str.add_property_benefits)
            Text(Str.add_property_benefits_hint).font(.inter(12)).foregroundStyle(AppColors.body)
            ForEach(Array(model.benefits.enumerated()), id: \.offset) { i, b in
                HStack { Text("• \(b)").font(.inter(14)); Spacer(); Button(role: .destructive) { model.benefits.remove(at: i) } label: { Image(systemName: "trash") } }
            }
            if model.benefits.count < PropertyForms.benefitsMax {
                HStack {
                    TextField(Str.add_property_add_benefit, text: Binding(get: { newBenefit }, set: { newBenefit = String($0.prefix(PropertyForms.benefitMax)) })).fieldBox()
                    Button(Str.add_property_add) { model.addBenefit(newBenefit); newBenefit = "" }.buttonStyle(.bordered).disabled(newBenefit.trimmed.isEmpty)
                }
            }
        }
    }

    private func chargeRow(_ i: Int) -> some View {
        let c = model.charges[i]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(humanize(c.kind)).font(.inter(15, .medium))
                Spacer()
                Button(role: .destructive) { model.charges.remove(at: i); model.chargeErrors = [:] } label: { Image(systemName: "trash") }
            }
            Picker(Str.add_property_charge_billing, selection: Binding(get: { model.charges[i].billing }, set: { model.charges[i].billing = $0; if !ChargeRules.amountAllowed($0) { model.charges[i].amount = "" } })) {
                ForEach(PropertyForms.chargeBilling(model.types), id: \.self) { Text(humanize($0)).tag($0) }
            }
            .pickerStyle(.menu)
            if ChargeRules.amountAllowed(c.billing) {
                LabeledField(label: Str.add_property_charge_amount, text: Binding(get: { model.charges[i].amount }, set: { model.charges[i].amount = $0 }).money(), keyboard: .decimalPad,
                             error: model.chargeErrors[i].map { $0 == .amountRequired ? Str.add_property_charge_amount_required : ($0 == .amountNotAllowed ? Str.add_property_charge_amount_not_allowed : Str.field_error_number) })
                Picker(Str.add_property_charge_frequency, selection: Binding(get: { model.charges[i].frequency }, set: { model.charges[i].frequency = $0 })) {
                    ForEach(PropertyForms.chargeFrequency(model.types), id: \.self) { Text(humanize($0)).tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
        .cardStyle(padding: 12)
    }

    // MARK: Documents

    private var documentsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Str.add_property_documents_hint).font(.inter(13)).foregroundStyle(AppColors.body)
            if !model.documents.contains(where: { PropertyForms.ownershipDocTypes.contains($0.docType) }) {
                Text(Str.add_property_ownership_needed).font(.inter(13)).foregroundStyle(AppColors.amber)
            }
            Picker(Str.add_property_document_type, selection: $model.docType) {
                ForEach(PropertyForms.documentTypes(model.types), id: \.self) { Text(humanize($0)).tag($0) }
            }
            .pickerStyle(.menu)
            PrimaryButton(title: Str.add_property_scan_document, systemImage: "doc.viewfinder", loading: model.uploadingDocument) { model.replacingDocId = nil; scanDoc = true }
            ForEach(model.documents) { d in
                HStack {
                    Image(systemName: "doc.text").foregroundStyle(AppColors.orangeText)
                    VStack(alignment: .leading) {
                        Text(humanize(d.docType)).font(.inter(14, .medium))
                        Text(humanize(d.status)).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                    Spacer()
                    Button(Str.add_property_retake) { model.replacingDocId = d.id; scanDoc = true }.buttonStyle(.bordered).controlSize(.small)
                }
                .cardStyle(padding: 12)
            }
            if let c = model.completeness, model.isLiveEdit {
                Text(F(Str.add_property_completeness, c.score)).font(.inter(13, .medium))
            }
        }
    }

    private var declarationSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(model.declaration?.text ?? "").font(.inter(15)).foregroundStyle(AppColors.ink)
                    if model.declarationOwnerOnly {
                        Text(Str.comp_waiting_owner).font(.inter(13)).foregroundStyle(AppColors.amber)
                    } else {
                        Toggle(Str.comp_i_agree, isOn: $model.declareAgree).tint(AppColors.orange)
                        PrimaryButton(title: Str.comp_declare_submit, enabled: model.declareAgree, loading: model.declaring) { Task { await model.declare() } }
                    }
                }
                .padding(20)
            }
            .navigationTitle(Str.comp_declaration)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { model.declaration = nil } } }
        }
        .tint(AppColors.orange)
    }
}

// MARK: - Units step

private struct UnitsStep: View {
    @Bindable var model: AddPropertyModel
    let recordVideo: (String?, String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let max = BuildingLimits.maxUnits(model.building), !model.structure.usesRooms {
                Text(F(Str.add_property_units_of, model.property?.units.count ?? 0, max)).font(.inter(12)).foregroundStyle(AppColors.body)
            }
            if model.structure.usesRooms { rooms } else { units }
            if !(model.structure.singleUnit && (model.property?.units.count ?? 0) >= 1) {
                SecondaryButton(title: model.structure.usesRooms ? Str.add_property_add_room : F(Str.add_property_add_unit, model.unitWord), systemImage: "plus") { model.newUnit() }
            }
        }
        .sheet(isPresented: Binding(get: { model.unitEditor != nil }, set: { if !$0 { model.unitEditor = nil } })) { unitEditor }
        .sheet(isPresented: Binding(get: { model.roomEditor != nil }, set: { if !$0 { model.roomEditor = nil } })) { roomEditor }
        .sheet(isPresented: Binding(get: { model.floorsUnitId != nil }, set: { if !$0 { model.floorsUnitId = nil } })) { floorsEditor }
        .sheet(isPresented: Binding(get: { model.flatPanel != nil }, set: { if !$0 { model.flatPanel = nil } })) { FlatPanelSheet(model: model) }
        .alert(Str.add_property_add_bed, isPresented: Binding(get: { model.bedDraft != nil }, set: { if !$0 { model.bedDraft = nil } })) {
            TextField(Str.add_property_bed_number, text: Binding(get: { model.bedDraft?.number ?? "" }, set: { model.bedDraft?.number = $0 }))
            TextField(Str.add_property_bed_rent, text: Binding(get: { model.bedDraft?.rent ?? "" }, set: { model.bedDraft?.rent = $0.filter(\.isNumber) })).keyboardType(.numberPad)
            Button(Str.add_property_add) { Task { await model.saveBed() } }
            Button(Str.add_property_cancel, role: .cancel) {}
        }
    }

    @ViewBuilder
    private var units: some View {
        ForEach(model.property?.units ?? []) { u in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(model.unitWord) \(u.unitNumber)").font(.inter(15, .medium)).foregroundStyle(AppColors.ink)
                    Spacer()
                    if u.isOccupied { StatusChip(text: Str.add_property_occupied_locked, tone: .orange) }
                }
                if model.isUnitPriced {
                    if let r = u.values["monthlyRent"], (Double(r) ?? 0) > 0 { Text(F(Str.apartment_per_month, Money.rupees(r))).font(.inter(13)).foregroundStyle(AppColors.body) }
                    else { Text(Str.apartment_rent_missing).font(.inter(12)).foregroundStyle(AppColors.error) }
                }
                let tone = UnitTone.of(status: u.values["availabilityStatus"] ?? "", availableFrom: u.values["availableFrom"] ?? "", availableNow: nil)
                StatusChip(text: tone.text, tone: tone.chip)
                HStack {
                    if !u.isOccupied {
                        Button(Str.add_property_edit) { model.editUnit(u) }.buttonStyle(.bordered)
                        if model.structure == .duplex { Button(Str.add_property_floors) { model.editFloors(u) }.buttonStyle(.bordered) }
                        if model.isUnitPriced { Button(Str.apartment_flat_amenities_photos) { Task { await model.openPanel(unitId: u.id, roomId: nil) } }.buttonStyle(.bordered) }
                        Spacer()
                        Button(role: .destructive) { Task { await model.deleteUnit(u) } } label: { Image(systemName: "trash") }.buttonStyle(.bordered)
                    }
                }
                .controlSize(.small)
                .tint(AppColors.orangeText)
                if model.missingVideoUnitIds.contains(u.id) {
                    Button { recordVideo(u.id, nil) } label: { Label(Str.video_record, systemImage: "video.fill") }.buttonStyle(.borderedProminent).tint(AppColors.error).controlSize(.small)
                }
            }
            .cardStyle(padding: 12)
        }
    }

    @ViewBuilder
    private var rooms: some View {
        ForEach(model.property?.rooms ?? []) { r in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(F(Str.add_property_room_n, r.roomNumber)).font(.inter(15, .medium))
                    Spacer()
                    Text(F(Str.add_property_beds_n, r.beds.count)).font(.inter(12)).foregroundStyle(AppColors.body)
                }
                if let rent = r.values["rentPerBed"], !rent.isEmpty { Text(F(Str.units_per_bed, Money.rupees(rent))).font(.inter(13)).foregroundStyle(AppColors.body) }
                Text(r.beds.map(\.bedNumber).joined(separator: ", ")).font(.inter(12)).foregroundStyle(AppColors.body)
                HStack {
                    if !r.isFullyOccupied {
                        Button(Str.add_property_edit) { model.editRoom(r) }.buttonStyle(.bordered)
                        Button(Str.add_property_add_bed) { model.bedDraft = (r.id, "B\(r.beds.count + 1)", "") }.buttonStyle(.bordered)
                        Button(Str.apartment_flat_amenities_photos) { Task { await model.openPanel(unitId: nil, roomId: r.id) } }.buttonStyle(.bordered)
                    } else {
                        StatusChip(text: Str.add_property_occupied_locked, tone: .orange)
                    }
                }
                .controlSize(.small).tint(AppColors.orangeText)
            }
            .cardStyle(padding: 12)
        }
        Text(Str.add_property_beds_auto).font(.inter(12)).foregroundStyle(AppColors.body)
    }

    private var unitEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DynamicFieldForm(fields: model.unitFields, values: Binding(get: { model.unitEditor?.values ?? [:] }, set: { model.unitEditor?.values = $0 }),
                                     errors: model.unitEditor?.errors ?? [:])
                    if model.isUnitPriced {
                        SectionTitle(text: F(Str.apartment_flat_rent, model.unitWord.lowercased()))
                        DynamicFieldForm(fields: PropertyForms.flatPricing(), values: Binding(get: { model.unitEditor?.values ?? [:] }, set: { model.unitEditor?.values = $0 }),
                                         errors: model.unitEditor?.errors ?? [:])
                    }
                    availability
                }
                .padding(20)
            }
            .navigationTitle(model.unitEditor?.id == nil ? F(Str.add_property_add_unit, model.unitWord) : Str.add_property_edit)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { model.unitEditor = nil } }
                ToolbarItem(placement: .confirmationAction) { Button(Str.add_property_save) { Task { await model.saveUnit() } }.disabled(model.saving) }
            }
        }
        .tint(AppColors.orange)
    }

    private var availability: some View {
        let v = model.unitEditor?.values ?? [:]
        let errs = model.unitEditor?.errors ?? [:]
        return VStack(alignment: .leading, spacing: 10) {
            DateField(label: Str.unit_available_from_label,
                      iso: Binding(get: { v[UnitAvailability.from] ?? "" }, set: { model.unitEditor?.values[UnitAvailability.from] = $0 }),
                      range: Calendar.current.startOfDay(for: Date())...Date().addingTimeInterval(730 * 86400),
                      error: errs[UnitAvailability.from]?.message)
            Text(Str.unit_available_from_help).font(.inter(12)).foregroundStyle(AppColors.body)
            Toggle(Str.unit_not_ready, isOn: Binding(get: { UnitAvailability.notReady(v) }, set: { model.unitEditor?.values[UnitAvailability.notReadyKey] = $0 ? "true" : ""; if !$0 { model.unitEditor?.values[UnitAvailability.status] = "" } }))
                .tint(AppColors.orange)
            if UnitAvailability.notReady(v) {
                Picker("", selection: Binding(get: { v[UnitAvailability.status] ?? "" }, set: { model.unitEditor?.values[UnitAvailability.status] = $0 })) {
                    Text(Str.unit_st_maintenance).tag("UNDER_MAINTENANCE")
                    Text(Str.unit_st_reserved).tag("RESERVED")
                    Text(Str.unit_st_not_available).tag("NOT_AVAILABLE")
                }
                .pickerStyle(.segmented)
                if let e = errs[UnitAvailability.status] { Text(e.message).font(.inter(12)).foregroundStyle(AppColors.error) }
            }
        }
    }

    private var roomEditor: some View {
        NavigationStack {
            ScrollView {
                DynamicFieldForm(fields: model.roomFields, values: Binding(get: { model.roomEditor?.values ?? [:] }, set: { model.roomEditor?.values = $0 }),
                                 errors: model.roomEditor?.errors ?? [:])
                    .padding(20)
            }
            .navigationTitle(model.roomEditor?.id == nil ? Str.add_property_add_room : Str.add_property_edit)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { model.roomEditor = nil } }
                ToolbarItem(placement: .confirmationAction) { Button(Str.add_property_save) { Task { await model.saveRoom() } }.disabled(model.saving) }
            }
        }
        .tint(AppColors.orange)
    }

    private var floorsEditor: some View {
        NavigationStack {
            Form {
                ForEach(Array(model.floors.enumerated()), id: \.offset) { i, f in
                    Section(F(Str.add_property_floor_n, f.floorNumber)) {
                        Stepper("\(Str.add_property_bedrooms): \(f.bedrooms.isEmpty ? "0" : f.bedrooms)", value: intBinding(i, \.bedrooms), in: 0...20)
                        Stepper("\(Str.add_property_bathrooms): \(f.bathrooms.isEmpty ? "0" : f.bathrooms)", value: intBinding(i, \.bathrooms), in: 0...20)
                        Stepper("\(Str.add_property_kitchens): \(f.kitchens.isEmpty ? "0" : f.kitchens)", value: intBinding(i, \.kitchens), in: 0...5)
                        Stepper("\(Str.add_property_living_rooms): \(f.livingRooms.isEmpty ? "0" : f.livingRooms)", value: intBinding(i, \.livingRooms), in: 0...5)
                        if model.floors.count > 1 { Button(Str.add_property_delete, role: .destructive) { model.floors.remove(at: i) } }
                    }
                }
                Button(Str.add_property_add_floor) { model.floors.append(FloorRow(floorNumber: String(model.floors.count))) }
            }
            .navigationTitle(Str.add_property_floors)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { model.floorsUnitId = nil } }
                ToolbarItem(placement: .confirmationAction) { Button(Str.add_property_save) { Task { await model.saveFloors() } } }
            }
        }
        .tint(AppColors.orange)
    }

    private func intBinding(_ i: Int, _ kp: WritableKeyPath<FloorRow, String>) -> Binding<Int> {
        Binding(get: { Int(model.floors[i][keyPath: kp]) ?? 0 }, set: { model.floors[i][keyPath: kp] = String($0) })
    }
}

private struct FlatPanelSheet: View {
    @Bindable var model: AddPropertyModel
    @State private var custom = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(Str.apartment_flat_amenities_hint).font(.inter(12)).foregroundStyle(AppColors.body)
                    // No list of building amenities (lift, parking … are added once for the building):
                    // only what is inside this flat / room. Ones saved earlier stay listed to remove.
                    let labels = Dictionary(model.amenityGroups.flatMap(\.items).map { ($0.key, $0.label) }, uniquingKeysWith: { a, _ in a })
                    ForEach((model.flatPanel?.amenities ?? [:]).filter { $0.value.uppercased() == "YES" }.keys.sorted(), id: \.self) { key in
                        HStack { Text(labels[key] ?? humanize(key)); Spacer(); Button(role: .destructive) { model.removePanelAmenity(key) } label: { Image(systemName: "xmark.circle.fill") } }
                    }
                    HStack {
                        TextField(Str.add_property_custom_amenity, text: $custom).fieldBox()
                        Button(Str.add_property_add) { if !custom.trimmed.isEmpty { model.flatPanel?.custom.append(custom.trimmed); custom = "" } }.buttonStyle(.bordered)
                    }
                    ForEach(Array((model.flatPanel?.custom ?? []).enumerated()), id: \.offset) { i, c in
                        HStack { Text(c); Spacer(); Button(role: .destructive) { model.flatPanel?.custom.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") } }
                    }
                    PrimaryButton(title: model.flatPanel?.saved == true ? Str.apartment_amenities_saved : Str.apartment_save_amenities, loading: model.saving) { Task { await model.savePanel() } }
                }
                .padding(20)
            }
            .navigationTitle(Str.apartment_flat_amenities_photos)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.apartment_done) { model.flatPanel = nil } } }
        }
        .tint(AppColors.orange)
    }
}

/// Wrapping chips; tap cycles the state shown by `state`.
struct FlowChips: View {
    let items: [(String, String)]
    let state: (String) -> String?
    let onTap: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.0) { key, label in
                let s = state(key)
                Button { onTap(key) } label: {
                    HStack(spacing: 4) {
                        if let s { Image(systemName: s == "YES" ? "checkmark" : (s == "NO" ? "xmark" : "questionmark")).font(.system(size: 11, weight: .bold)) }
                        Text(label).font(.inter(13)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(s == nil ? AppColors.ink : (s == "YES" ? AppColors.greenText : (s == "NO" ? AppColors.error : AppColors.body)))
                    .background(Capsule().fill(s == nil ? AppColors.card : (s == "YES" ? AppColors.greenBg : AppColors.surface)))
                    .overlay(Capsule().stroke(s == nil ? AppColors.border : (s == "YES" ? AppColors.greenBorder : AppColors.border)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Optional step

private struct OptionalStep: View {
    @Bindable var model: AddPropertyModel
    @State private var custom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(Str.add_property_optional_hint).font(.inter(13)).foregroundStyle(AppColors.body)
            DisclosureGroup(Str.add_property_utilities) {
                DynamicFieldForm(fields: model.utilityFields, values: $model.utilities, errors: model.fieldErrors).padding(.top, 10)
            }
            .tint(AppColors.ink)
            DisclosureGroup(Str.add_property_rules) {
                VStack(alignment: .leading, spacing: 12) {
                    DynamicFieldForm(fields: model.policyFields, values: $model.policies, errors: model.fieldErrors)
                    SectionTitle(text: Str.add_property_rules_extra)
                    ForEach(Array(model.rules.enumerated()), id: \.offset) { i, _ in
                        VStack(spacing: 6) {
                            TextField(Str.add_property_rule_title, text: Binding(get: { model.rules[i].0 }, set: { model.rules[i].0 = String($0.prefix(PropertyForms.ruleTitleMax)) })).fieldBox()
                            TextField(Str.add_property_rule_description, text: Binding(get: { model.rules[i].1 }, set: { model.rules[i].1 = String($0.prefix(PropertyForms.ruleDescriptionMax)) }), axis: .vertical).fieldBox()
                            Button(Str.add_property_delete, role: .destructive) { model.rules.remove(at: i) }.font(.inter(13))
                        }
                    }
                    if model.rules.count < PropertyForms.rulesMax {
                        Button { model.rules.append(("", "")) } label: { Label(Str.add_property_add_rule, systemImage: "plus") }.buttonStyle(.bordered).tint(AppColors.orangeText)
                    }
                }
                .padding(.top, 10)
            }
            .tint(AppColors.ink)
            DisclosureGroup(model.isUnitPriced || model.isRoomPriced ? Str.apartment_common_amenities : Str.add_property_amenities) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.amenityGroups) { g in
                        if !g.label.isEmpty { SectionTitle(text: g.label) }
                        FlowChips(items: g.items.map { ($0.key, $0.label) }, state: { model.amenities[$0] }) { k in
                            if model.amenities[k] == nil { model.amenities[k] = "YES" } else { model.amenities[k] = nil }
                        }
                    }
                    HStack {
                        TextField(Str.add_property_custom_amenity, text: $custom).fieldBox()
                        Button(Str.add_property_add) { if !custom.trimmed.isEmpty { model.customAmenities.append(custom.trimmed); custom = "" } }.buttonStyle(.bordered)
                    }
                    ForEach(Array(model.customAmenities.enumerated()), id: \.offset) { i, c in
                        HStack { Text(c); Spacer(); Button(role: .destructive) { model.customAmenities.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") } }
                    }
                }
                .padding(.top, 10)
            }
            .tint(AppColors.ink)
        }
    }
}

// MARK: - Photos step

private struct PhotosStep: View {
    @Bindable var model: AddPropertyModel
    let takePhoto: () -> Void
    let recordVideo: (String?, String?) -> Void
    @State private var deleteVideo: PropertyVideo?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Str.add_property_photos_hint).font(.inter(13)).foregroundStyle(AppColors.body)
            if !model.requiredPhotos.isEmpty { required }
            VStack(alignment: .leading, spacing: 8) {
                Text(Str.add_property_photo_category).font(.inter(14, .medium))
                Picker("", selection: $model.photoTarget.category) {
                    ForEach(PropertyForms.imageCategories(model.types), id: \.self) { Text(humanize($0)).tag($0) }
                }
                .pickerStyle(.menu)
                if !model.structure.usesRooms, (model.property?.units.count ?? 0) > 1 {
                    Picker(Str.add_property_photo_for, selection: Binding(get: { model.photoTarget.unitId ?? "" }, set: { model.photoTarget.unitId = $0.isEmpty ? nil : $0; model.photoTarget.slot = nil })) {
                        Text(Str.add_property_whole_property).tag("")
                        ForEach(model.property?.units ?? []) { u in Text("\(model.unitWord) \(u.unitNumber)").tag(u.id) }
                    }
                    .pickerStyle(.menu)
                }
            }
            PrimaryButton(title: Str.add_property_take_photo, systemImage: "camera.fill", loading: model.uploading > 0) { takePhoto() }
            if model.uploading > 0 { Text(F(Str.add_property_uploading, model.uploading)).font(.inter(12)).foregroundStyle(AppColors.body) }
            Text(F(Str.add_property_photo_count, model.property?.images.count ?? 0, 40)).font(.inter(12)).foregroundStyle(AppColors.body)
            gallery
            videos
        }
        .confirmationDialog(Str.video_delete_title, isPresented: Binding(get: { deleteVideo != nil }, set: { if !$0 { deleteVideo = nil } }), titleVisibility: .visible) {
            Button(Str.video_delete, role: .destructive) { if let v = deleteVideo { Task { await model.deleteVideo(v) } } }
        }
    }

    private func label(_ r: RequiredPhoto) -> String {
        let base: String
        switch r.category {
        case PhotoRequirements.bedroom: base = r.roomId != nil ? F(Str.add_property_room_n, r.unitNumber) : F(Str.add_property_bedroom_n, r.slot)
        case PhotoRequirements.bathroom: base = F(Str.add_property_bathroom_n, r.slot)
        case PhotoRequirements.balcony: base = F(Str.add_property_balcony_n, r.slot)
        case PhotoRequirements.kitchen: base = F(Str.add_property_kitchen_n, r.slot)
        case PhotoRequirements.livingRoom: base = F(Str.add_property_living_room_n, r.slot)
        default: base = humanize(r.category)
        }
        if r.unitId != nil, (model.property?.units.count ?? 0) > 1 { return "\(model.unitWord) \(r.unitNumber) · \(base)" }
        return base
    }

    private var required: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: Str.add_property_required_photos)
            let missing = Set(model.missingRequiredPhotos)
            ForEach(model.requiredPhotos, id: \.self) { r in
                let done = !missing.contains(r)
                Button {
                    if !done { model.selectRequired(r); takePhoto() }
                } label: {
                    HStack {
                        Image(systemName: done ? "checkmark.circle.fill" : "camera").foregroundStyle(done ? AppColors.green : AppColors.orangeText)
                        Text(label(r)).font(.inter(14)).foregroundStyle(AppColors.ink)
                        Spacer()
                        Text(done ? Str.add_property_photo_done : Str.add_property_required).font(.inter(12)).foregroundStyle(done ? AppColors.green : AppColors.amber)
                    }
                }
                .buttonStyle(.plain)
                .disabled(done)
            }
        }
        .cardStyle()
    }

    private var gallery: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(model.property?.images ?? []) { img in
                RemoteImage(url: FileURLs.propertyImage(img.id))
                    .frame(height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topLeading) {
                        if img.status.uppercased() == "PENDING" { StatusChip(text: Str.add_property_pending, tone: .amber).padding(4) }
                        else if model.property?.coverImageId == img.id { StatusChip(text: Str.manage_cover, tone: .green).padding(4) }
                    }
                    .contextMenu {
                        Button(Str.add_property_set_cover) { Task { await model.setCover(img) } }
                        Button(Str.add_property_delete, role: .destructive) { Task { await model.deleteImage(img) } }
                    }
            }
        }
    }

    @ViewBuilder
    private var videos: some View {
        SectionTitle(text: Str.video_block_title)
        Text(F(Str.video_section_hint, 60)).font(.inter(12)).foregroundStyle(AppColors.body)
        let targets: [(String?, String?, String)] = {
            var t: [(String?, String?, String)] = [(nil, nil, Str.add_property_whole_property)]
            if model.isUnitPriced { t += (model.property?.units ?? []).map { ($0.id, nil, "\(model.unitWord) \($0.unitNumber)") } }
            if model.isRoomPriced { t += (model.property?.rooms ?? []).map { (nil, $0.id, F(Str.add_property_room_n, $0.roomNumber)) } }
            return t
        }()
        ForEach(Array(targets.enumerated()), id: \.offset) { _, t in
            let existing = model.property?.videos.first { $0.unitId == t.0 && $0.roomId == t.1 }
            let up = model.videoUploads.last { $0.unitId == t.0 && $0.roomId == t.1 }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.2).font(.inter(14, .medium))
                    if let up, !up.done { Text(up.failed ? Str.video_failed_upload : Str.video_uploading).font(.inter(12)).foregroundStyle(up.failed ? AppColors.error : AppColors.body) }
                    else if let v = existing {
                        Text(v.status.uppercased() == "APPROVED" || v.status.uppercased() == "LIVE" ? Str.video_chip_live : (v.status.uppercased() == "REJECTED" ? Str.video_chip_rejected : Str.video_chip_review))
                            .font(.inter(12)).foregroundStyle(AppColors.body)
                    } else if let u = t.0, model.missingVideoUnitIds.contains(u) {
                        Text(Str.add_property_required).font(.inter(12)).foregroundStyle(AppColors.error)
                    }
                }
                Spacer()
                if let v = existing { Button(role: .destructive) { deleteVideo = v } label: { Image(systemName: "trash") }.buttonStyle(.bordered).controlSize(.small) }
                Button(existing == nil ? Str.video_record : Str.video_record_again) { recordVideo(t.0, t.1) }
                    .buttonStyle(.bordered).controlSize(.small).tint(AppColors.orangeText)
            }
            .cardStyle(padding: 12)
        }
    }
}

// MARK: - Ownership step

private struct OwnershipStep: View {
    @Bindable var model: AddPropertyModel
    let pickPoa: () -> Void

    private var canEdit: Bool { model.ownershipInfo?.canEdit ?? true }
    private func err(_ k: String) -> String? { model.ownershipErrors[k] }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text(Str.own_title).font(.jakarta(20)); StatusChip(text: Str.own_private, tone: .grey) }
            Text(Str.own_private_note).font(.inter(12)).foregroundStyle(AppColors.body)
            if !canEdit { Text(Str.own_read_only).font(.inter(13)).foregroundStyle(AppColors.amber) }
            Group {
                Text(Str.own_who).font(.inter(14, .medium))
                Picker("", selection: Binding(get: { model.ownership.ownerType }, set: { model.ownership = OwnershipRules.withOwnerType(model.ownership, $0); model.ownershipSaved = false })) {
                    Text(Str.own_type_individual).tag(OwnerType.individual)
                    Text(Str.own_type_joint).tag(OwnerType.joint)
                    Text(Str.own_type_company).tag(OwnerType.company)
                }
                .pickerStyle(.segmented)
                if model.ownership.ownerType == .company {
                    LabeledField(label: Str.own_company_name, text: bind(\.companyName), error: err("companyName"))
                    Picker(Str.own_ownership, selection: bind(\.ownershipType)) { Text(Str.own_sole).tag("SOLE"); Text(Str.own_joint).tag("JOINT") }.pickerStyle(.segmented)
                }
                if model.ownership.isJoint { jointOwners }
                representative
            }
            .disabled(!canEdit)
            if canEdit {
                PrimaryButton(title: Str.own_save, loading: model.saving) { Task { _ = await model.saveOwnership() } }
                if !model.ownershipSaved { Text(Str.own_save_first).font(.inter(12)).foregroundStyle(AppColors.amber) }
            }
        }
    }

    private func bind(_ kp: WritableKeyPath<Ownership, String>) -> Binding<String> {
        Binding(get: { model.ownership[keyPath: kp] }, set: { model.ownership[keyPath: kp] = $0; model.ownershipSaved = false })
    }

    private var jointOwners: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledField(label: Str.own_my_share, text: bind(\.ownerSharePercent).money(), keyboard: .decimalPad, error: err("ownerSharePercent"))
            SectionTitle(text: Str.own_other_owners)
            ForEach(Array(model.ownership.coOwners.enumerated()), id: \.offset) { i, _ in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(F(Str.own_owner_n, i + 1)).font(.inter(14, .medium))
                        Spacer()
                        Button(role: .destructive) { model.ownership.coOwners.remove(at: i) } label: { Image(systemName: "trash") }.accessibilityLabel(Str.own_remove_owner)
                    }
                    LabeledField(label: Str.own_name, text: co(i, \.name), error: err("coOwners.\(i).name"))
                    LabeledField(label: Str.own_relation_optional, text: co(i, \.relation))
                    LabeledField(label: Str.own_share, text: co(i, \.sharePercent).money(), keyboard: .decimalPad, error: err("coOwners.\(i).sharePercent"))
                    LabeledField(label: Str.own_phone_optional, text: co(i, \.phone), keyboard: .phonePad, error: err("coOwners.\(i).phone"))
                    LabeledField(label: Str.own_email_optional, text: co(i, \.email), keyboard: .emailAddress)
                }
                .cardStyle(padding: 12)
            }
            if let e = err("coOwners") { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
            if let t = OwnershipRules.total(model.ownership) {
                Text(t == 100 ? Str.own_total_ok : F(Str.own_total_bad, NSDecimalNumber(decimal: t).stringValue)).font(.inter(12)).foregroundStyle(t == 100 ? AppColors.green : AppColors.amber)
            }
            if model.ownership.coOwners.count < OwnershipRules.maxCoOwners {
                Button { model.ownership.coOwners.append(CoOwner()) } label: { Label(Str.own_add_owner, systemImage: "plus") }.buttonStyle(.bordered).tint(AppColors.orangeText)
            }
        }
    }

    private func co(_ i: Int, _ kp: WritableKeyPath<CoOwner, String>) -> Binding<String> {
        Binding(get: { i < model.ownership.coOwners.count ? model.ownership.coOwners[i][keyPath: kp] : "" },
                set: { if i < model.ownership.coOwners.count { model.ownership.coOwners[i][keyPath: kp] = $0; model.ownershipSaved = false } })
    }

    private var representative: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.ownership.ownerType != .company {
                Toggle(isOn: Binding(get: { model.ownership.representative != nil }, set: { model.ownership.representative = $0 ? Representative() : nil; model.ownershipSaved = false })) {
                    VStack(alignment: .leading) { Text(Str.own_rep_switch).font(.inter(14, .medium)); Text(Str.own_rep_note).font(.inter(12)).foregroundStyle(AppColors.body) }
                }
                .tint(AppColors.orange)
            } else {
                Text(Str.own_rep_company_note).font(.inter(12)).foregroundStyle(AppColors.body)
            }
            if model.ownership.representative != nil {
                SectionTitle(text: Str.own_rep_title)
                LabeledField(label: Str.own_name, text: rep(\.name), error: err("representative.name"))
                LabeledField(label: Str.own_phone, text: rep(\.phone), keyboard: .phonePad, error: err("representative.phone"))
                LabeledField(label: Str.own_email_optional, text: rep(\.email), keyboard: .emailAddress)
                LabeledField(label: Str.own_rep_relation, text: rep(\.relation), error: err("representative.relation"))
                Picker(Str.own_authority, selection: Binding(get: { model.ownership.representative?.authorityType ?? .other }, set: { model.ownership.representative?.authorityType = $0; model.ownershipSaved = false })) {
                    ForEach(AuthorityType.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                if model.ownership.representative?.authorityType == .powerOfAttorney {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Str.own_poa_title).font(.inter(14, .medium))
                        Text(Str.own_poa_body).font(.inter(12)).foregroundStyle(AppColors.body)
                        if model.ownershipInfo?.powerOfAttorneyUploaded == true { Label(Str.own_poa_done, systemImage: "checkmark.circle.fill").foregroundStyle(AppColors.green).font(.inter(13)) }
                        SecondaryButton(title: model.poaUploading ? Str.own_poa_uploading : Str.own_poa_upload, systemImage: "doc.badge.plus", enabled: model.ownershipSaved && !model.poaUploading, action: pickPoa)
                    }
                    .cardStyle(padding: 12)
                }
            }
        }
    }

    private func rep(_ kp: WritableKeyPath<Representative, String>) -> Binding<String> {
        Binding(get: { model.ownership.representative?[keyPath: kp] ?? "" }, set: { model.ownership.representative?[keyPath: kp] = $0; model.ownershipSaved = false })
    }
}
