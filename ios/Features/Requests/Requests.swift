//
//  Requests.swift
//  SafeRent
//
//  Maintenance / service / complaint requests (Android Requests.kt, RequestsRepositoryImpl,
//  RequestsScreen, RequestWork): raise with photos / videos, updates, technician and cost, who paid,
//  invoices, reminders, resolve / reopen / withdraw.
//

import SwiftUI
import Observation
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

// MARK: - Model

struct RequestType: Equatable, Identifiable { var key: String; var label: String; var categories: [(String, String)]; var id: String { key }
    static func == (a: RequestType, b: RequestType) -> Bool { a.key == b.key }
}
struct RequestOptions { var types: [RequestType] = []; var priorities = ["LOW", "MEDIUM", "HIGH", "URGENT"]; var landlordStatuses: [(String, String)] = [] }

struct RequestPhoto: Equatable, Identifiable { var id: String; var url: String; var updateId: String?; var byTenant = false; var createdAt = ""; var kind = "PHOTO"; var mimeType = ""
    var isVideo: Bool { kind == "VIDEO" || mimeType.hasPrefix("video/") }
}
struct RequestInvoice: Equatable, Identifiable { var id: String; var url: String; var mimeType = ""; var byTenant = false; var createdAt = ""; var isPdf: Bool { mimeType == "application/pdf" } }
struct RequestTechnician: Equatable { var name: String; var phone: String?; var onSafeRent = false }
struct RequestEvent: Equatable, Identifiable { var id: String; var kind: String; var byRole = "", byName = "", toStatusLabel = "", remark = ""; var photoIds: [String] = []; var at = "" }
struct RequestCan: Equatable { var update = false, remind = false, resolve = false, reopen = false, cancel = false, addPhotos = false, addInvoice = false }

struct ServiceRequest: Equatable, Identifiable {
    var id: String
    var type = "", typeLabel = "", category = "", categoryLabel = "", title = "", description = "", priority = "MEDIUM", status = "OPEN", statusLabel = "", lastRemark = ""
    var propertyTitle = "", propertyPlace = "", place = "", leaseId = "", raisedByName = ""
    var photos: [RequestPhoto] = []
    var invoices: [RequestInvoice] = []
    var technician: RequestTechnician?
    var estimatedCost: Double?, actualCost: Double?
    var paidBy: String?, workStartedAt: String?, completedAt: String?
    var timeline: [RequestEvent] = []
    var createdAt = "", updatedAt = ""
    var lastReminderAt: String?
    var needsAction = false
    var can = RequestCan()
    var isOpen: Bool { ["OPEN", "IN_PROGRESS", "ASSIGNED", "ACCEPTED"].contains(status) }

    static func from(_ o: JSON) -> ServiceRequest {
        let prop = o.obj("property"), c = o.obj("can")
        func f(_ k: String) -> Bool { c?.bool(k) ?? false }
        return ServiceRequest(
            id: o.text("id"), type: o.text("type").uppercased(), typeLabel: o.text("typeLabel"), category: o.text("category").uppercased(), categoryLabel: o.text("categoryLabel"),
            title: o.text("title"), description: o.text("description"), priority: (o.textOrNil("priority") ?? "MEDIUM").uppercased(), status: (o.textOrNil("status") ?? "OPEN").uppercased(),
            statusLabel: o.text("statusLabel"), lastRemark: o.text("lastRemark"), propertyTitle: prop?.text("title") ?? "",
            propertyPlace: [prop?.text("locality") ?? "", prop?.text("city") ?? ""].filter { !$0.isEmpty }.joined(separator: ", "),
            place: o.text("place"), leaseId: o.text("leaseId"), raisedByName: o.obj("raisedBy")?.text("fullName") ?? "",
            photos: o.arrayAt("photos").compactMap { p in p.textOrNil("id").map { RequestPhoto(id: $0, url: p.textOrNil("url") ?? "/api/v1/files/maintenance-photos/\($0)", updateId: p.textOrNil("updateId"), byTenant: p.bool("byTenant"), createdAt: p.text("createdAt"), kind: (p.textOrNil("kind") ?? "PHOTO").uppercased(), mimeType: p.text("mimeType").lowercased()) } },
            invoices: o.arrayAt("invoices").compactMap { p in p.textOrNil("id").map { RequestInvoice(id: $0, url: p.textOrNil("url") ?? "/api/v1/files/maintenance-photos/\($0)", mimeType: p.text("mimeType").lowercased(), byTenant: p.bool("byTenant"), createdAt: p.text("createdAt")) } },
            technician: o.obj("technician").flatMap { t in t.textOrNil("name").map { RequestTechnician(name: $0, phone: t.textOrNil("phone"), onSafeRent: t.bool("onSafeRent")) } },
            estimatedCost: o.double("estimatedCost"), actualCost: o.double("actualCost"), paidBy: o.textOrNil("paidBy")?.uppercased(),
            workStartedAt: o.textOrNil("workStartedAt"), completedAt: o.textOrNil("completedAt"),
            timeline: o.arrayAt("timeline").map { e in RequestEvent(id: e.text("id"), kind: e.text("kind").uppercased(), byRole: e.obj("by")?.text("role").uppercased() ?? "", byName: e.obj("by")?.text("fullName") ?? "", toStatusLabel: e.text("toStatusLabel"), remark: e.text("remark"), photoIds: (e["photoIds"]?.array ?? []).map(enumText), at: e.text("at")) },
            createdAt: o.text("createdAt"), updatedAt: o.text("updatedAt"), lastReminderAt: o.textOrNil("lastReminderAt"), needsAction: o.bool("needsAction"),
            can: RequestCan(update: f("update"), remind: f("remind"), resolve: f("resolve"), reopen: f("reopen"), cancel: f("cancel"), addPhotos: f("addPhotos"), addInvoice: f("addInvoice")))
    }
    static func of(_ d: JSON) -> ServiceRequest? {
        if let r = d.obj("request") { return from(r) }
        return d.textOrNil("id") != nil ? from(d) : nil
    }
}

