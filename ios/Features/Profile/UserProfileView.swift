//
//  UserProfileView.swift
//  SafeRent
//
//  "Tell us about yourself" (Android UserProfileScreen): role, name, gender, date of birth,
//  city / state (+ Use my location), email, occupation (tenant), referral (new account only).
//  Used after sign-in and from Profile → Edit.
//

import SwiftUI
import Observation

@Observable
final class UserProfileModel {
    var form: UserProfileForm
    var errors: [UserProfileField: String] = [:]
    var message: String?
    var saving = false
    var skipping = false
    var locating = false
    var askLocation = false
    let registrationRequired: Bool
    let skippable: Bool
    let nameLocked: Bool
    /// True from Profile → Edit (no Skip, no consent screen).
    let editing: Bool
    private let user: AccountUser?

    init(user: AccountUser?, registrationRequired: Bool, skippable: Bool, editing: Bool = false) {
        self.user = user
        self.form = UserProfileForm.from(user)
        self.registrationRequired = registrationRequired
        self.skippable = skippable && !editing
        self.nameLocked = user?.nameLocked ?? false
        self.editing = editing
    }

    var dobDate: Date? { SimpleDate.parse(form.dateOfBirth)?.date }
    /// Latest allowed date of birth (18 years ago today).
    var maxDob: Date { Calendar(identifier: .gregorian).date(byAdding: .year, value: -UserProfileValidator.minAge, to: Date()) ?? Date() }

    /// Grey Continue until every required field has something.
    var canContinue: Bool {
        !form.fullName.trimmed.isEmpty && form.role != nil && form.gender != nil && !form.dateOfBirth.isEmpty
            && !form.city.trimmed.isEmpty && !form.state.trimmed.isEmpty && !saving && !skipping
    }

    var needsConsent: Bool { errors[.consents] != nil }

    func set(_ field: UserProfileField) { errors[field] = nil; message = nil }

    func save() async -> SaveProfileResult {
        saving = true
        message = nil
        let r = await AccountRepository.shared.saveProfile(form: form, registrationRequired: registrationRequired)
        saving = false
        switch r {
        case .invalid(let e, let m): errors = e; message = m
        case .failed(let e): message = e.shown
        case .saved: break
        }
        return r
    }

    func skip() async -> PostLoginDestination? {
        skipping = true
        message = nil
        let r = await AccountRepository.shared.skipProfile(user: user, role: form.role)
        skipping = false
        switch r {
        case .success(let d): return d
        case .failure(let e): message = e.shown; return nil
        }
    }

    func useLocation() async {
        locating = true
        let r = await LocationHelper.shared.currentPlace()
        locating = false
        switch r {
        case .success(let p):
            if !p.city.isEmpty { form.city = p.city; errors[.city] = nil }
            if !p.state.isEmpty { form.state = p.state; errors[.state] = nil }
        case .failure(let e):
            message = e.message
        }
    }
}

struct UserProfileView: View {
    @Bindable var model: UserProfileModel
    let onSaved: (AccountUser, UserRole?) -> Void
    let onSkipped: (PostLoginDestination) -> Void
    let onBackToLogin: () -> Void
    var onCancel: (() -> Void)? = nil

    @State private var showDobPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                rolePicker
                field("Full name", .fullName) {
                    TextField("Enter your full name", text: binding(\.fullName, .fullName))
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .disabled(model.nameLocked)
                }
                genderPicker
                dobField
                locationFields
                field("Email (optional)", .email) {
                    TextField("name@example.com", text: binding(\.email, .email))
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if model.form.role == .tenant {
                    field("Occupation", .occupation) {
                        TextField("Student, software engineer…", text: binding(\.occupation, .occupation))
                    }
                }
                if model.registrationRequired {
                    field("Referral code (optional)", .referralCode) {
                        TextField("Referral code", text: binding(\.referralCode, .referralCode))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                }

                if let m = model.message {
                    Text(m).font(.inter(13)).foregroundStyle(AppColors.error)
                }

                VStack(spacing: 12) {
                    if model.needsConsent && !model.editing {
                        PrimaryButton(title: "Back to login", systemImage: "chevron.left", action: onBackToLogin)
                    } else {
                        PrimaryButton(title: "Continue", enabled: model.canContinue, loading: model.saving) {
                            Task {
                                if case .saved(let user, let role) = await model.save() { onSaved(user, role) }
                            }
                        }
                    }
                    if model.skippable {
                        SecondaryButton(title: "Skip", enabled: !model.saving && !model.skipping) {
                            Task { if let d = await model.skip() { onSkipped(d) } }
                        }
                    }
                    if let onCancel {
                        Button("Cancel", action: onCancel).font(.inter(15, .medium)).tint(AppColors.body)
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .appBackground()
        .overlay(alignment: .bottom) {
            if model.locating {
                Label("Finding your location…", systemImage: "location.fill")
                    .font(.inter(13, .medium))
                    .foregroundStyle(AppColors.onToast)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(AppColors.toast))
                    .padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $model.askLocation) {
            PermissionSheet.location(
                onAllow: {
                    model.askLocation = false
                    Task { if await LocationHelper.shared.requestPermission() { await model.useLocation() } }
                },
                onNotNow: { model.askLocation = false })
        }
        .sheet(isPresented: $showDobPicker) { dobSheet }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            BrandTitle(size: 20)
            Text("Tell us about yourself").font(.jakarta(28)).foregroundStyle(AppColors.ink).padding(.top, 12)
            Text("A few quick details help us personalise SafeRent for you.")
                .font(.inter(15)).foregroundStyle(AppColors.body)
        }
    }

    private var rolePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("I am a")
            HStack(spacing: 12) {
                roleCard(.tenant, title: "Tenant", subtitle: "I'm looking to rent", icon: "person.fill")
                roleCard(.landlord, title: "Landlord", subtitle: "I own / manage homes", icon: "house.fill")
            }
            fieldError(.role)
        }
    }

