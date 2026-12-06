//
//  Safety.swift
//  SafeRent
//
//  Safety & emergency (Android Safety.kt, SafetyRepositoryImpl, SafetyScreens): owner form, tenant
//  emergency screen with an encrypted offline copy (CryptoKit AES-GCM, key in the Keychain),
//  cleared when the lease ends or on sign-out.
//

import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import Security

struct SafetyPlace: Equatable { var name = "", phone = "", address = ""; var distanceKm: Double?; var latitude: Double?; var longitude: Double?
    var isEmpty: Bool { name.isEmpty && phone.isEmpty && address.isEmpty && distanceKm == nil }
    static func from(_ o: JSON?) -> SafetyPlace? {
        guard let o else { return nil }
        return SafetyPlace(name: o.text("name"), phone: o.text("phone"), address: o.text("address"), distanceKm: o.double("distanceKm"), latitude: o.double("latitude"), longitude: o.double("longitude"))
    }
    var json: [String: Any] {
        ["name": name.trimmed.isEmpty ? NSNull() : name.trimmed as Any, "phone": SafetyRules.phoneForApi(phone) as Any? ?? NSNull(), "address": address.trimmed.isEmpty ? NSNull() : address.trimmed as Any,
         "distanceKm": distanceKm.map { $0 as Any } ?? NSNull(), "latitude": latitude.map { $0 as Any } ?? NSNull(), "longitude": longitude.map { $0 as Any } ?? NSNull()]
    }
}
struct EmergencyContact: Equatable { var label = "", phone = "" }

struct SafetyForm: Equatable {
    var fireExtinguisher: Bool?; var fireExtinguisherCount: Int?; var fireExtinguisherExpiry: String?
    var smokeDetectors: Bool?; var smokeDetectorLocations = ""
    var emergencyExits: Int?; var emergencyStaircase: Bool?
    var firstAidKit: Bool?; var firstAidLocation = ""
    var securityName = "", securityPhone = ""; var security24x7: Bool?
    var emergencyContacts: [EmergencyContact] = []
    var nearestHospital = SafetyPlace(), nearestPoliceStation = SafetyPlace()
    var instructions = ""

    static func from(_ o: JSON?) -> SafetyForm {
        guard let o else { return SafetyForm() }
        return SafetyForm(fireExtinguisher: o.boolOrNil("fireExtinguisher"), fireExtinguisherCount: o.int("fireExtinguisherCount"), fireExtinguisherExpiry: o.textOrNil("fireExtinguisherExpiry").map { String($0.prefix(10)) },
                          smokeDetectors: o.boolOrNil("smokeDetectors"), smokeDetectorLocations: o.text("smokeDetectorLocations"), emergencyExits: o.int("emergencyExits"),
                          emergencyStaircase: o.boolOrNil("emergencyStaircase"), firstAidKit: o.boolOrNil("firstAidKit"), firstAidLocation: o.text("firstAidLocation"),
                          securityName: o.text("securityName"), securityPhone: o.text("securityPhone"), security24x7: o.boolOrNil("security24x7"),
                          emergencyContacts: o.arrayAt("emergencyContacts").map { EmergencyContact(label: $0.text("label"), phone: $0.text("phone")) },
                          nearestHospital: SafetyPlace.from(o.obj("nearestHospital")) ?? SafetyPlace(), nearestPoliceStation: SafetyPlace.from(o.obj("nearestPoliceStation")) ?? SafetyPlace(),
                          instructions: o.text("instructions"))
    }
    var body: JSON {
        func opt<T>(_ v: T?) -> Any { v.map { $0 as Any } ?? NSNull() }
        let ext = fireExtinguisher == true
        return JSON(any: ["fireExtinguisher": opt(fireExtinguisher), "fireExtinguisherCount": ext ? opt(fireExtinguisherCount) : NSNull(), "fireExtinguisherExpiry": ext ? opt(fireExtinguisherExpiry) : NSNull(),
                          "smokeDetectors": opt(smokeDetectors), "smokeDetectorLocations": smokeDetectors == true && !smokeDetectorLocations.trimmed.isEmpty ? smokeDetectorLocations.trimmed : NSNull(),
                          "emergencyExits": opt(emergencyExits), "emergencyStaircase": opt(emergencyStaircase), "firstAidKit": opt(firstAidKit),
                          "firstAidLocation": firstAidKit == true && !firstAidLocation.trimmed.isEmpty ? firstAidLocation.trimmed : NSNull(),
                          "securityName": securityName.trimmed.isEmpty ? NSNull() : securityName.trimmed, "securityPhone": opt(SafetyRules.phoneForApi(securityPhone)), "security24x7": opt(security24x7),
                          "emergencyContacts": emergencyContacts.filter { !$0.label.trimmed.isEmpty || !$0.phone.isEmpty }.prefix(6).map { ["label": $0.label.trimmed, "phone": SafetyRules.phoneForApi($0.phone) ?? ""] },
                          "nearestHospital": nearestHospital.json, "nearestPoliceStation": nearestPoliceStation.json,
                          "instructions": instructions.trimmed.isEmpty ? NSNull() : instructions.trimmed])
    }
}

