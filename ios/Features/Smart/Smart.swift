//
//  Smart.swift
//  SafeRent
//
//  Smart features (Android SmartFeatures.kt, SmartRepositoryImpl, SmartScreens, PeopleRepositoryImpl):
//  move-in vs move-out comparison, property / flat QR codes and the in-app scanner, rent reminder
//  settings and the tenant check report. Native only: CoreImage for QR codes, AVFoundation for scanning.
//

import SwiftUI
import AVFoundation
import CoreImage.CIFilterBuiltins

final class SmartRepository {
    static let shared = SmartRepository()
    private let api = APIClient.shared
    func comparison(_ leaseId: String) async -> Result<JSON, AppError> { Repo.call(await api.send("GET inspection comparison", "GET", "api/v1/leases/\(leaseId)/inspection-comparison", noCache: true)) { $0.data } }
    func propertyQr(_ pid: String) async -> Result<JSON, AppError> { Repo.call(await api.send("GET property qr", "GET", "api/v1/properties/\(pid)/qr")) { $0.data } }
    func resolve(_ code: String, unit: String?) async -> Result<JSON, AppError> { Repo.call(await api.send("GET qr resolve", "GET", "api/v1/qr/resolve", query: ["code": code, "unit": unit], noCache: true)) { $0.data } }
    func reminders() async -> Result<JSON, AppError> { Repo.call(await api.send("GET reminder settings", "GET", "api/v1/rent/reminder-settings", noCache: true)) { $0.data } }
    func saveReminders(_ s: ReminderSettings) async -> Result<String, AppError> {
        Repo.done(await api.send("PUT reminder settings", "PUT", "api/v1/rent/reminder-settings",
                                 body: JSON(any: ["enabled": s.enabled, "beforeDays": s.beforeDays, "overdueDays": s.overdueDays, "smartEarly": s.smartEarly])))
    }
    func tenantReport(phone: String?, safeRentId: String?) async -> Result<JSON, AppError> {
        Repo.call(await api.send("GET tenants/report", "GET", "api/v1/tenants/report", query: ["phone": phone, "safeRentId": safeRentId], noCache: true)) { $0.data }
    }
}

// MARK: - Inspection comparison

struct ComparisonView: View {
    let leaseId: String
    @State private var data: JSON?
    @State private var snack: String?
    @State private var photoSide = 0