enum RequestTab: String, CaseIterable { case needsAction = "NEEDS_ACTION", active = "ACTIVE", resolved = "RESOLVED", all = "ALL"
    var label: String { switch self { case .needsAction: return Str.req_tab_needs_action; case .active: return Str.req_tab_active; case .resolved: return Str.req_tab_resolved; case .all: return Str.filter_all } }
}

/// One file for a request upload.
enum UploadFile { case jpeg(Data), pdf(Data), mp4(Data)
    func part(_ i: Int) -> (field: String, filename: String, mime: String, data: Data) {
        switch self {
        case .jpeg(let d): return ("files", "photo-\(i).jpg", "image/jpeg", d)
        case .pdf(let d): return ("files", "receipt-\(i).pdf", "application/pdf", d)
        case .mp4(let d): return ("files", "video-\(i).mp4", "video/mp4", d)
        }
    }
    var isVideo: Bool { if case .mp4 = self { return true }; return false }
}

enum RequestRules {
    static let descriptionMin = 10, descriptionMax = 3000, remarkMin = 5, maxFiles = 10, maxVideos = 2
    static let costMax = 10_000_000.0
    static let paidBy = ["OWNER", "TENANT", "SHARED", "NO_COST"]
    /// nil = empty; .nan = invalid.
    static func cost(_ t: String) -> Double? {
        let s = t.replacingOccurrences(of: ",", with: "").trimmed
        if s.isEmpty { return nil }
        guard let v = Double(s) else { return .nan }
        let twoDecimals = !s.contains(".") || s.split(separator: ".").last!.count <= 2
        return v < 0 || v > costMax || !twoDecimals ? .nan : v
    }
    static func costText(_ v: Double?) -> String { v.map { Money.plain($0) } ?? "" }
    static func phoneOk(_ t: String) -> Bool {
        let d = t.filter { $0.isNumber || $0 == "+" }
        if d.isEmpty { return true }
        var digits = d.hasPrefix("+") ? String(d.dropFirst()) : d
        if digits.count == 12 && digits.hasPrefix("91") { digits = String(digits.dropFirst(2)) } else if digits.hasPrefix("0") { digits = String(digits.dropFirst()) }
        return digits.count == 10 && digits.allSatisfy(\.isNumber)
    }
    static func phoneForApi(_ t: String) -> String? {
        var d = t.filter(\.isNumber)
        if d.isEmpty { return nil }
        if d.count == 12 && d.hasPrefix("91") { d = String(d.dropFirst(2)) } else if d.count == 11 && d.hasPrefix("0") { d = String(d.dropFirst()) }
        return "+91" + d
    }
    static func resolveProblem(_ paidBy: String?, _ amount: String, payerRequired: Bool = true) -> String? {
        guard let p = paidBy else { return payerRequired || !amount.trimmed.isEmpty ? Str.req_err_no_payer : nil }
        let v = cost(amount)
        if let v, v.isNaN { return Str.req_err_amount }
        if p == "NO_COST" { return (v ?? 0) > 0 ? Str.req_err_no_cost_amount : nil }
        if let v, v <= 0 { return Str.req_err_amount }
        return nil
    }
    static func resolveAmount(_ paidBy: String?, _ amount: String) -> Double? {
        guard let p = paidBy, p != "NO_COST", let v = cost(amount), !v.isNaN, v > 0 else { return nil }
        return v
    }
    static func descriptionOk(_ t: String) -> Bool { (descriptionMin...descriptionMax).contains(t.trimmed.count) }
}

final class RequestsRepository {
    static let shared = RequestsRepository()
    private let api = APIClient.shared
    private var options: RequestOptions?