enum SafetyRules {
    static let certificates = ["STRUCTURAL_SAFETY_CERTIFICATE", "FIRE_NOC", "OCCUPANCY_CERTIFICATE"]
    static let defaultHelplines = [("Emergency (all services)", "112"), ("Police", "100"), ("Fire", "101"), ("Ambulance", "108"), ("Women helpline", "1091")]
    static func phoneOk(_ t: String) -> Bool {
        let d = t.filter(\.isNumber)
        if d.isEmpty { return true }
        var n = d
        if t.trimmed.hasPrefix("+91") || (d.count == 12 && d.hasPrefix("91")) { n = String(d.dropFirst(2)) } else if d.hasPrefix("0") { n = String(d.dropFirst()) }
        return (6...11).contains(n.count)
    }
    static func phoneForApi(_ t: String) -> String? {
        let d = t.filter(\.isNumber)
        if d.isEmpty { return nil }
        if t.trimmed.hasPrefix("+") { return "+" + d }
        if d.count == 10, let f = d.first, "6789".contains(f) { return "+91" + d }
        if d.count == 12 && d.hasPrefix("91") { return "+" + d }
        return d
    }
    static func validate(_ s: SafetyForm) -> [String: String] {
        var e: [String: String] = [:]
        if s.fireExtinguisher == true {
            if (s.fireExtinguisherExpiry ?? "").isEmpty { e["fireExtinguisherExpiry"] = Str.safety_err_expiry }
            if let c = s.fireExtinguisherCount, !(1...500).contains(c) { e["fireExtinguisherCount"] = Str.safety_err_count }
        }
        if !phoneOk(s.securityPhone) { e["securityPhone"] = Str.safety_err_phone }
        if !s.securityPhone.isEmpty && s.securityName.trimmed.isEmpty { e["securityName"] = Str.safety_err_security_name }
        for (i, c) in s.emergencyContacts.enumerated() where !(c.label.isEmpty && c.phone.isEmpty) {
            if c.phone.isEmpty || !phoneOk(c.phone) { e["contact.\(i)"] = Str.safety_err_phone }
            if c.label.trimmed.isEmpty { e["contact.\(i)"] = Str.safety_err_label }
        }
        for (k, p) in [("hospital", s.nearestHospital), ("police", s.nearestPoliceStation)] {
            if !phoneOk(p.phone) { e[k] = Str.safety_err_phone }
            if let d = p.distanceKm, d < 0 || d > 500 { e[k] = Str.safety_err_distance }
        }
        if s.instructions.trimmed.count > 2000 { e["instructions"] = Str.safety_err_too_long }
        return e
    }
    static func extinguisherState(_ expiry: String?) -> String? {
        guard let d = expiry.flatMap({ SimpleDate.parse(String($0.prefix(10))) }) else { return nil }
        let days = Calendar(identifier: .gregorian).dateComponents([.day], from: SimpleDate.today().date, to: d.date).day ?? 0
        return days < 0 ? "EXPIRED" : (days <= 30 ? "EXPIRING" : "VALID")
    }
    static func directionsURL(_ p: SafetyPlace) -> URL? {
        if let a = p.latitude, let b = p.longitude { return URL(string: "http://maps.apple.com/?daddr=\(a),\(b)") }
        let q = [p.name, p.address].filter { !$0.isEmpty }.joined(separator: ", ")
        return q.isEmpty ? nil : URL(string: "http://maps.apple.com/?daddr=" + (q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))
    }
    static func nearbyURL(_ what: String, near: String) -> URL? {
        let q = near.isEmpty ? what : "\(what) near \(near)"
        return URL(string: "http://maps.apple.com/?q=" + (q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))
    }
}