    var body: some View {
        List {
            if let o = data {
                let missing = o.strings("missing").map { $0.uppercased() }
                if !o.bool("ready") || !missing.isEmpty {
                    Section {
                        Text(missing.contains("MOVE_IN") && !missing.contains("MOVE_OUT") ? Str.cmp_need_move_in : Str.cmp_need_move_out).font(.inter(14))
                        if let pid = o.obj("moveIn")?.textOrNil("propertyId") ?? o.textOrNil("propertyId") {
                            NavigationLink(Str.cmp_go_inspections, value: ManageRoute.feature(.inspections, propertyId: pid, leaseId: leaseId))
                        }
                    }
                } else if let c = o.obj("comparison") {
                    header(o, c)
                    let areas = c.arrayAt("areas")
                    if !areas.isEmpty {
                        Section(Str.cmp_areas) {
                            ForEach(Array(areas.enumerated()), id: \.offset) { _, a in
                                changeRow(a.textOrNil("label") ?? InspectionRules.conditionLabel(a.text("key")), cond(a.textOrNil("before")), cond(a.textOrNil("after")), a.text("change").uppercased(), 0)
                            }
                        }
                    }
                    items(Str.cmp_furniture, c.arrayAt("furniture"))
                    items(Str.cmp_appliances, c.arrayAt("appliances"))
                    meterKeys(c)
                    if let d = c.obj("damages"), d.textOrNil("moveIn") != nil || d.textOrNil("moveOut") != nil {
                        Section(Str.cmp_damages) {
                            KeyValueRow(key: Str.cmp_move_in, value: d.textOrNil("moveIn") ?? Str.cmp_none)
                            KeyValueRow(key: Str.cmp_move_out, value: d.textOrNil("moveOut") ?? Str.cmp_none)
                        }
                    }
                    let repairs = c.arrayAt("repairsAtMoveOut")
                    if !repairs.isEmpty {
                        Section(Str.cmp_repairs) {
                            ForEach(Array(repairs.enumerated()), id: \.offset) { _, r in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.text("item")).font(.inter(14, .medium))
                                    if !r.text("description").isEmpty { Text(r.text("description")).font(.inter(12)).foregroundStyle(AppColors.body) }
                                    HStack {
                                        Text(responsibility(r.text("responsibility").uppercased())).font(.inter(12))
                                        if let cost = r.double("estimatedCost") { Spacer(); Text(Money.rupees(Money.plain(cost))).font(.inter(12, .medium)) }
                                    }
                                }
                            }
                        }
                    }
                    photos(o)
                }
            } else { ProgressView() }
        }
        .navigationTitle(Str.cmp_title)
        .task { await load() }
        .refreshable { await load() }
        .snackbar($snack)
    }

    private func load() async { switch await SmartRepository.shared.comparison(leaseId) { case .success(let d): data = d; case .failure(let e): snack = e.shown } }
    private func cond(_ c: String?) -> String { c.flatMap { Condition(rawValue: $0.uppercased())?.label } ?? Str.cmp_none }
    private func responsibility(_ r: String) -> String { ["TENANT": Str.cmp_resp_tenant, "OWNER": Str.cmp_resp_owner, "SHARED": Str.cmp_resp_shared][r] ?? Str.cmp_resp_other }

    @ViewBuilder private func header(_ o: JSON, _ c: JSON) -> some View {
        Section {
            HStack {
                if let d = o.obj("moveIn")?.textOrNil("inspectionDate") { Text(F(Str.cmp_move_in_on, DateText.pretty(d))).font(.inter(12)) }
                Spacer()
                if let d = o.obj("moveOut")?.textOrNil("inspectionDate") { Text(F(Str.cmp_move_out_on, DateText.pretty(d))).font(.inter(12)) }
            }
            .foregroundStyle(AppColors.body)
            let s = c.obj("summary")
            if s?.bool("hasIssues") == true {
                Text(Str.cmp_has_issues).font(.inter(15, .medium)).foregroundStyle(AppColors.error)
                Text([s.map { Plural.cmp_areas_worse($0.int("areasWorse", 0)) }, s.map { Plural.cmp_items_worse($0.int("itemsWorse", 0)) }, s.map { Plural.cmp_items_missing($0.int("itemsMissing", 0)) }]
                    .compactMap { $0 }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
            } else { Text(Str.cmp_no_changes).font(.inter(15, .medium)).foregroundStyle(AppColors.green) }
        }
    }

    @ViewBuilder private func items(_ title: String, _ list: [JSON]) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, x in
                    let b = x.obj("before"), a = x.obj("after")
                    changeRow(x.text("item"), b.map { "\($0.int("quantity", 0)) · \(cond($0.textOrNil("condition")))" } ?? Str.cmp_none,
                              a.map { "\($0.int("quantity", 0)) · \(cond($0.textOrNil("condition")))" } ?? Str.cmp_none, x.text("change").uppercased(), x.int("missing", 0))
                }
            }
        }
    }

    @ViewBuilder private func meterKeys(_ c: JSON) -> some View {
        let m = c.obj("meter"), k = c.obj("keys")
        if m?.double("moveIn") != nil || m?.double("moveOut") != nil || k?.int("moveIn") != nil {
            Section(Str.cmp_meter_keys) {
                if let m, m.double("moveIn") != nil || m.double("moveOut") != nil {
                    KeyValueRow(key: Str.cmp_meter, value: "\(m.double("moveIn").map { Money.plain($0) } ?? Str.cmp_none) → \(m.double("moveOut").map { Money.plain($0) } ?? Str.cmp_none)"
                                + (m.double("used").map { " " + F(Str.cmp_units_used, Money.plain($0)) } ?? ""))
                }
                if let k, let i = k.int("moveIn") {
                    KeyValueRow(key: Str.cmp_keys, value: "\(i) → \(k.int("moveOut").map(String.init) ?? Str.cmp_none)" + (k.int("missing", 0) > 0 ? " " + F(Str.cmp_missing_paren, k.int("missing", 0)) : ""))
                }
            }
        }
    }

    private func changeRow(_ label: String, _ before: String, _ after: String, _ change: String, _ missing: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.inter(14, .medium))
                Spacer()
                switch change {
                case "WORSE": StatusChip(text: Str.cmp_worse, tone: .red)
                case "BETTER": StatusChip(text: Str.cmp_better, tone: .green)
                case "MISSING": StatusChip(text: F(Str.cmp_n_missing, max(missing, 1)), tone: .red)
                case "ADDED": StatusChip(text: Str.cmp_added, tone: .amber)
                default: EmptyView()
                }
            }
            Text("\(Str.cmp_move_in): \(before)   \(Str.cmp_move_out): \(after)").font(.inter(12)).foregroundStyle(AppColors.body)
        }
    }

    @ViewBuilder private func photos(_ o: JSON) -> some View {
        let inP = o.obj("moveIn")?.arrayAt("photos") ?? [], outP = o.obj("moveOut")?.arrayAt("photos") ?? []
        Section(Str.cmp_photos) {
            Picker("", selection: $photoSide) { Text(F(Str.cmp_move_in_n, inP.count)).tag(0); Text(F(Str.cmp_move_out_n, outP.count)).tag(1) }.pickerStyle(.segmented)
            let list = photoSide == 0 ? inP : outP
            if list.isEmpty { Text(Str.cmp_no_photos).foregroundStyle(AppColors.body) }
            else {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(list.enumerated()), id: \.offset) { _, p in
                            RemoteImage(url: p.textOrNil("url") ?? p.textOrNil("id").map { "/api/v1/files/property-images/\($0)" }).frame(width: 140, height: 110).clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - QR codes

enum QrLinks {
    static let host = "app.saferenttechnologies.com"
    /// https://app.saferenttechnologies.com/p/{code}[/u/{unit}] only; anything else is not ours.
    static func parse(_ text: String) -> (property: String, unit: String?)? {
        guard let u = URL(string: text.trimmed), u.scheme?.lowercased() == "https", u.host?.lowercased() == host else { return nil }
        let parts = u.path.split(separator: "/").map(String.init)
        guard parts.first?.lowercased() == "p", parts.count >= 2, ok(parts[1]) else { return nil }
        if parts.count == 2 { return (parts[1], nil) }
        guard parts.count == 4, parts[2].lowercased() == "u", ok(parts[3]) else { return nil }
        return (parts[1], parts[3])
    }
    private static func ok(_ c: String) -> Bool { (3...40).contains(c.count) && c.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }

    static func image(_ text: String, scale: CGFloat = 12) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct QrCodesView: View {
    let propertyId: String
    @State private var targets: [(code: String, label: String, url: String)] = []
    @State private var snack: String?

    var body: some View {
        List {
            Text(Str.qr_help).font(.inter(12)).foregroundStyle(AppColors.body)
            ForEach(targets, id: \.code) { t in
                if let img = QrLinks.image(t.url) {
                    VStack(spacing: 10) {
                        Text(t.label).font(.inter(16, .medium)).foregroundStyle(AppColors.ink)
                        Image(uiImage: img).interpolation(.none).resizable().scaledToFit().frame(width: 200, height: 200)
                        Text(Str.qr_card_footer).font(.inter(11)).foregroundStyle(AppColors.body)
                        HStack {
                            ShareLink(item: Image(uiImage: img), preview: SharePreview(t.label, image: Image(uiImage: img))) { Label(Str.qr_share, systemImage: "square.and.arrow.up") }.buttonStyle(.bordered)
                            Button { print(img, t.label) } label: { Label(Str.qr_print, systemImage: "printer") }.buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.qr_title)
        .task { await load() }
        .snackbar($snack)
    }

    private func load() async {
        switch await SmartRepository.shared.propertyQr(propertyId) {
        case .success(let o):
            var list: [(String, String, String)] = []
            if let p = o.obj("property"), let u = p.textOrNil("url") { list.append((p.text("code"), p.text("title"), u)) }
            for x in o.arrayAt("units") { if let u = x.textOrNil("url") { list.append((x.text("code"), x.textOrNil("label") ?? x.text("code"), u)) } }
            targets = list.map { (code: $0.0, label: $0.1, url: $0.2) }
        case .failure(let e): snack = e.shown
        }
    }

    private func print(_ img: UIImage, _ title: String) {
        let c = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo(); info.outputType = .general; info.jobName = title
        c.printInfo = info
        c.printingItem = img
        c.present(animated: true)
    }
}

/// Live camera scanner for SafeRent QR codes (AVFoundation metadata output).
struct QrCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFail: () -> Void
    func makeUIViewController(context: Context) -> Controller { let c = Controller(); c.onCode = onCode; c.onFail = onFail; return c }
    func updateUIViewController(_ c: Controller, context: Context) {}

    final class Controller: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        var onFail: (() -> Void)?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?
        private var done = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let dev = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { onFail?(); return }
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            guard session.canAddOutput(out) else { onFail?(); return }
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            out.metadataObjectTypes = [.qr]
            let p = AVCaptureVideoPreviewLayer(session: session)
            p.videoGravity = .resizeAspectFill
            view.layer.addSublayer(p)
            preview = p
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
        }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { s.stopRunning() }
        }
        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let v = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            done = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onCode?(v)
        }
        func reset() { done = false }
    }
}

struct QrScanView: View {
    @State private var ask = false
    @State private var cameraOn = false
    @State private var denied = false
    @State private var scanKey = UUID()
    @State private var result: JSON?
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if cameraOn && result == nil && message == nil {
                    QrCameraView(onCode: { code in Task { await handle(code) } }, onFail: { denied = true; cameraOn = false }).id(scanKey)
                    RoundedRectangle(cornerRadius: 18).stroke(.white, lineWidth: 3).frame(width: 220, height: 220)
                } else { Color.black.opacity(0.9) }
                if busy { ProgressView().tint(.white) }
            }
            .frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(16)

            List {
                if result == nil && message == nil { Text(Str.qr_scan_hint).foregroundStyle(AppColors.body) }
                if let message {
                    Text(message).foregroundStyle(AppColors.error)
                }
                if let r = result {
                    let p = r.obj("property"), u = r.obj("unit")
                    Section {
                        Text(p?.text("title") ?? "").font(.inter(16, .medium))
                        if let l = u?.textOrNil("label") { Text(l).font(.inter(13)).foregroundStyle(AppColors.body) }
                        if let m = r.textOrNil("message") { Text(m).font(.inter(12)).foregroundStyle(AppColors.body) }
                    }
                    let acts = r.strings("actions").map { $0.uppercased() }
                    Section {
                        if acts.isEmpty { Text(Str.qr_nothing).foregroundStyle(AppColors.body) }
                        ForEach(acts, id: \.self) { a in actionLink(a, r) }
                    }
                }
                if result != nil || message != nil {
                    Button(Str.qr_scan) { result = nil; message = nil; scanKey = UUID() }
                }
                if denied { Text(Str.qr_camera_failed).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orangeText)
        }
        .navigationTitle(Str.qr_scan)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if CameraPermission.allowed { cameraOn = true } else if CameraPermission.needsAsk { ask = true } else { denied = true }
        }
        .sheet(isPresented: $ask) {
            PermissionSheet(systemImage: "camera.fill", title: Str.permission_camera_title, message: Str.permission_camera_body,
                            onAllow: { ask = false; Task { if await CameraPermission.request() { cameraOn = true } else { denied = true } } },
                            onNotNow: { ask = false })
        }
    }

    private func handle(_ text: String) async {
        guard let code = QrLinks.parse(text) else { message = Str.qr_not_saferent; return }
        busy = true
        defer { busy = false }
        switch await SmartRepository.shared.resolve(code.property, unit: code.unit) {
        case .success(let r): result = r
        case .failure(let e): message = e.shown
        }
    }

    @ViewBuilder private func actionLink(_ a: String, _ r: JSON) -> some View {
        let pid = r.obj("property")?.textOrNil("id")
        let lid = r.textOrNil("leaseId")
        let label: String = ["OPEN_PROPERTY": Str.qr_a_open_property, "START_INSPECTION": Str.qr_a_start_inspection, "OPEN_FURNITURE": Str.qr_a_furniture, "OPEN_LEASE": Str.qr_a_lease,
                             "RAISE_REQUEST": Str.qr_a_request, "EMERGENCY": Str.qr_a_emergency, "VIEW_LISTING": Str.qr_a_listing][a] ?? Str.qr_a_visit
        switch a {
        case "OPEN_PROPERTY": if let pid { NavigationLink(label, value: ManageRoute.property(pid)) }
        case "START_INSPECTION": if let pid { NavigationLink(label, value: ManageRoute.feature(.inspections, propertyId: pid, leaseId: lid)) }
        case "OPEN_FURNITURE": if let pid { NavigationLink(label, value: ManageRoute.feature(.register, propertyId: pid, leaseId: lid)) }
        case "OPEN_LEASE": if let lid { NavigationLink(label, value: ManageRoute.lease(lid)) }
        case "RAISE_REQUEST": NavigationLink(label, value: ManageRoute.feature(.requests, propertyId: pid, leaseId: lid))
        case "EMERGENCY": if let lid { NavigationLink(label, value: ManageRoute.feature(.safety, propertyId: pid, leaseId: lid)) }
        default: if let pid { NavigationLink(label, value: TenantRoute.listing(pid)) }
        }
    }
}