    func loadOptions() async -> Result<RequestOptions, AppError> {
        if let options { return .success(options) }
        let r = Repo.call(await api.send("GET requests/options", "GET", "api/v1/requests/options")) { r -> RequestOptions? in
            let o = r.data
            return RequestOptions(types: o.arrayAt("types").compactMap { t in t.textOrNil("key").map { k in RequestType(key: k, label: t.textOrNil("label") ?? k, categories: t.arrayAt("categories").compactMap { c in c.textOrNil("key").map { ($0, c.textOrNil("label") ?? $0) } }) } },
                                  priorities: (o["priorities"]?.array ?? []).map(enumText).filter { !$0.isEmpty }.nilIfEmptyArray ?? ["LOW", "MEDIUM", "HIGH", "URGENT"],
                                  landlordStatuses: o.arrayAt("landlordStatuses").compactMap { s in s.textOrNil("key").map { ($0, s.textOrNil("label") ?? $0) } })
        }
        if case .success(let o) = r { options = o }
        return r
    }
    func list(tab: RequestTab, landlord: Bool, page: Int) async -> Result<(items: [ServiceRequest], hasMore: Bool, needsAction: Int), AppError> {
        Repo.call(await api.send("GET requests", "GET", "api/v1/requests", query: ["status": tab == .all ? nil : tab.rawValue, "role": landlord ? "landlord" : "tenant", "page": String(page), "pageSize": "20"], noCache: true)) { r in
            let p = r.meta.int("page", page)
            return (r.data.arrayAt("items", "requests").map { ServiceRequest.from($0) }, p < r.meta.int("totalPages", p), r.meta.int("needsAction", 0))
        }
    }
    func detail(_ id: String) async -> Result<ServiceRequest, AppError> { Repo.call(await api.send("GET request", "GET", "api/v1/requests/\(id)", noCache: true)) { ServiceRequest.of($0.data) } }

    private func action(_ r: Result<APIResponse, AppError>) -> Result<(String, ServiceRequest?), AppError> {
        switch r { case .success(let x): return .success((x.message, ServiceRequest.of(x.data))); case .failure(let e): return .failure(e.withFieldIssues()) }
    }
    func create(type: String, category: String, description: String, priority: String, leaseId: String?, files: [UploadFile]) async -> Result<(String, ServiceRequest?), AppError> {
        var fields = ["type": type, "category": category, "description": description.trimmed, "priority": priority]
        if let l = leaseId { fields["leaseId"] = l }
        return action(await api.upload("POST requests", "api/v1/requests", fields: fields, files: files.enumerated().map { $0.element.part($0.offset) }, timeout: 600))
    }
    func remind(_ id: String) async -> Result<(String, ServiceRequest?), AppError> { action(await api.send("POST request/remind", "POST", "api/v1/requests/\(id)/remind", body: .object([:]))) }
    func cancel(_ id: String, remark: String) async -> Result<(String, ServiceRequest?), AppError> {
        action(await api.send("POST request/cancel", "POST", "api/v1/requests/\(id)/cancel", body: JSON(any: remark.trimmed.isEmpty ? [:] : ["remark": remark.trimmed])))
    }
    func reopen(_ id: String, remark: String, files: [UploadFile]) async -> Result<(String, ServiceRequest?), AppError> {
        action(await api.upload("POST request/reopen", "api/v1/requests/\(id)/reopen", fields: ["remark": remark.trimmed], files: files.enumerated().map { $0.element.part($0.offset) }, timeout: 600))
    }
    func addPhotos(_ id: String, files: [UploadFile]) async -> Result<(String, ServiceRequest?), AppError> {
        action(await api.upload("POST request/photos", "api/v1/requests/\(id)/photos", files: files.enumerated().map { $0.element.part($0.offset) }, timeout: 600))
    }
    func addInvoice(_ id: String, files: [UploadFile]) async -> Result<(String, ServiceRequest?), AppError> {
        action(await api.upload("POST request/invoice", "api/v1/requests/\(id)/invoice", files: files.enumerated().map { $0.element.part($0.offset) }))
    }
    func resolve(_ id: String, paidBy: String?, cost: Double?, remark: String, receipts: [UploadFile]) async -> Result<(String, ServiceRequest?), AppError> {
        var b: [String: Any] = [:]
        if let p = paidBy { b["paidBy"] = p }
        if let c = cost { b["actualCost"] = c.truncatingRemainder(dividingBy: 1) == 0 ? Int(c) as Any : c }
        if !remark.trimmed.isEmpty { b["remark"] = remark.trimmed }
        if receipts.isEmpty { return action(await api.send("POST request/resolve", "POST", "api/v1/requests/\(id)/resolve", body: JSON(any: b))) }
        return action(await api.upload("POST request/resolve", "api/v1/requests/\(id)/resolve", fields: b.mapValues { "\($0)" }, files: receipts.enumerated().map { $0.element.part($0.offset) }))
    }
    struct Update { var status: String?; var remark = ""; var sendWork = false; var technicianName: String?; var technicianPhone: String?; var estimatedCost: Double?; var workStartDate: String?; var paidBy: String?; var actualCost: Double? }
    func update(_ id: String, _ u: Update, files: [UploadFile] = []) async -> Result<(String, ServiceRequest?), AppError> {
        var b: [String: Any] = [:]
        if let s = u.status { b["status"] = s }
        if !u.remark.trimmed.isEmpty { b["remark"] = u.remark.trimmed }
        if u.sendWork {
            b["technicianName"] = u.technicianName?.trimmed.nilIfEmpty ?? NSNull()
            b["technicianPhone"] = u.technicianPhone?.nilIfEmpty ?? NSNull()
            b["estimatedCost"] = u.estimatedCost.map { $0 as Any } ?? NSNull()
            b["workStartDate"] = u.workStartDate?.nilIfEmpty ?? NSNull()
        } else if let w = u.workStartDate { b["workStartDate"] = w }
        if u.status == "RESOLVED" { if let p = u.paidBy { b["paidBy"] = p }; if let c = u.actualCost { b["actualCost"] = c } }
        if files.isEmpty { return action(await api.send("POST request/update", "POST", "api/v1/requests/\(id)/update", body: JSON(any: b))) }
        return action(await api.upload("POST request/update", "api/v1/requests/\(id)/update", fields: b.mapValues { $0 is NSNull ? "" : "\($0)" }, files: files.enumerated().map { $0.element.part($0.offset) }, timeout: 600))
    }
}

