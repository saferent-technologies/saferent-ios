//
//  KycView.swift
//  SafeRent
//
//  Owner verification (Android KycScreen): DigiLocker (in a secure browser) or an ID upload
//  (Aadhaar offline ZIP / e-Aadhaar PDF / PAN / passport with live photos), a live selfie, submit.
//  Numbers, share codes and passwords are never logged or kept.
//

import SwiftUI
import AuthenticationServices
import UniformTypeIdentifiers

@Observable
final class KycModel {
    var status: KycStatus?
    var error: String?
    var busy = false
    var snack: String?
    var tutorials: [KycTutorial] = []

    func load() async {
        switch await KycRepository.shared.status() { case .success(let s): status = s; error = nil; case .failure(let e): error = e.shown }
        if tutorials.isEmpty, case .success(let t) = await KycRepository.shared.tutorials() { tutorials = t }
    }

    func run(_ r: Result<String, AppError>) async {
        switch r { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }
}

struct KycView: View {
    @State private var model = KycModel()
    @State private var idType: IdDocType?
    @State private var selfie = false
    @State private var session: ASWebAuthenticationSession?
    @State private var context = WebAuthContext()
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if let e = model.error, model.status == nil { ErrorRetryView(message: e) { Task { await model.load() } } }
            if let s = model.status {
                Section {
                    if s.isApproved { Label(Str.kyc_verified, systemImage: "checkmark.seal.fill").foregroundStyle(AppColors.green) }
                    else if s.isSubmitted {
                        Label(Str.kyc_under_review, systemImage: "hourglass").foregroundStyle(AppColors.amber)
                        Text(Str.kyc_review_time).font(.inter(12)).foregroundStyle(AppColors.body)
                        if let at = s.submittedAt { Text(F(Str.kyc_submitted_on, DateText.pretty(at))).font(.inter(12)).foregroundStyle(AppColors.body) }
                    } else if s.isRejected {
                        Label(Str.kyc_rejected, systemImage: "exclamationmark.triangle.fill").foregroundStyle(AppColors.error)
                        Text(s.note ?? Str.kyc_rejected_body).font(.inter(13))
                    } else {
                        Text(Str.kyc_intro_title).font(.inter(16, .medium))
                        Text(Str.kyc_intro_body).font(.inter(13)).foregroundStyle(AppColors.body)
                    }
                }
                if !s.isApproved {
                    Section(Str.kyc_step_id) {
                        if let id = s.identity {
                            Text(id.name).font(.inter(15, .medium))
                            if !id.aadhaarLast4.isEmpty { Text(F(Str.kyc_aadhaar_last4, id.aadhaarLast4)).font(.inter(12)).foregroundStyle(AppColors.body) }
                            if id.nameMatch == "MISMATCH" { Text(Str.kyc_name_mismatch).font(.inter(12)).foregroundStyle(AppColors.error) }
                            else if id.nameMatch == "PARTIAL" { Text(Str.kyc_name_partial).font(.inter(12)).foregroundStyle(AppColors.amber) }
                            if id.test { StatusChip(text: Str.kyc_test_mode, tone: .amber) }
                        } else {
                            Text(Str.kyc_id_body).font(.inter(13)).foregroundStyle(AppColors.body)
                        }
                        if s.canEdit || s.identity == nil {
                            if !s.digiLockerOff {
                                Button { Task { await digiLocker() } } label: { Label(s.identity == nil ? Str.kyc_verify_digilocker : Str.kyc_redo, systemImage: "lock.shield") }
                                Text(Str.kyc_digilocker_body).font(.inter(11)).foregroundStyle(AppColors.body)
                            }
                            Menu(s.identity == nil ? Str.kyc_choose_id : Str.kyc_change_id) {
                                ForEach(IdDocType.allCases.filter { s.allows($0) }, id: \.self) { t in Button(label(t)) { idType = t } }
                            }
                        }
                    }
                    Section(Str.kyc_step_selfie) {
                        Text(Str.kyc_selfie_body).font(.inter(13)).foregroundStyle(AppColors.body)
                        Button { selfie = true } label: { Label(s.selfie ? Str.kyc_retake_selfie : Str.kyc_take_selfie, systemImage: s.selfie ? "checkmark.circle.fill" : "person.crop.circle") }
                    }
                    Section(Str.kyc_step_submit) {
                        Text(Str.kyc_submit_body).font(.inter(13)).foregroundStyle(AppColors.body)
                        Button(Str.kyc_submit) { Task { model.busy = true; await model.run(await KycRepository.shared.submit()); model.busy = false } }
                            .disabled(!s.canSubmit || model.busy)
                    }
                }
                if !s.properties.isEmpty {
                    Section(Str.kyc_properties) {
                        ForEach(s.properties) { p in
                            HStack {
                                VStack(alignment: .leading) { Text(p.title).font(.inter(14, .medium)); Text(p.code).font(.inter(12)).foregroundStyle(AppColors.body) }
                                Spacer()
                                StatusChip(text: ownershipLabel(p.ownership), tone: p.ownership == "VERIFIED" ? .green : (p.ownership == "REJECTED" ? .red : .amber))
                            }
                        }
                    }
                }
                if !model.tutorials.isEmpty {
                    Section(Str.kyc_tutorial) {
                        ForEach(model.tutorials) { t in
                            Button { if let u = URL(string: t.url) { openURL(u) } } label: {
                                Label(t.title, systemImage: t.type == "VIDEO" ? "play.rectangle" : (t.type == "PDF" ? "doc.richtext" : "photo"))
                            }
                        }
                    }
                }
                Section { Text(Str.kyc_privacy_note).font(.inter(11)).foregroundStyle(AppColors.body) }
            } else if model.error == nil { ProgressView() }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.kyc_title)
        .refreshable { await model.load() }
        .task { await model.load() }
        .snackbar($model.snack)
        .sheet(item: $idType) { t in IdUploadSheet(type: t) { m in idType = nil; model.snack = m.nilIfEmpty; Task { await model.load() } } }
        .camera(isPresented: $selfie) { d in Task { await model.run(await KycRepository.shared.uploadSelfie(d)) } }
    }

    private func label(_ t: IdDocType) -> String {
        switch t { case .aadhaarXml: return Str.kyc_id_aadhaar_xml; case .eaadhaarPdf: return Str.kyc_id_eaadhaar; case .pan: return Str.kyc_id_pan; case .passport: return Str.kyc_id_passport }
    }
    private func ownershipLabel(_ o: String) -> String {
        switch o { case "VERIFIED": return Str.kyc_own_verified; case "PENDING": return Str.kyc_own_pending; case "REJECTED": return Str.kyc_own_rejected; default: return Str.kyc_own_missing }
    }

    /// DigiLocker in a secure in-app browser; it returns to saferent://… or our /app/kyc/return page.
    private func digiLocker() async {
        guard case .success(let start) = await KycRepository.shared.startDigiLocker(), let url = URL(string: start.url) else {
            model.snack = Str.kyc_no_browser; return
        }
        let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "saferent") { cb, err in
            let items = cb.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            let success = items.first { $0.name == "success" }?.value.flatMap { $0.lowercased() == "true" ? true : ($0.lowercased() == "false" ? false : nil) }
            let msg = items.first { $0.name == "errMessage" }?.value
            Task { @MainActor in
                if err != nil && cb == nil { await model.load(); return }
                await model.run(await KycRepository.shared.completeDigiLocker(sessionId: start.sessionId, success: success, error: msg))
            }
        }
        s.presentationContextProvider = context
        s.prefersEphemeralWebBrowserSession = true
        session = s
        s.start()
    }
}