// MARK: - Rent reminders

struct ReminderSettings: Equatable {
    var enabled = true, beforeDays = [3, 1], overdueDays = [1, 3, 7], smartEarly = true
    static func from(_ o: JSON?, fallback: ReminderSettings) -> ReminderSettings {
        guard let o else { return fallback }
        let b = o.arrayAt("beforeDays").compactMap(\.int), d = o.arrayAt("overdueDays").compactMap(\.int)
        return ReminderSettings(enabled: o.boolOrNil("enabled") ?? fallback.enabled, beforeDays: o["beforeDays"]?.array == nil ? fallback.beforeDays : b,
                                overdueDays: o["overdueDays"]?.array == nil ? fallback.overdueDays : d, smartEarly: o.boolOrNil("smartEarly") ?? fallback.smartEarly).cleaned
    }
    var cleaned: ReminderSettings {
        var s = self
        s.beforeDays = Array(Array(Set(beforeDays.filter { (1...10).contains($0) })).sorted(by: >).prefix(3))
        s.overdueDays = Array(Array(Set(overdueDays.filter { (1...30).contains($0) })).sorted().prefix(4))
        return s
    }
    static func toggle(_ list: [Int], _ day: Int, max: Int) -> [Int] {
        if list.contains(day) { return list.filter { $0 != day } }
        let next = list + [day]
        return next.count > max ? Array(next.dropFirst(next.count - max)) : next
    }
}