extension Array { var nilIfEmptyArray: Self? { isEmpty ? nil : self } }

// MARK: - Screens

struct RequestsView: View {
    let landlord: Bool
    var leaseId: String? = nil
    @State private var tab: RequestTab = .all
    @State private var items: [ServiceRequest] = []
    @State private var page = 1
    @State private var more = false
    @State private var loading = true
    @State private var error: String?
    @State private var raise = false

    var body: some View {
        List {
            SegmentTabs(selection: $tab, items: (landlord ? [RequestTab.all, .needsAction, .active, .resolved] : [.all, .active, .resolved]).map { ($0, $0.label) })
                .listRowBackground(Color.clear)
            if loading && items.isEmpty { ProgressView() }
            else if let error { ErrorRetryView(message: error) { Task { await load(1) } } }
            else if items.isEmpty { Text(Str.req_empty).foregroundStyle(AppColors.body) }
            ForEach(items) { r in
                NavigationLink(value: RequestRoute.detail(r.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(r.categoryLabel.isEmpty ? r.typeLabel : r.categoryLabel).font(.inter(15, .medium))
                            Spacer()
                            StatusChip(text: r.statusLabel.isEmpty ? humanize(r.status) : r.statusLabel, tone: r.isOpen ? (r.needsAction ? .red : .amber) : .green)
                        }
                        Text(r.description).font(.inter(13)).foregroundStyle(AppColors.body).fixedSize(horizontal: false, vertical: true)
                        Text([r.propertyTitle, r.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                        Text(F(Str.req_updated, DateText.dateTime(r.updatedAt.isEmpty ? r.createdAt : r.updatedAt))).font(.inter(11)).foregroundStyle(AppColors.body)
                    }
                }
                .onAppear { if r.id == items.last?.id && more { Task { await load(page + 1) } } }
            }
        }
        .navigationTitle(landlord ? Str.req_title_landlord : Str.req_title_tenant)
        .toolbar { if !landlord { ToolbarItem(placement: .topBarTrailing) { Button { raise = true } label: { Image(systemName: "plus") }.accessibilityLabel(Str.req_raise_title) } } }
        .refreshable { await load(1) }
        .task(id: tab) { await load(1) }
        .sheet(isPresented: $raise) { RaiseRequestView(leaseId: leaseId) { raise = false; Task { await load(1) } } }
        .navigationDestination(for: RequestRoute.self) { r in if case .detail(let id) = r { RequestDetailView(id: id, landlord: landlord) } }
    }

    private func load(_ p: Int) async {
        loading = true
        let r = await RequestsRepository.shared.list(tab: tab, landlord: landlord, page: p)
        loading = false
        switch r {
        case .success(let v): items = p == 1 ? v.items : items + v.items; page = p; more = v.hasMore; error = nil
        case .failure(let e): if p == 1 { error = e.shown }
        }
    }
}

enum RequestRoute: Hashable { case detail(String) }

/// Picks photos / videos (gallery) or takes them (camera) for a request.
struct MediaPicker: View {
    @Binding var files: [UploadFile]
    var allowPdf = false
    @State private var items: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var video = false
    @State private var pickPdf = false
    @State private var note: String?
    @State private var preparing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    Button { camera = true } label: { Label(Str.req_photo, systemImage: "camera") }
                    if !allowPdf { Button { video = true } label: { Label(Str.req_video, systemImage: "video") } }
                } label: { Label(Str.req_camera, systemImage: "camera.fill") }
                PhotosPicker(selection: $items, maxSelectionCount: RequestRules.maxFiles, matching: allowPdf ? .images : .any(of: [.images, .videos])) { Label(Str.req_gallery, systemImage: "photo.on.rectangle") }
                if allowPdf { Button { pickPdf = true } label: { Label(Str.req_pdf, systemImage: "doc") } }
            }
            .buttonStyle(.bordered).tint(AppColors.orangeText).controlSize(.small)
            if preparing { ProgressView(Str.req_preparing_video) }
            if !files.isEmpty {
                Text("\(files.count) / \(RequestRules.maxFiles)").font(.inter(12)).foregroundStyle(AppColors.body)
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                            ZStack(alignment: .topTrailing) {
                                thumb(f).frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 8))
                                Button { files.remove(at: i) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.6)) }
                            }
                        }
                    }
                }
            }
            if let note { Text(note).font(.inter(12)).foregroundStyle(AppColors.error) }
            if !allowPdf { Text(Str.req_media_hint).font(.inter(11)).foregroundStyle(AppColors.body) }
        }
        .camera(isPresented: $camera) { add(.jpeg($0)) }
        .camera(isPresented: $video, mode: .video(maxSeconds: 60), onPhoto: { _ in }, onVideo: { url, _ in
            Task { preparing = true; if let d = await VideoTools.mp4(url, preset: AVAssetExportPreset1280x720) { add(.mp4(d)) }; preparing = false }
        })
        .onChange(of: items) { _, list in
            Task {
                for it in list {
                    if it.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                        preparing = true
                        if let m = try? await it.loadTransferable(type: MovieFile.self), let d = await VideoTools.mp4(m.url, preset: AVAssetExportPreset1280x720) { add(.mp4(d)) }
                        preparing = false
                    } else if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d), let j = ImageTools.jpeg(img) {
                        add(.jpeg(j))
                    }
                }
                items = []
            }
        }
        .fileImporter(isPresented: $pickPdf, allowedContentTypes: [.pdf]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: url) { if d.count > 10 * 1024 * 1024 { note = Str.req_media_file_big } else { add(.pdf(d)) } }
        }
    }

    private func add(_ f: UploadFile) {
        note = nil
        if files.count >= RequestRules.maxFiles { note = F(Str.req_media_limit, RequestRules.maxFiles); return }
        if f.isVideo {
            if files.filter(\.isVideo).count >= RequestRules.maxVideos { note = Str.req_media_two_videos; return }
            if case .mp4(let d) = f, d.count > 40 * 1024 * 1024 { note = Str.req_media_video_big; return }
        }
        files.append(f)
    }

    @ViewBuilder private func thumb(_ f: UploadFile) -> some View {
        switch f {
        case .jpeg(let d): if let i = UIImage(data: d) { Image(uiImage: i).resizable().scaledToFill() } else { AppColors.surface }
        case .mp4: ZStack { AppColors.toast; Image(systemName: "video.fill").foregroundStyle(.white) }
        case .pdf: ZStack { AppColors.surface; Image(systemName: "doc.fill").foregroundStyle(AppColors.orangeText) }
        }
    }
}

