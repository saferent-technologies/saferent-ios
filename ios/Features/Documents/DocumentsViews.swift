//
//  DocumentsViews.swift
//  SafeRent
//
//  Tenant documents vault (encrypted on the server; share with the current landlord) and the
//  landlord's view of what a tenant shared for one lease (Android DocumentsScreen).
//

import SwiftUI
import UniformTypeIdentifiers

struct DocumentsView: View {
    @State private var vault: DocumentVault?
    @State private var error: String?
    @State private var snack: String?
    @State private var adding = false
    @State private var shareDoc: TenantDoc?
    @State private var deleteDoc: TenantDoc?
    @State private var viewing: TenantDoc?

    var body: some View {
        List {
            Section { Text(Str.docs_note_tenant).font(.inter(12)).foregroundStyle(AppColors.body) }
            if let error, vault == nil { ErrorRetryView(message: error) { Task { await load() } } }
            if let v = vault {
                if v.documents.isEmpty { Text(Str.docs_empty).foregroundStyle(AppColors.body) }
                ForEach(v.documents) { d in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(d.typeLabel).font(.inter(15, .medium))
                            Spacer()
                            StatusChip(text: d.shares.isEmpty ? Str.docs_private_chip : Str.docs_shared_chip, tone: d.shares.isEmpty ? .grey : .green)
                        }
                        Text(F(Str.docs_added_on, DateText.pretty(d.uploadedAt))).font(.inter(12)).foregroundStyle(AppColors.body)
                        ForEach(d.shares, id: \.leaseId) { s in Text(F(Str.docs_shared_with, s.landlordName)).font(.inter(12)).foregroundStyle(AppColors.body) }
                        HStack {
                            Button(Str.docs_view) { viewing = d }.buttonStyle(.bordered)
                            Button(Str.docs_share) { shareDoc = d }.buttonStyle(.bordered)
                            Spacer()
                            Button(Str.docs_delete, role: .destructive) { deleteDoc = d }.buttonStyle(.bordered)
                        }
                        .controlSize(.small).tint(AppColors.orangeText)
                    }
                }
            } else if error == nil { ProgressView() }
        }
        .navigationTitle(Str.docs_title)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel(Str.docs_add).disabled(vault == nil) } }
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
        .sheet(isPresented: $adding) { if let v = vault { AddDocumentSheet(types: v.types) { nv in vault = nv; adding = false; snack = Str.docs_uploaded } } }
        .sheet(item: $shareDoc) { d in shareSheet(d) }
        .sheet(item: $viewing) { d in DocumentPagesView(doc: d) }
        .confirmationDialog(F(Str.docs_delete_title, deleteDoc?.typeLabel ?? ""), isPresented: Binding(get: { deleteDoc != nil }, set: { if !$0 { deleteDoc = nil } }), titleVisibility: .visible) {
            Button(Str.docs_delete, role: .destructive) { if let d = deleteDoc { Task { await apply(DocumentsRepository.shared.delete(d.id), Str.docs_deleted) } } }
        } message: { Text(Str.docs_delete_body) }
    }

    private func shareSheet(_ d: TenantDoc) -> some View {
        NavigationStack {
            List {
                Text(Str.docs_share_body).font(.inter(12)).foregroundStyle(AppColors.body)
                if vault?.leases.isEmpty ?? true { Text(Str.docs_no_lease).foregroundStyle(AppColors.body) }
                ForEach(vault?.leases ?? []) { l in
                    let shared = (vault?.documents.first { $0.id == d.id }?.shares ?? []).contains { $0.leaseId == l.leaseId }
                    Toggle(isOn: Binding(get: { shared }, set: { on in
                        Task { await apply(on ? DocumentsRepository.shared.share(d.id, leaseId: l.leaseId) : DocumentsRepository.shared.unshare(d.id, leaseId: l.leaseId), nil) }
                    })) {
                        VStack(alignment: .leading) { Text(l.landlordName).font(.inter(14, .medium)); Text([l.propertyTitle, l.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body) }
                    }
                    .tint(AppColors.orange)
                }
            }
            .navigationTitle(F(Str.docs_share_title, d.typeLabel))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.ok) { shareDoc = nil } } }
        }
    }

    private func load() async {
        switch await DocumentsRepository.shared.vault() { case .success(let v): vault = v; error = nil; case .failure(let e): error = e.shown }
    }
    private func apply(_ r: Result<DocumentVault, AppError>, _ ok: String?) async {
        switch r { case .success(let v): vault = v; if let ok { snack = ok }; case .failure(let e): snack = e.shown }
    }
}