/// Encrypted offline copy of the tenant's emergency details (AES-GCM, key in the Keychain).
enum EmergencyCache {
    private static let keyTag = "com.saferenttechnologies.ios.emergency.key"
    private static var dir: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("emergency", isDirectory: true) }

    private static func key() -> SymmetricKey? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: keyTag, kSecReturnData as String: true]
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return SymmetricKey(data: d) }
        let k = SymmetricKey(size: .bits256)
        let data = k.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: keyTag, kSecValueData as String: data,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? k : nil
    }
    private static func file(_ leaseId: String) -> URL { dir.appendingPathComponent(SHA256.hash(data: Data(leaseId.utf8)).map { String(format: "%02x", $0) }.joined()) }

    static func save(_ leaseId: String, _ json: Data) {
        guard let k = key(), let sealed = try? AES.GCM.seal(json, using: k).combined else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? sealed.write(to: file(leaseId), options: [.atomic, .completeFileProtection])
    }
    static func load(_ leaseId: String) -> Data? {
        guard let k = key(), let d = try? Data(contentsOf: file(leaseId)), let box = try? AES.GCM.SealedBox(combined: d) else { return nil }
        return try? AES.GCM.open(box, using: k)
    }
    static func clear() { try? FileManager.default.removeItem(at: dir) }
}

final class SafetyRepository {
    static let shared = SafetyRepository()
    private let api = APIClient.shared
    func safety(_ pid: String) async -> Result<(form: SafetyForm, score: Int, certificates: [(String, Bool, String?)]), AppError> {
        Repo.call(await api.send("GET safety", "GET", "api/v1/properties/\(pid)/safety", noCache: true)) { r in
            let o = r.data
            var certs: [String: (Bool, String?)] = [:]
            for c in o.arrayAt("certificates") { certs[c.text("docType").uppercased()] = (c.bool("uploaded"), c.textOrNil("status")?.uppercased()) }
            return (SafetyForm.from(o.obj("safety")), min(max(o.int("score", 0), 0), 100), SafetyRules.certificates.map { ($0, certs[$0]?.0 ?? false, certs[$0]?.1) })
        }
    }
    func save(_ pid: String, _ s: SafetyForm) async -> Result<String, AppError> { Repo.done(await api.send("PUT safety", "PUT", "api/v1/properties/\(pid)/safety", body: s.body)) }
    /// Fresh from the server (and saved encrypted), or the saved copy when offline.
    func emergency(_ leaseId: String) async -> (JSON?, offline: Bool, ended: Bool) {
        switch await api.send("GET emergency", "GET", "api/v1/leases/\(leaseId)/emergency", noCache: true) {
        case .success(let r):
            EmergencyCache.save(leaseId, r.data.data())
            return (r.data, false, false)
        case .failure(let e):
            if e.httpCode == 404 || e.httpCode == 412 { EmergencyCache.clear(); return (nil, false, true) }
            return (EmergencyCache.load(leaseId).flatMap({ JSON.parse($0) }), true, false)
        }
    }
}

// MARK: - Owner form

struct SafetyFormView: View {
    let propertyId: String
    @State private var form = SafetyForm()
    @State private var score = 0
    @State private var certs: [(String, Bool, String?)] = []
    @State private var errors: [String: String] = [:]
    @State private var snack: String?
    @State private var uploadFor: String?
    @State private var pick = false