/// Video file from the photo library.
struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { recv in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + recv.file.pathExtension)
            try FileManager.default.copyItem(at: recv.file, to: dest)
            return MovieFile(url: dest)
        }
    }
}

struct RaiseRequestView: View {
    let leaseId: String?
    let onDone: () -> Void
    @State private var options = RequestOptions()
    @State private var type = ""
    @State private var category = ""
    @State private var description = ""
    @State private var priority = "MEDIUM"
    @State private var files: [UploadFile] = []
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var categories: [(String, String)] { options.types.first { $0.key == type }?.categories ?? [] }
    private var placeholder: String {
        switch type { case "MAINTENANCE": return Str.req_ph_maintenance; case "SERVICE": return Str.req_ph_service; case "COMPLAINT": return Str.req_ph_complaint; default: return Str.req_ph_other }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(Str.req_q_what) {
                    Picker(Str.req_q_what, selection: $type) { Text(Str.inv_choose).tag(""); ForEach(options.types) { Text($0.label).tag($0.key) } }
                    if !categories.isEmpty { Picker(Str.req_q_category, selection: $category) { Text(Str.inv_choose).tag(""); ForEach(categories, id: \.0) { Text($0.1).tag($0.0) } } }
                }
                Section(Str.req_q_describe) { TextField(placeholder, text: $description, axis: .vertical).lineLimit(3...8) }
                Section(Str.req_q_priority) {
                    Picker("", selection: $priority) { ForEach(options.priorities, id: \.self) { Text(humanize($0)).tag($0) } }.pickerStyle(.segmented)
                }
                Section(F(Str.req_q_photos, files.count, RequestRules.maxFiles)) { MediaPicker(files: $files) }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.req_raise_title)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: type) { _, _ in category = "" }
            .task { if case .success(let o) = await RequestsRepository.shared.loadOptions() { options = o } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? Str.req_uploading : Str.req_send) {
                        Task {
                            busy = true
                            let r = await RequestsRepository.shared.create(type: type, category: category, description: description, priority: priority, leaseId: leaseId, files: files)
                            busy = false
                            switch r { case .success: onDone(); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(busy || type.isEmpty || category.isEmpty || !RequestRules.descriptionOk(description))
                }
            }
        }
    }
}