private struct AddDocumentSheet: View {
    let types: [DocType]
    let onDone: (DocumentVault) -> Void
    @State private var type = ""
    @State private var pages: [Data] = []
    @State private var pdf: Data?
    @State private var camera = false
    @State private var pickPdf = false
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var needed: Int { types.first { $0.key == type }?.pages ?? 1 }

    var body: some View {
        NavigationStack {
            Form {
                Picker(Str.docs_type, selection: $type) { Text(Str.inv_choose).tag(""); ForEach(types) { Text($0.label).tag($0.key) } }
                if !type.isEmpty {
                    Section(needed > 1 ? Str.docs_photos_front_back : Str.docs_photos_one) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                            HStack { if let img = UIImage(data: p) { Image(uiImage: img).resizable().scaledToFit().frame(height: 80) }; Spacer(); Button(role: .destructive) { pages.remove(at: i) } label: { Image(systemName: "trash") } }
                        }
                        if pages.count < needed && pdf == nil { Button { camera = true } label: { Label(Str.add_property_take_photo, systemImage: "camera") } }
                    }
                    Section(Str.docs_or_pdf) {
                        Button(pdf == nil ? Str.docs_pick_pdf : Str.docs_change_pdf) { pickPdf = true }
                        if pdf != nil { Label(Str.docs_pdf, systemImage: "doc.fill") }
                    }
                }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.docs_add)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.docs_upload) {
                        Task {
                            busy = true
                            let r = await DocumentsRepository.shared.upload(type: type, pages: pages, pdf: pdf)
                            busy = false
                            switch r { case .success(let v): onDone(v); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(busy || type.isEmpty || (pdf == nil && pages.count < needed))
                }
            }
            .camera(isPresented: $camera) { d in pages.append(d) }
            .fileImporter(isPresented: $pickPdf, allowedContentTypes: [.pdf]) { r in
                guard case .success(let url) = r else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: url), d.starts(with: Array("%PDF".utf8)) else { error = Str.docs_pdf_unreadable; return }
                if d.count > 10 * 1024 * 1024 { error = Str.docs_pdf_too_big; return }
                pdf = d; pages = []; error = nil
            }
        }
    }
}

/// Pages of one document (images or PDF), loaded with the sign-in token, never saved to the phone.
struct DocumentPagesView: View {
    let doc: TenantDoc
    @State private var loaded: [(String, Data)] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if loaded.isEmpty { ProgressView().padding(40) }
                    ForEach(Array(loaded.enumerated()), id: \.offset) { _, p in
                        if p.0.contains("pdf") || p.1.starts(with: Array("%PDF".utf8)) { PDFKitView(data: p.1).frame(height: 520) }
                        else if let img = UIImage(data: p.1) { Image(uiImage: img).resizable().scaledToFit() }
                    }
                }
                .padding()
            }
            .navigationTitle(doc.typeLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.ok) { dismiss() } } }
            .task {
                for p in doc.pages { if let d = await APIClient.shared.fileData(p.url) { loaded.append((p.mimeType, d)) } }
            }
        }
    }
}

/// Landlord: documents a tenant shared for this lease (view only).
struct SharedDocumentsView: View {
    let leaseId: String
    @State private var docs: [TenantDoc] = []
    @State private var tenant = ""
    @State private var error: String?
    @State private var loaded = false
    @State private var viewing: TenantDoc?

    var body: some View {
        List {
            Section { Text(Str.docs_note_landlord).font(.inter(12)).foregroundStyle(AppColors.body) }
            if let error { Text(error).foregroundStyle(AppColors.error) }
            else if loaded && docs.isEmpty { Text(Str.docs_none_shared).foregroundStyle(AppColors.body) }
            ForEach(docs) { d in
                Button { viewing = d } label: {
                    VStack(alignment: .leading) {
                        Text(d.typeLabel).font(.inter(15, .medium))
                        if !tenant.isEmpty { Text(F(Str.docs_shared_by, tenant)).font(.inter(12)).foregroundStyle(AppColors.body) }
                    }
                }
            }
        }
        .navigationTitle(Str.docs_shared_title)
        .task {
            switch await DocumentsRepository.shared.shared(leaseId: leaseId) {
            case .success(let v): docs = v.docs; tenant = v.tenant
            case .failure(let e): error = e.httpCode == 403 || e.httpCode == 410 ? Str.docs_access_ended : e.shown
            }
            loaded = true
        }
        .sheet(item: $viewing) { DocumentPagesView(doc: $0) }
    }
}