    private func roleCard(_ role: UserRole, title: String, subtitle: String, icon: String) -> some View {
        let selected = model.form.role == role
        return Button {
            model.form.role = role
            model.set(.role)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon).foregroundStyle(selected ? AppColors.orangeText : AppColors.body)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? AppColors.orange : AppColors.muted)
                }
                Text(title).font(.inter(16, .medium)).foregroundStyle(AppColors.ink)
                Text(subtitle).font(.inter(12)).foregroundStyle(AppColors.body).multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(selected ? AppColors.orangeSoft : AppColors.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? AppColors.orange : AppColors.border, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var genderPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Gender")
            Picker("Gender", selection: Binding(
                get: { model.form.gender },
                set: { model.form.gender = $0; model.set(.gender) })) {
                if model.form.gender == nil { Text("Select").tag(Gender?.none) }
                ForEach(Gender.allCases) { g in Text(g.label).tag(Optional(g)) }
            }
            .pickerStyle(.menu)
            .tint(AppColors.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fieldBox(error: model.errors[.gender] != nil)
            fieldError(.gender)
        }
    }

    private var dobField: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Date of birth")
            Button { showDobPicker = true } label: {
                HStack {
                    Text(SimpleDate.parse(model.form.dateOfBirth)?.pretty ?? "DD MMM YYYY")
                        .font(.inter(16))
                        .foregroundStyle(model.form.dateOfBirth.isEmpty ? AppColors.muted : AppColors.ink)
                    Spacer()
                    Image(systemName: "calendar").foregroundStyle(AppColors.body)
                }
                .fieldBox(error: model.errors[.dateOfBirth] != nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pick date of birth")
            fieldError(.dateOfBirth)
        }
    }

    private var dobSheet: some View {
        NavigationStack {
            DatePicker("Date of birth",
                       selection: Binding(
                        get: { model.dobDate ?? model.maxDob },
                        set: { model.form.dateOfBirth = SimpleDate.from($0).iso; model.set(.dateOfBirth) }),
                       in: ...model.maxDob,
                       displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .padding()
                .navigationTitle("Date of birth")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            if model.form.dateOfBirth.isEmpty { model.form.dateOfBirth = SimpleDate.from(model.maxDob).iso }
                            showDobPicker = false
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showDobPicker = false } }
                }
        }
        .presentationDetents([.height(340)])
        .tint(AppColors.orange)
    }

    private var locationFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                label("Where do you live?")
                Spacer()
                Button {
                    let loc = LocationHelper.shared
                    if loc.isAllowed { Task { await model.useLocation() } }
                    else if loc.needsAsk { model.askLocation = true }
                    else { model.message = LocationError.denied.message }
                } label: {
                    Label("Use my location", systemImage: "location.fill").font(.inter(13, .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(AppColors.orangeText)
                .disabled(model.locating)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("City", text: binding(\.city, .city))
                        .textContentType(.addressCity)
                        .fieldBox(error: model.errors[.city] != nil)
                    fieldError(.city)
                }
                VStack(alignment: .leading, spacing: 6) {
                    TextField("State", text: binding(\.state, .state))
                        .textContentType(.addressState)
                        .fieldBox(error: model.errors[.state] != nil)
                    fieldError(.state)
                }
            }
        }
    }

    // MARK: Helpers

    private func field<Content: View>(_ title: String, _ f: UserProfileField, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label(title)
            content().fieldBox(error: model.errors[f] != nil)
            fieldError(f)
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
    }

    @ViewBuilder
    private func fieldError(_ f: UserProfileField) -> some View {
        if let e = model.errors[f] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
    }

    private func binding(_ key: WritableKeyPath<UserProfileForm, String>, _ f: UserProfileField) -> Binding<String> {
        Binding(get: { model.form[keyPath: key] }, set: { model.form[keyPath: key] = $0; model.set(f) })
    }
}

extension View {
    /// Rounded input box used by every form field.
    func fieldBox(error: Bool = false) -> some View {
        self
            .font(.inter(16))
            .foregroundStyle(AppColors.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 12).fill(AppColors.field))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(error ? AppColors.error : AppColors.border))
    }
}