struct RequestDetailView: View {
    let id: String
    let landlord: Bool
    @State private var r: ServiceRequest?
    @State private var error: String?
    @State private var snack: String?
    @State private var busy = false
    @State private var sheet: RequestSheet?
    @State private var media: RequestPhoto?
    @State private var invoice: RequestInvoice?
    @Environment(\.openURL) private var openURL

    enum RequestSheet: String, Identifiable { case update, work, resolve, reopen, cancel, photos, invoice; var id: String { rawValue } }

    var body: some View {
        Group {
            if let r { content(r) }
            else if let error { ErrorRetryView(message: error) { Task { await load() } } }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .appBackground()
        .navigationTitle(Str.req_detail_title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .snackbar($snack)
        .sheet(item: $sheet) { s in RequestActionSheet(kind: s, request: r!, landlord: landlord) { res in sheet = nil; apply(res) } }
        .fullScreenCover(item: Binding(get: { media?.isVideo == true ? media : nil }, set: { media = $0 })) { p in VideoPlayerScreen(url: p.url) }
        .sheet(item: Binding(get: { media?.isVideo == false ? media : nil }, set: { media = $0 })) { p in RemoteImage(url: p.url, contentMode: .fit).padding() }
        .sheet(item: $invoice) { i in InvoiceViewer(invoice: i) }
    }

    private func load() async {
        switch await RequestsRepository.shared.detail(id) { case .success(let v): r = v; error = nil; case .failure(let e): error = e.shown }
    }
    private func apply(_ res: Result<(String, ServiceRequest?), AppError>) {
        switch res {
        case .success(let (m, nr)): snack = m.nilIfEmpty; if let nr { r = nr } else { Task { await load() } }
        case .failure(let e): snack = e.shown
        }
    }

    private func content(_ r: ServiceRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        StatusChip(text: r.statusLabel.isEmpty ? humanize(r.status) : r.statusLabel, tone: r.isOpen ? .amber : .green)
                        StatusChip(text: F(Str.req_priority_x, humanize(r.priority)), tone: r.priority == "URGENT" || r.priority == "HIGH" ? .red : .grey)
                    }
                    Text(r.categoryLabel.isEmpty ? r.typeLabel : "\(r.typeLabel) · \(r.categoryLabel)").font(.jakarta(20))
                    Text(r.description).font(.inter(14))
                    Text([r.propertyTitle, r.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                    Text(F(Str.req_raised_on, DateText.dateTime(r.createdAt)) + (r.raisedByName.isEmpty ? "" : " · " + F(Str.req_raised_by, r.raisedByName))).font(.inter(12)).foregroundStyle(AppColors.body)
                }
                if !r.photos.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(r.photos) { p in
                                Button { media = p } label: {
                                    ZStack { if p.isVideo { AppColors.toast; Image(systemName: "play.fill").foregroundStyle(.white) } else { RemoteImage(url: p.url) } }
                                        .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .accessibilityLabel(p.isVideo ? Str.req_play_video : Str.req_photo)
                            }
                        }
                    }
                }
                work(r)
                invoices(r)
                actions(r)
                timeline(r)
            }
            .padding(16)
        }
        .disabled(busy)
    }

    private func work(_ r: ServiceRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { SectionTitle(text: Str.req_work_title); Spacer(); if landlord && r.can.update && r.isOpen { Button(r.technician == nil && r.estimatedCost == nil ? Str.req_work_add : Str.req_work_edit) { sheet = .work }.font(.inter(13, .medium)) } }
            if r.technician == nil && r.estimatedCost == nil && r.actualCost == nil { Text(Str.req_work_empty).font(.inter(13)).foregroundStyle(AppColors.body) }
            if let t = r.technician {
                HStack {
                    KeyValueRow(key: Str.req_work_technician, value: t.name)
                    if let p = t.phone, let u = Links.call(p) { Button { openURL(u) } label: { Image(systemName: "phone.fill") }.buttonStyle(.bordered).accessibilityLabel(Str.req_call_technician) }
                }
            }
            if let c = r.estimatedCost { KeyValueRow(key: Str.req_work_estimate, value: Money.rupees(Money.plain(c))) }
            if let s = r.workStartedAt { KeyValueRow(key: Str.req_work_started, value: DateText.pretty(s)) }
            if let c = r.completedAt { KeyValueRow(key: Str.req_work_completed, value: DateText.pretty(c)) }
            if let a = r.actualCost { KeyValueRow(key: Str.req_work_actual, value: Money.rupees(Money.plain(a))) }
            if let p = r.paidBy { KeyValueRow(key: Str.req_work_paid, value: paidLabel(p)) }
        }
        .cardStyle()
        .tint(AppColors.orangeText)
    }

    private func paidLabel(_ p: String) -> String {
        switch p { case "OWNER": return Str.req_paidby_owner; case "TENANT": return Str.req_paidby_tenant; case "SHARED": return Str.req_paidby_shared; default: return Str.req_paidby_none }
    }

    private func invoices(_ r: ServiceRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { SectionTitle(text: Str.req_invoices_title); Spacer(); if r.can.addInvoice { Button(Str.req_add_receipt) { sheet = .invoice }.font(.inter(13, .medium)) } }
            if r.invoices.isEmpty { Text(Str.req_invoices_empty).font(.inter(13)).foregroundStyle(AppColors.body) }
            ForEach(Array(r.invoices.enumerated()), id: \.offset) { i, inv in
                HStack {
                    Text(F(inv.isPdf ? Str.req_invoice_pdf : Str.req_invoice_photo, i + 1)).font(.inter(14))
                    Text(inv.byTenant ? (landlord ? Str.req_invoice_by_tenant : Str.req_invoice_by_you) : (landlord ? Str.req_invoice_by_you : Str.req_invoice_by_owner)).font(.inter(11)).foregroundStyle(AppColors.body)
                    Spacer()
                    Button(Str.req_open) { invoice = inv }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .cardStyle()
        .tint(AppColors.orangeText)
    }

    private func actions(_ r: ServiceRequest) -> some View {
        VStack(spacing: 10) {
            if landlord && r.can.update { PrimaryButton(title: Str.req_update_title) { sheet = .update } }
            if r.can.resolve { PrimaryButton(title: Str.req_resolved_btn) { sheet = .resolve } }
            if r.can.remind {
                SecondaryButton(title: Str.req_remind) {
                    Task { busy = true; apply(await RequestsRepository.shared.remind(r.id)); busy = false }
                }
            }
            if r.can.addPhotos { SecondaryButton(title: Str.req_add_photos) { sheet = .photos } }
            if r.can.reopen { SecondaryButton(title: Str.req_reopen) { sheet = .reopen } }
            if r.can.cancel { Button(Str.req_withdraw, role: .destructive) { sheet = .cancel } }
        }
    }

    private func timeline(_ r: ServiceRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: Str.req_timeline)
            ForEach(r.timeline) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(eventText(e)).font(.inter(14, .medium))
                    if !e.remark.isEmpty { Text(e.remark).font(.inter(13)) }
                    Text([e.byName.isEmpty ? (e.byRole == "STAFF" ? Str.req_staff : "") : e.byName, DateText.dateTime(e.at)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(11)).foregroundStyle(AppColors.body)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func eventText(_ e: RequestEvent) -> String {
        switch e.kind {
        case "CREATED": return Str.req_ev_created
        case "STATUS": return F(Str.req_ev_status, e.toStatusLabel)
        case "REMINDER": return landlord ? Str.req_ev_reminder_landlord : Str.req_ev_reminder_tenant
        case "RESOLVED": return Str.req_ev_resolved
        case "REOPENED": return Str.req_ev_reopened
        case "CANCELLED": return Str.req_ev_cancelled
        default: return Str.req_ev_remark
        }
    }
}

private struct InvoiceViewer: View {
    let invoice: RequestInvoice
    @State private var data: Data?
    var body: some View {
        Group {
            if let data { if invoice.isPdf { PDFKitView(data: data) } else if let i = UIImage(data: data) { Image(uiImage: i).resizable().scaledToFit() } }
            else { ProgressView(Str.req_opening) }
        }
        .task { data = await APIClient.shared.fileData(invoice.url) }
    }
}

private struct RequestActionSheet: View {
    let kind: RequestDetailView.RequestSheet
    let request: ServiceRequest
    let landlord: Bool
    let onDone: (Result<(String, ServiceRequest?), AppError>) -> Void
    @State private var status = ""
    @State private var remark = ""
    @State private var files: [UploadFile] = []
    @State private var paidBy: String?
    @State private var amount = ""
    @State private var techName = ""
    @State private var techPhone = ""
    @State private var estimate = ""
    @State private var start = ""
    @State private var statuses: [(String, String)] = []
    @State private var error: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                switch kind {
                case .update:
                    Picker(Str.req_update_title, selection: $status) { ForEach(statuses, id: \.0) { Text($0.1).tag($0.0) } }
                    TextField(Str.req_remark_ph, text: $remark, axis: .vertical)
                    Section { MediaPicker(files: $files) }
                    if status == "RESOLVED" { payer }
                case .work:
                    TextField(Str.req_work_technician_name, text: $techName)
                    TextField(Str.req_work_technician_phone, text: $techPhone).keyboardType(.phonePad)
                    TextField(Str.req_work_estimate, text: $estimate).keyboardType(.decimalPad)
                    DateField(label: Str.req_work_start_date, iso: $start, range: Date().addingTimeInterval(-60 * 86400)...Date().addingTimeInterval(60 * 86400))
                    if !start.isEmpty { Button(Str.req_clear) { start = "" } }
                    Text(Str.req_work_note).font(.inter(12)).foregroundStyle(AppColors.body)
                case .resolve:
                    Text(Str.req_fixed_q).font(.inter(13))
                    payer
                    TextField(Str.req_remark_optional, text: $remark, axis: .vertical)
                    if landlord { Section(Str.req_invoices_title) { MediaPicker(files: $files, allowPdf: true) } }
                case .reopen:
                    TextField(Str.req_reopen_why, text: $remark, axis: .vertical)
                    Section { MediaPicker(files: $files) }
                case .cancel:
                    TextField(Str.req_remark_optional, text: $remark, axis: .vertical)
                case .photos:
                    MediaPicker(files: $files)
                case .invoice:
                    MediaPicker(files: $files, allowPdf: true)
                }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if case .success(let o) = await RequestsRepository.shared.loadOptions() { statuses = o.landlordStatuses.isEmpty ? [("PENDING", Str.req_st_pending), ("IN_PROGRESS", Str.req_st_progress), ("RESOLVED", Str.req_st_resolved)] : o.landlordStatuses }
                status = request.status
                techName = request.technician?.name ?? ""; techPhone = request.technician?.phone ?? ""; estimate = RequestRules.costText(request.estimatedCost); start = String((request.workStartedAt ?? "").prefix(10))
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(Str.req_work_save) { Task { await send() } }.disabled(busy || !valid) }
            }
        }
    }

    private var payer: some View {
        Section(landlord ? Str.req_who_paid : Str.req_who_paid_optional) {
            Picker("", selection: Binding(get: { paidBy ?? "" }, set: { paidBy = $0.isEmpty ? nil : $0 })) {
                Text(Str.inv_choose).tag("")
                Text(landlord ? Str.req_paid_you : Str.req_paid_owner).tag("OWNER")
                Text(landlord ? Str.req_paid_tenant : Str.req_paid_me).tag("TENANT")
                Text(Str.req_paid_shared).tag("SHARED")
                Text(Str.req_paid_none).tag("NO_COST")
            }
            if paidBy != "NO_COST" { TextField(Str.req_amount, text: $amount).keyboardType(.decimalPad) }
            if let e = request.estimatedCost { Text(F(Str.req_estimate_hint, Money.rupees(Money.plain(e)))).font(.inter(12)).foregroundStyle(AppColors.body) }
        }
    }

    private var title: String {
        switch kind { case .update: return Str.req_update_title; case .work: return Str.req_work_title; case .resolve: return Str.req_sheet_resolve
        case .reopen: return Str.req_sheet_reopen; case .cancel: return Str.req_sheet_cancel; case .photos: return Str.req_add_photos; case .invoice: return Str.req_add_receipt }
    }

    private var valid: Bool {
        switch kind {
        case .update: return status != request.status || !remark.trimmed.isEmpty || !files.isEmpty
        case .reopen: return remark.trimmed.count >= RequestRules.remarkMin
        case .photos, .invoice: return !files.isEmpty
        default: return true
        }
    }

    private func send() async {
        let repo = RequestsRepository.shared
        error = nil
        switch kind {
        case .resolve:
            if let p = RequestRules.resolveProblem(paidBy, amount, payerRequired: landlord) { error = p; return }
        case .update where status == "RESOLVED":
            if let p = RequestRules.resolveProblem(paidBy, amount, payerRequired: landlord) { error = p; return }
        case .work:
            if techName.count > 120 { error = Str.req_err_technician; return }
            if !RequestRules.phoneOk(techPhone) { error = Str.req_err_phone; return }
            if let c = RequestRules.cost(estimate), c.isNaN { error = Str.req_err_cost; return }
        default: break
        }
        busy = true
        let res: Result<(String, ServiceRequest?), AppError>
        switch kind {
        case .update:
            res = await repo.update(request.id, .init(status: status == request.status ? nil : status, remark: remark, paidBy: paidBy, actualCost: RequestRules.resolveAmount(paidBy, amount)), files: files)
        case .work:
            res = await repo.update(request.id, .init(sendWork: true, technicianName: techName, technicianPhone: RequestRules.phoneForApi(techPhone), estimatedCost: RequestRules.cost(estimate), workStartDate: start))
        case .resolve: res = await repo.resolve(request.id, paidBy: paidBy, cost: RequestRules.resolveAmount(paidBy, amount), remark: remark, receipts: files)
        case .reopen: res = await repo.reopen(request.id, remark: remark, files: files)
        case .cancel: res = await repo.cancel(request.id, remark: remark)
        case .photos: res = await repo.addPhotos(request.id, files: files)
        case .invoice: res = await repo.addInvoice(request.id, files: files)
        }
        busy = false
        if case .failure(let e) = res { error = e.shown } else { onDone(res) }
    }
}