struct ReminderSettingsView: View {
    @State private var s = ReminderSettings()
    @State private var defaults = ReminderSettings()
    @State private var hours = ""
    @State private var snack: String?

    var body: some View {
        Form {
            Toggle(Str.rem_auto, isOn: $s.enabled)
            if s.enabled {
                Section {
                    ForEach([5, 3, 2, 1], id: \.self) { d in
                        Toggle(Plural.rem_days(d), isOn: Binding(get: { s.beforeDays.contains(d) }, set: { _ in s.beforeDays = ReminderSettings.toggle(s.beforeDays, d, max: 3).sorted(by: >) }))
                    }
                } header: { Text(Str.rem_before) } footer: { Text(F(Str.rem_before_note, 3)) }
                Section {
                    ForEach([1, 3, 7, 15], id: \.self) { d in
                        Toggle(Plural.rem_days(d), isOn: Binding(get: { s.overdueDays.contains(d) }, set: { _ in s.overdueDays = ReminderSettings.toggle(s.overdueDays, d, max: 4).sorted() }))
                    }
                } header: { Text(Str.rem_late) } footer: { Text(F(Str.rem_before_note, 4)) }
                Toggle(Str.rem_smart, isOn: $s.smartEarly)
            }
            Section {
                Text(Str.rem_note).font(.inter(12)).foregroundStyle(AppColors.body)
                if !hours.isEmpty { Text(F(Str.rem_hours, hours)).font(.inter(12)).foregroundStyle(AppColors.body) }
                Button(Str.rem_defaults) { s = defaults }.disabled(s == defaults)
            }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.rem_title)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.rem_save) { Task { await save() } } } }
        .task { await load() }
        .snackbar($snack)
    }

    private func load() async {
        switch await SmartRepository.shared.reminders() {
        case .success(let o):
            defaults = ReminderSettings.from(o.obj("defaults"), fallback: ReminderSettings())
            s = ReminderSettings.from(o.obj("settings"), fallback: defaults)
            hours = o.text("sendingHours")
        case .failure(let e): snack = e.shown
        }
    }
    private func save() async {
        switch await SmartRepository.shared.saveReminders(s.cleaned) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }
}