    var body: some View {
        Form {
            Section { Text(Str.safety_why).font(.inter(12)).foregroundStyle(AppColors.body); ProgressView(value: Double(score), total: 100) { Text(F(Str.safety_complete, score)).font(.inter(12)) }.tint(AppColors.orange) }
            Section(Str.safety_fire) {
                tri(Str.safety_extinguisher, $form.fireExtinguisher)
                if form.fireExtinguisher == true {
                    Stepper("\(Str.safety_extinguisher_count) \(form.fireExtinguisherCount ?? 1)", value: Binding(get: { form.fireExtinguisherCount ?? 1 }, set: { form.fireExtinguisherCount = $0 }), in: 1...500)
                    DateField(label: Str.safety_expiry_pick, iso: Binding(get: { form.fireExtinguisherExpiry ?? "" }, set: { form.fireExtinguisherExpiry = $0 }), error: errors["fireExtinguisherExpiry"])
                    if let st = SafetyRules.extinguisherState(form.fireExtinguisherExpiry) { StatusChip(text: st == "VALID" ? Str.safety_state_valid : (st == "EXPIRING" ? Str.safety_state_expiring : Str.safety_state_expired), tone: st == "VALID" ? .green : (st == "EXPIRING" ? .amber : .red)) }
                }
                tri(Str.safety_smoke, $form.smokeDetectors)
                if form.smokeDetectors == true { TextField(Str.safety_smoke_hint, text: $form.smokeDetectorLocations) }
                Stepper("\(Str.safety_exits): \(form.emergencyExits.map(String.init) ?? Str.safety_not_set)", value: Binding(get: { form.emergencyExits ?? 0 }, set: { form.emergencyExits = $0 }), in: 0...50)
                tri(Str.safety_staircase, $form.emergencyStaircase)
            }
            Section(Str.safety_first_aid_title) {
                tri(Str.safety_first_aid, $form.firstAidKit)
                if form.firstAidKit == true { TextField(Str.safety_first_aid_hint, text: $form.firstAidLocation) }
            }
            Section(Str.safety_security) {
                TextField(Str.safety_security_name, text: $form.securityName)
                if let e = errors["securityName"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
                TextField(Str.safety_security_phone, text: $form.securityPhone).keyboardType(.phonePad)
                if let e = errors["securityPhone"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
                tri(Str.safety_24x7, $form.security24x7)
            }
            Section(Str.safety_numbers) {
                Text(Str.safety_numbers_note).font(.inter(11)).foregroundStyle(AppColors.body)
                ForEach(Array(form.emergencyContacts.enumerated()), id: \.offset) { i, _ in
                    HStack {
                        TextField(Str.safety_number_label_hint, text: $form.emergencyContacts[i].label)
                        TextField(Str.safety_number_phone, text: $form.emergencyContacts[i].phone).keyboardType(.phonePad)
                        Button(role: .destructive) { form.emergencyContacts.remove(at: i) } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.borderless)
                    }
                    if let e = errors["contact.\(i)"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
                }
                if form.emergencyContacts.count < 6 { Button(Str.safety_add_number) { form.emergencyContacts.append(EmergencyContact()) } }
            }
            place(Str.safety_hospital, $form.nearestHospital, Str.safety_find_hospital, "hospital")
            place(Str.safety_police, $form.nearestPoliceStation, Str.safety_find_police, "police")
            Section(Str.safety_instructions) { TextField(Str.safety_instructions_hint, text: $form.instructions, axis: .vertical) }
            Section(Str.safety_certificates) {
                Text(Str.safety_certificates_note).font(.inter(11)).foregroundStyle(AppColors.body)
                ForEach(certs, id: \.0) { c in
                    HStack {
                        Text(certLabel(c.0))
                        Spacer()
                        if let s = c.2 { StatusChip(text: s == "VERIFIED" ? Str.safety_cert_verified : (s == "REJECTED" ? Str.safety_cert_rejected : Str.safety_cert_uploaded), tone: s == "VERIFIED" ? .green : (s == "REJECTED" ? .red : .amber)) }
                        Button(c.1 ? Str.safety_replace : Str.safety_upload) { uploadFor = c.0; pick = true }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        .tint(AppColors.orange)
        .navigationTitle(Str.safety_title)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.safety_save) { Task { await save() } } } }
        .task { await load() }
        .snackbar($snack)
        .fileImporter(isPresented: $pick, allowedContentTypes: [.pdf, .jpeg, .png]) { r in
            guard case .success(let url) = r, let doc = uploadFor else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url) else { return }
            let mime = url.pathExtension.lowercased() == "pdf" ? "application/pdf" : (url.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg")
            Task { switch await OwnerRepository.shared.uploadPropertyDocument(propertyId, data: d, mime: mime, docType: doc) { case .success: snack = Str.safety_uploaded; await load(); case .failure(let e): snack = e.shown } }
        }
    }

    private func certLabel(_ c: String) -> String { c == "FIRE_NOC" ? Str.safety_cert_fire_noc : (c == "OCCUPANCY_CERTIFICATE" ? Str.safety_cert_occupancy : Str.safety_cert_structural) }

    private func tri(_ title: String, _ b: Binding<Bool?>) -> some View {
        Picker(title, selection: Binding(get: { b.wrappedValue.map { $0 ? 1 : 0 } ?? -1 }, set: { b.wrappedValue = $0 < 0 ? nil : $0 == 1 })) {
            Text(Str.safety_not_set).tag(-1); Text(Str.inv_yes).tag(1); Text(Str.inv_no).tag(0)
        }
    }

    private func place(_ title: String, _ p: Binding<SafetyPlace>, _ find: String, _ key: String) -> some View {
        Section(title) {
            TextField(Str.safety_place_name, text: p.name)
            TextField(Str.safety_place_phone, text: p.phone).keyboardType(.phonePad)
            TextField(Str.safety_place_address, text: p.address)
            TextField(Str.safety_place_distance, text: Binding(get: { p.wrappedValue.distanceKm.map { Money.plain($0) } ?? "" }, set: { p.wrappedValue.distanceKm = Double($0) })).keyboardType(.decimalPad)
            if let e = errors[key] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
            if let u = SafetyRules.nearbyURL(key == "hospital" ? "hospital" : "police station", near: "") { Link(find, destination: u) }
        }
    }

    private func load() async {
        if case .success(let r) = await SafetyRepository.shared.safety(propertyId) { form = r.form; score = r.score; certs = r.certificates }
    }
    private func save() async {
        errors = SafetyRules.validate(form)
        guard errors.isEmpty else { return }
        switch await SafetyRepository.shared.save(propertyId, form) { case .success(let m): snack = m.nilIfEmpty ?? Str.safety_saved; await load(); case .failure(let e): snack = e.shown }
    }
}

// MARK: - Tenant emergency

struct EmergencyView: View {
    let leaseId: String
    @State private var data: JSON?
    @State private var offline = false
    @State private var ended = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if ended { Text(Str.emergency_ended).foregroundStyle(AppColors.body) }
            if offline { Text(Str.emergency_offline).font(.inter(12)).foregroundStyle(AppColors.amber) }
            if let o = data {
                if let addr = o.obj("property")?.textOrNil("address") { Text(F(Str.emergency_your_address, addr)).font(.inter(13)) }
                Section(Str.emergency_helplines) {
                    let lines = o.arrayAt("helplines").compactMap { h in h.textOrNil("phone").map { (h.text("label"), $0) } }
                    ForEach(lines.isEmpty ? SafetyRules.defaultHelplines : lines, id: \.1) { l in callRow(l.0, l.1) }
                }
                Section(Str.emergency_in_building) {
                    if let s = o.obj("security"), let p = s.textOrNil("phone") { callRow(s.text("name") + (s.bool("available24x7") ? " · \(Str.emergency_247)" : ""), p) }
                    if let l = o.obj("landlord"), let p = l.textOrNil("phoneNumber") { callRow("\(Str.emergency_landlord): \(l.text("fullName"))", p) }
                    ForEach(o.arrayAt("emergencyContacts").compactMap { c in c.textOrNil("phone").map { (c.text("label"), $0) } }, id: \.1) { callRow($0.0, $0.1) }
                    if let f = o.obj("firstAid")?.textOrNil("location") { Text(F(Str.emergency_first_aid, f)).font(.inter(13)) }
                    if let s = o.obj("smokeDetectors")?.textOrNil("locations") { Text(F(Str.emergency_smoke, s)).font(.inter(13)) }
                    if let x = o.textOrNil("instructions") { Text(x).font(.inter(13)) }
                }
                ForEach([(Str.safety_hospital, "nearestHospital"), (Str.safety_police, "nearestPoliceStation")], id: \.1) { t in
                    if let p = SafetyPlace.from(o.obj(t.1)), !p.isEmpty {
                        Section(t.0) {
                            Text(p.name).font(.inter(15, .medium))
                            if !p.address.isEmpty { Text(p.address).font(.inter(12)).foregroundStyle(AppColors.body) }
                            if let d = p.distanceKm { Text(F(Str.emergency_km, Money.plain(d))).font(.inter(12)) }
                            HStack {
                                if !p.phone.isEmpty, let u = Links.call(p.phone) { Button(F(Str.emergency_call, p.name)) { openURL(u) }.buttonStyle(.bordered) }
                                if let u = SafetyRules.directionsURL(p) { Button(Str.visit_directions) { openURL(u) }.buttonStyle(.bordered) }
                            }
                        }
                    }
                }
            } else if !ended { ProgressView(Str.emergency_refreshing) }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.emergency_title)
        .refreshable { await load() }
        .task { if let d = EmergencyCache.load(leaseId).flatMap({ JSON.parse($0) }) { data = d; offline = true }; await load() }
    }

    private func callRow(_ label: String, _ phone: String) -> some View {
        Button { if let u = Links.call(phone) { openURL(u) } } label: {
            HStack { Text(label).foregroundStyle(AppColors.ink); Spacer(); Label(phone, systemImage: "phone.fill").foregroundStyle(AppColors.error) }
        }
        .accessibilityLabel(F(Str.emergency_call, label))
    }

    private func load() async {
        let r = await SafetyRepository.shared.emergency(leaseId)
        ended = r.ended
        if let d = r.0 { data = d }
        if ended { data = nil }
        offline = r.offline
    }
}