final class WebAuthContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}

extension IdDocType: Identifiable { var id: String { rawValue } }

private struct IdUploadSheet: View {
    let type: IdDocType
    let onDone: (String) -> Void
    @State private var number = ""
    @State private var secret = ""
    @State private var file: Data?
    @State private var front: Data?
    @State private var back: Data?
    @State private var pickFile = false
    @State private var camFront = false
    @State private var camBack = false
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var complete: Bool {
        switch type {
        case .aadhaarXml, .eaadhaarPdf: return file != nil && IdRules.secretOk(type, secret)
        case .pan: return IdRules.numberOk(type, number) && front != nil
        case .passport: return IdRules.numberOk(type, number) && front != nil && back != nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(howTo).font(.inter(12)).foregroundStyle(AppColors.body)
                if type.needsFile {
                    Button(file == nil ? (type == .aadhaarXml ? Str.kyc_pick_zip : Str.kyc_pick_pdf) : Str.kyc_file_chosen) { pickFile = true }
                    SecureField(type == .aadhaarXml ? Str.kyc_share_code : Str.kyc_pdf_password, text: $secret)
                        .keyboardType(type == .aadhaarXml ? .numberPad : .default)
                    Text(type == .aadhaarXml ? Str.kyc_share_code_hint : Str.kyc_pdf_password_hint).font(.inter(11)).foregroundStyle(AppColors.body)
                } else {
                    TextField(type == .pan ? Str.kyc_pan_hint : Str.kyc_passport_hint, text: Binding(get: { number }, set: { number = IdRules.cleanNumber(type, $0) }))
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button(front == nil ? (type == .pan ? Str.kyc_photo_pan : Str.kyc_photo_passport_front) : Str.kyc_photo_taken) { camFront = true }
                    if type == .passport { Button(back == nil ? Str.kyc_photo_passport_back : Str.kyc_photo_taken) { camBack = true } }
                }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.kyc_upload_id)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.kyc_upload_id) {
                        Task {
                            busy = true
                            let r = await KycRepository.shared.uploadIdentity(type: type, number: number, secret: secret, file: file, front: front, back: back)
                            busy = false
                            secret = ""
                            switch r { case .success(let m): onDone(m); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(!complete || busy)
                }
            }
            .camera(isPresented: $camFront) { front = $0 }
            .camera(isPresented: $camBack) { back = $0 }
            .fileImporter(isPresented: $pickFile, allowedContentTypes: type == .aadhaarXml ? [.zip] : [.pdf]) { r in
                guard case .success(let url) = r else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.lowercased()
                if type == .aadhaarXml && ext != "zip" { error = Str.kyc_wrong_zip; return }
                if type == .eaadhaarPdf && ext != "pdf" { error = Str.kyc_wrong_pdf; return }
                file = try? Data(contentsOf: url); error = nil
            }
        }
    }

    private var howTo: String {
        switch type { case .aadhaarXml: return Str.kyc_howto_xml; case .eaadhaarPdf: return Str.kyc_howto_eaadhaar; case .pan: return Str.kyc_howto_pan; case .passport: return Str.kyc_howto_passport }
    }
}