// MARK: - Tenant check

struct TenantCheckView: View {
    @State private var query = ""
    @State private var report: JSON?
    @State private var notFound = false
    @State private var error: String?
    @State private var busy = false

    private var isId: Bool { query.contains { $0.isLetter } }
    private var valid: Bool {
        let t = query.trimmed
        if isId { return (3...40).contains(t.count) }
        return SafetyRules.phoneOk(t) && t.filter(\.isNumber).count >= 10
    }

    var body: some View {
        List {
            Section {
                Text(Str.tc_hint).font(.inter(12)).foregroundStyle(AppColors.body)
                TextField(Str.tc_field, text: $query).textInputAutocapitalization(.characters).autocorrectionDisabled().onSubmit { Task { await search() } }
                if let error { Text(error).font(.inter(12)).foregroundStyle(AppColors.error) }
                Button(busy ? Str.tc_search + "…" : Str.tc_search) { Task { await search() } }.buttonStyle(.borderedProminent).disabled(!valid || busy)
            }
            if notFound { Text(Str.tc_not_found).foregroundStyle(AppColors.body) }
            if let r = report { reportView(r) }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.tc_title)
    }

    private func search() async {
        guard valid else { error = Str.tc_invalid; return }
        error = nil; notFound = false; busy = true
        defer { busy = false }
        let t = query.trimmed
        switch await SmartRepository.shared.tenantReport(phone: isId ? nil : SafetyRules.phoneForApi(t), safeRentId: isId ? t.uppercased() : nil) {
        case .success(let o): report = o; notFound = (o.obj("user") ?? o.obj("tenant") ?? o).textOrNil("id") == nil
        case .failure(let e): report = nil; if e.httpCode == 404 { notFound = true } else { error = e.shown }
        }
    }

    @ViewBuilder private func reportView(_ root: JSON) -> some View {
        let u = root.obj("user") ?? root.obj("tenant") ?? root
        if u.textOrNil("id") != nil {
            Section {
                HStack {
                    Text(u.text("fullName")).font(.inter(17, .medium))
                    if u.bool("verified") || u.bool("isVerified") { Image(systemName: "checkmark.seal.fill").foregroundStyle(AppColors.green) }
                }
                if let since = u.textOrNil("memberSince") ?? u.textOrNil("createdAt") { Text(F(Str.tc_member_since, DateText.pretty(since))).font(.inter(12)).foregroundStyle(AppColors.body) }
            }
            let pay = root.obj("payments") ?? root.obj("paymentStats")
            Section(Str.tc_rent_record) {
                if let pay, pay.int("total", 0) > 0 {
                    KeyValueRow(key: Str.tc_on_time, value: "\(pay.int("onTime", 0))")
                    KeyValueRow(key: Str.tc_late, value: "\(pay.int("late", 0))")
                    KeyValueRow(key: Str.tc_missed, value: "\(pay.int("missed", 0))")
                } else { Text(Str.tc_no_payments).foregroundStyle(AppColors.body) }
            }
            let reviews = root.arrayAt("reviews")
            Section(Str.tc_reviews) {
                if reviews.isEmpty { Text(Str.tc_no_reviews).foregroundStyle(AppColors.body) }
                ForEach(Array(reviews.enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(r.obj("author")?.textOrNil("fullName") ?? r.textOrNil("landlordName") ?? Str.tc_a_landlord).font(.inter(14, .medium))
                            Spacer()
                            if let s = r.double("rating") ?? r.double("overallRating") { Label(Money.plain(s), systemImage: "star.fill").font(.inter(12)).foregroundStyle(AppColors.amber) }
                        }
                        let c = r.textOrNil("comment") ?? r.text("text")
                        if !c.isEmpty { Text(c).font(.inter(13)) }
                        let tags = r.strings("tags")
                        if !tags.isEmpty { Text(tags.map(humanize).joined(separator: " · ")).font(.inter(11)).foregroundStyle(AppColors.body) }
                    }
                }
            }
            let leases = root.arrayAt("leases")
            Section(Str.tc_leases) {
                if leases.isEmpty { Text(Str.tc_no_leases).foregroundStyle(AppColors.body) }
                ForEach(Array(leases.enumerated()), id: \.offset) { _, l in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.textOrNil("propertyTitle") ?? l.obj("property")?.text("title") ?? "").font(.inter(14, .medium))
                        Text([l.textOrNil("city") ?? l.obj("property")?.text("city") ?? "", [l.text("startDate"), l.textOrNil("endDate") ?? l.text("endedAt")].filter { !$0.isEmpty }.map { DateText.pretty($0) }.joined(separator: " to ")]
                            .filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                }
            }
        }
    }
}
