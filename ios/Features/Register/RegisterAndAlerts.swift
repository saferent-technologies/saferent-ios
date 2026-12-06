//
//  RegisterAndAlerts.swift
//  SafeRent
//
//  Furniture & appliances register per flat / room (Android Furnishings + RegisterScreens) and
//  tenant home alerts (Android HomeAlerts + HomeAlertSheet).
//

import SwiftUI
import CoreLocation

// MARK: - Register model

enum WorkingStatus: String, CaseIterable { case working = "WORKING", needsRepair = "NEEDS_REPAIR", notWorking = "NOT_WORKING"
    var label: String { switch self { case .working: return Str.reg_w_working; case .needsRepair: return Str.reg_w_needs_repair; case .notWorking: return Str.reg_w_not_working } }
}
struct RegisterPhoto: Equatable, Identifiable { var id: String; var url: String }
struct RegisterRepair: Equatable, Identifiable { var id: String; var repairDate = "", description = "", cost = "", paidBy = "OWNER", doneBy = "", status = "DONE", createdAt = ""; var isOpen: Bool { status != "DONE" } }
struct RegisterItem: Equatable, Identifiable {
    var id: String
    var unitId: String?, roomId: String?
    var name = "", category = "OTHER"
    var quantity = 1
    var brand = "", model = "", purchaseDate = ""
    var condition: Condition = .good
    var workingStatus: WorkingStatus = .working
    var serialNumber = "", notes = ""
    var displayOrder = 0
    var photos: [RegisterPhoto] = []
    var repairs: [RegisterRepair] = []
    var openRepairs = 0
    var isBuilding: Bool { unitId == nil && roomId == nil }

    static func from(_ o: JSON) -> RegisterItem? {
        guard let id = o.textOrNil("id") else { return nil }
        return RegisterItem(id: id, unitId: o.textOrNil("unitId"), roomId: o.textOrNil("roomId"), name: o.text("name"),
                            category: RegisterRules.categories.contains(o.text("category").uppercased()) ? o.text("category").uppercased() : "OTHER",
                            quantity: o.int("quantity", 1), brand: o.text("brand"), model: o.text("model"), purchaseDate: String(o.text("purchaseDate").prefix(10)),
                            condition: Condition(rawValue: o.text("condition").uppercased()) ?? .good, workingStatus: WorkingStatus(rawValue: o.text("workingStatus").uppercased()) ?? .working,
                            serialNumber: o.text("serialNumber"), notes: o.text("notes"), displayOrder: o.int("displayOrder", 0),
                            photos: o.arrayAt("photos").compactMap { p in p.textOrNil("id").map { RegisterPhoto(id: $0, url: p.textOrNil("url") ?? "/api/v1/files/inventory-photos/\($0)") } },
                            repairs: o.arrayAt("repairs").compactMap { x in x.textOrNil("id").map { RegisterRepair(id: $0, repairDate: String(x.text("repairDate").prefix(10)), description: x.text("description"), cost: x.text("cost"), paidBy: x.textOrNil("paidBy")?.uppercased() ?? "OWNER", doneBy: x.text("doneBy"), status: x.textOrNil("status")?.uppercased() ?? "DONE", createdAt: x.text("createdAt")) } }
                                .sorted { $0.repairDate > $1.repairDate },
                            openRepairs: o.int("openRepairs", 0))
    }
}

enum RegisterRules {
    static let categories = ["BEDROOM", "LIVING_ROOM", "KITCHEN", "BATHROOM", "APPLIANCES", "OTHER"]
    static let maxPhotos = 6
    static func categoryLabel(_ c: String) -> String {
        switch c { case "BEDROOM": return Str.reg_cat_bedroom; case "LIVING_ROOM": return Str.reg_cat_living; case "KITCHEN": return Str.reg_cat_kitchen
        case "BATHROOM": return Str.reg_cat_bathroom; case "APPLIANCES": return Str.reg_cat_appliances; default: return Str.reg_cat_other }
    }
    static func validate(_ i: RegisterItem) -> [String: String] {
        var e: [String: String] = [:]
        if !(2...80).contains(i.name.trimmed.count) { e["name"] = Str.reg_err_name }
        if !(1...500).contains(i.quantity) { e["quantity"] = Str.reg_err_qty }
        if i.brand.count > 80 || i.model.count > 80 || i.serialNumber.count > 80 || i.notes.count > 500 { e["text"] = Str.reg_err_long }
        if let d = SimpleDate.parse(i.purchaseDate), d > .today() { e["purchaseDate"] = Str.reg_err_future }
        return e
    }
    static func body(_ i: RegisterItem) -> JSON {
        JSON(any: ["unitId": i.unitId as Any? ?? NSNull(), "roomId": i.roomId as Any? ?? NSNull(), "name": i.name.trimmed, "category": i.category, "quantity": i.quantity,
                   "brand": i.brand.trimmed.isEmpty ? NSNull() : i.brand.trimmed as Any, "model": i.model.trimmed.isEmpty ? NSNull() : i.model.trimmed as Any,
                   "purchaseDate": i.purchaseDate.isEmpty ? NSNull() : i.purchaseDate as Any, "condition": i.condition.rawValue, "workingStatus": i.workingStatus.rawValue,
                   "serialNumber": i.serialNumber.trimmed.isEmpty ? NSNull() : i.serialNumber.trimmed as Any, "notes": i.notes.trimmed.isEmpty ? NSNull() : i.notes.trimmed as Any])
    }
}

final class RegisterRepository {
    static let shared = RegisterRepository()
    private let api = APIClient.shared
    func list(_ pid: String, unitId: String? = nil, roomId: String? = nil) async -> Result<(items: [RegisterItem], suggestions: [String: [String]]), AppError> {
        Repo.call(await api.send("GET inventory", "GET", "api/v1/properties/\(pid)/inventory", query: ["unitId": unitId, "roomId": roomId], noCache: true)) { r in
            var s: [String: [String]] = [:]
            for (k, v) in r.data.obj("suggestions")?.object ?? [:] { s[k.uppercased()] = (v.array ?? []).map(enumText) }
            return (r.data.arrayAt("items", "furnishings").compactMap { RegisterItem.from($0) }, s)
        }
    }
    func save(_ pid: String, _ i: RegisterItem) async -> Result<String, AppError> {
        if i.id.isEmpty { return Repo.done(await api.send("POST inventory", "POST", "api/v1/properties/\(pid)/inventory", body: RegisterRules.body(i))) }
        return Repo.done(await api.send("PATCH inventory", "PATCH", "api/v1/properties/\(pid)/inventory/\(i.id)", body: RegisterRules.body(i)))
    }
    func delete(_ pid: String, _ id: String) async -> Result<String, AppError> { Repo.done(await api.send("DELETE inventory", "DELETE", "api/v1/properties/\(pid)/inventory/\(id)")) }
    func addPhoto(_ pid: String, _ id: String, jpeg: Data) async -> Result<String, AppError> {
        Repo.done(await api.upload("POST inventory photo", "api/v1/properties/\(pid)/inventory/\(id)/photos", files: [("files", "photo.jpg", "image/jpeg", jpeg)]))
    }
    func deletePhoto(_ pid: String, _ id: String, _ photoId: String) async -> Result<String, AppError> { Repo.done(await api.send("DELETE inventory photo", "DELETE", "api/v1/properties/\(pid)/inventory/\(id)/photos/\(photoId)")) }
    func addRepair(_ pid: String, _ id: String, _ r: RegisterRepair) async -> Result<String, AppError> {
        var b: [String: Any] = ["repairDate": r.repairDate, "description": r.description.trimmed, "paidBy": r.paidBy, "status": r.status, "doneBy": r.doneBy.trimmed.isEmpty ? NSNull() : r.doneBy.trimmed]
        b["cost"] = Double(r.cost).map { $0 as Any } ?? NSNull()
        return Repo.done(await api.send("POST inventory repair", "POST", "api/v1/properties/\(pid)/inventory/\(id)/repairs", body: JSON(any: b)))
    }
    func markRepairDone(_ pid: String, _ id: String, _ rid: String) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH inventory repair", "PATCH", "api/v1/properties/\(pid)/inventory/\(id)/repairs/\(rid)", body: JSON(any: ["status": "DONE"])))
    }
}

struct RegisterView: View {
    let propertyId: String
    @State private var items: [RegisterItem] = []
    @State private var suggestions: [String: [String]] = [:]
    @State private var places: [(id: String?, room: Bool, label: String)] = []
    @State private var edit: RegisterItem?
    @State private var snack: String?

    var body: some View {
        List {
            ForEach(places, id: \.label) { p in
                let list = items.filter { p.id == nil ? $0.isBuilding : (p.room ? $0.roomId == p.id : $0.unitId == p.id) }
                Section(p.label) {
                    if list.isEmpty { Text(Str.reg_empty_place).foregroundStyle(AppColors.body) }
                    ForEach(list) { i in
                        NavigationLink { RegisterItemView(propertyId: propertyId, item: i) { Task { await load() } } } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("\(i.name) × \(i.quantity)").font(.inter(15, .medium))
                                    Text([RegisterRules.categoryLabel(i.category), [i.brand, i.model].filter { !$0.isEmpty }.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                                }
                                Spacer()
                                if i.workingStatus != .working { StatusChip(text: i.workingStatus.label, tone: .red) }
                            }
                        }
                    }
                    Button(Str.reg_add_here) { edit = RegisterItem(id: "", unitId: p.room ? nil : p.id, roomId: p.room ? p.id : nil) }
                }
            }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.reg_title)
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
        .sheet(item: $edit) { i in RegisterEditSheet(propertyId: propertyId, item: i, suggestions: suggestions[i.category] ?? []) { m in edit = nil; snack = m.nilIfEmpty; Task { await load() } } }
    }

    private func load() async {
        if places.isEmpty, case .success(let p) = await PropertyRepository.shared.property(propertyId) {
            places = [(nil, false, Str.reg_building)] + p.units.map { ($0.id, false, "\($0.unitNumber)") } + p.rooms.map { ($0.id, true, F(Str.add_property_room_n, $0.roomNumber)) }
        }
        if case .success(let r) = await RegisterRepository.shared.list(propertyId) { items = r.items; suggestions = r.suggestions }
    }
}

extension RegisterItem: Hashable { func hash(into h: inout Hasher) { h.combine(id); h.combine(unitId); h.combine(roomId) } }

private struct RegisterEditSheet: View {
    let propertyId: String
    @State var item: RegisterItem
    let suggestions: [String]
    let onDone: (String) -> Void
    @State private var errors: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker(Str.reg_category, selection: $item.category) { ForEach(RegisterRules.categories, id: \.self) { Text(RegisterRules.categoryLabel($0)).tag($0) } }
                TextField(Str.reg_name, text: $item.name)
                if !suggestions.isEmpty && item.name.isEmpty { ScrollView(.horizontal) { HStack { ForEach(suggestions, id: \.self) { s in Button(s) { item.name = s }.buttonStyle(.bordered).controlSize(.small) } } } }
                if let e = errors["name"] { Text(e).foregroundStyle(AppColors.error).font(.inter(12)) }
                Stepper("\(Str.reg_quantity): \(item.quantity)", value: $item.quantity, in: 1...500)
                TextField(Str.reg_brand_optional, text: $item.brand)
                TextField(Str.reg_model_optional, text: $item.model)
                DateField(label: Str.reg_purchase_date_optional, iso: $item.purchaseDate, range: Date().addingTimeInterval(-40 * 365 * 86400)...Date())
                Picker(Str.reg_condition, selection: $item.condition) { ForEach([Condition.good, .fair, .poor], id: \.self) { Text($0.label).tag($0) } }
                Picker(Str.reg_working, selection: $item.workingStatus) { ForEach(WorkingStatus.allCases, id: \.self) { Text($0.label).tag($0) } }
                TextField(Str.reg_serial_optional, text: $item.serialNumber)
                TextField(Str.reg_notes_optional, text: $item.notes, axis: .vertical)
                if let e = errors["text"] ?? errors["purchaseDate"] { Text(e).foregroundStyle(AppColors.error).font(.inter(12)) }
            }
            .tint(AppColors.orange)
            .navigationTitle(item.id.isEmpty ? Str.reg_add : Str.reg_edit_title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.reg_save) {
                        errors = RegisterRules.validate(item)
                        guard errors.isEmpty else { return }
                        Task { switch await RegisterRepository.shared.save(propertyId, item) { case .success(let m): onDone(m); case .failure(let e): errors = ["text": e.shown ?? ""] } }
                    }
                }
            }
        }
    }
}

struct RegisterItemView: View {
    let propertyId: String
    @State var item: RegisterItem
    let onChange: () -> Void
    @State private var edit = false
    @State private var confirmDelete = false
    @State private var camera = false
    @State private var repair: RegisterRepair?
    @State private var snack: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                KeyValueRow(key: Str.reg_category, value: RegisterRules.categoryLabel(item.category))
                KeyValueRow(key: Str.reg_quantity, value: String(item.quantity))
                if !item.brand.isEmpty { KeyValueRow(key: Str.reg_brand, value: item.brand) }
                if !item.model.isEmpty { KeyValueRow(key: Str.reg_model, value: item.model) }
                if !item.purchaseDate.isEmpty { KeyValueRow(key: Str.reg_purchase_date, value: DateText.pretty(item.purchaseDate)) }
                KeyValueRow(key: Str.reg_condition, value: item.condition.label)
                KeyValueRow(key: Str.reg_working, value: item.workingStatus.label)
                if !item.notes.isEmpty { Text(item.notes).font(.inter(13)) }
            }
            Section(F(Str.reg_add_photos, item.photos.count, RegisterRules.maxPhotos)) {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(item.photos) { p in
                            RemoteImage(url: p.url).frame(width: 90, height: 90).clipShape(RoundedRectangle(cornerRadius: 8))
                                .contextMenu { Button(Str.reg_delete_photo, role: .destructive) { Task { await act(RegisterRepository.shared.deletePhoto(propertyId, item.id, p.id)) } } }
                        }
                    }
                }
                if item.photos.count < RegisterRules.maxPhotos { Button(Str.add_property_take_photo) { camera = true } }
            }
            Section(Str.reg_repairs) {
                if item.repairs.isEmpty { Text(Str.reg_no_repairs).foregroundStyle(AppColors.body) }
                ForEach(item.repairs) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.description).font(.inter(14, .medium))
                        Text([DateText.pretty(r.repairDate), r.cost.isEmpty ? "" : Money.rupees(r.cost), r.paidBy == "TENANT" ? Str.reg_paid_tenant : (r.paidBy == "SHARED" ? Str.reg_paid_shared : Str.reg_paid_owner), r.doneBy.isEmpty ? "" : F(Str.reg_done_by_value, r.doneBy)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.inter(12)).foregroundStyle(AppColors.body)
                        if r.isOpen { Button(Str.reg_mark_done) { Task { await act(RegisterRepository.shared.markRepairDone(propertyId, item.id, r.id)) } }.font(.inter(13)) }
                    }
                }
                Button(Str.reg_add_repair) { repair = RegisterRepair(id: "", repairDate: SimpleDate.today().iso) }
            }
            Section { Button(Str.reg_delete, role: .destructive) { confirmDelete = true } }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(item.name)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Str.reg_edit) { edit = true } } }
        .snackbar($snack)
        .camera(isPresented: $camera) { d in Task { await act(RegisterRepository.shared.addPhoto(propertyId, item.id, jpeg: d)) } }
        .sheet(isPresented: $edit) { RegisterEditSheet(propertyId: propertyId, item: item, suggestions: []) { m in edit = false; snack = m.nilIfEmpty; Task { await reload() } } }
        .sheet(item: $repair) { r in RepairSheet(repair: r) { nr in repair = nil; Task { await act(RegisterRepository.shared.addRepair(propertyId, item.id, nr)) } } }
        .confirmationDialog(Str.reg_delete_title, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(Str.reg_delete, role: .destructive) { Task { if case .success = await RegisterRepository.shared.delete(propertyId, item.id) { onChange(); dismiss() } } }
        } message: { Text(Str.reg_delete_body) }
    }

    private func act(_ r: Result<String, AppError>) async {
        switch r { case .success(let m): snack = m.nilIfEmpty; await reload(); case .failure(let e): snack = e.shown }
    }
    private func reload() async {
        if case .success(let r) = await RegisterRepository.shared.list(propertyId), let i = r.items.first(where: { $0.id == item.id }) { item = i }
        onChange()
    }
}

extension RegisterRepair: Hashable { func hash(into h: inout Hasher) { h.combine(id) } }

private struct RepairSheet: View {
    @State var repair: RegisterRepair
    let onSave: (RegisterRepair) -> Void
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                DateField(label: Str.reg_repair_date, iso: $repair.repairDate, range: Date().addingTimeInterval(-10 * 365 * 86400)...Date())
                TextField(Str.reg_repair_what, text: $repair.description, axis: .vertical)
                TextField(Str.reg_repair_cost, text: $repair.cost.money()).keyboardType(.decimalPad)
                Picker(Str.req_who_paid, selection: $repair.paidBy) { Text(Str.reg_paid_owner).tag("OWNER"); Text(Str.reg_paid_tenant).tag("TENANT"); Text(Str.reg_paid_shared).tag("SHARED") }
                TextField(Str.reg_done_by, text: $repair.doneBy)
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.reg_add_repair)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.reg_save_repair) {
                        if repair.repairDate.isEmpty { error = Str.reg_err_date_required; return }
                        if !(3...1000).contains(repair.description.trimmed.count) { error = Str.reg_err_description; return }
                        onSave(repair)
                    }
                }
            }
        }
    }
}

/// Tenant view of what's provided in their home.
struct TenantFurnitureView: View {
    let propertyId: String
    let unitId: String?
    let roomId: String?
    @State private var items: [RegisterItem] = []
    var body: some View {
        List {
            if items.isEmpty { Text(Str.reg_empty_place).foregroundStyle(AppColors.body) }
            ForEach(items) { i in
                VStack(alignment: .leading) {
                    Text("\(i.name) × \(i.quantity)").font(.inter(15, .medium))
                    Text([RegisterRules.categoryLabel(i.category), i.condition.label, i.workingStatus.label].joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                }
            }
        }
        .navigationTitle(Str.reg_tenant_title)
        .task {
            if case .success(let r) = await RegisterRepository.shared.list(propertyId, unitId: unitId, roomId: roomId) {
                items = r.items.filter { $0.isBuilding || (unitId != nil && $0.unitId == unitId) || (roomId != nil && $0.roomId == roomId) }
            }
        }
    }
}

// MARK: - Home alerts

struct HomeAlert: Equatable {
    var enabled = false
    var latitude: Double?, longitude: Double?
    var areaLabel = "", locality = "", city = ""
    var radiusKm = 5
    var maxRent: Int?
    var propertyTypes: Set<String> = []
    var hasWhere: Bool { (latitude != nil && longitude != nil) || !locality.isEmpty || !city.isEmpty }
    static func from(_ d: JSON) -> HomeAlert {
        let o = d.obj("alert") ?? d.obj("homeAlert") ?? d
        return HomeAlert(enabled: o.bool("enabled"), latitude: o.double("latitude"), longitude: o.double("longitude"), areaLabel: o.text("areaLabel"),
                         locality: o.text("locality"), city: o.text("city"), radiusKm: o.int("radiusKm", 5), maxRent: o.int("maxRent"),
                         propertyTypes: Set((o["propertyTypes"]?.array ?? []).map(enumText)))
    }
    var body: JSON {
        var b: [String: Any] = ["enabled": enabled, "radiusKm": radiusKm, "maxRent": maxRent.map { $0 as Any } ?? NSNull(), "propertyTypes": propertyTypes.sorted()]
        if let a = latitude { b["latitude"] = a }
        if let a = longitude { b["longitude"] = a }
        if !areaLabel.isEmpty { b["areaLabel"] = areaLabel }
        if !locality.isEmpty { b["locality"] = locality }
        if !city.isEmpty { b["city"] = city }
        return JSON(any: b)
    }
}

struct HomeAlertView: View {
    @State private var alert = HomeAlert()
    @State private var saving = false
    @State private var locating = false
    @State private var askLocation = false
    @State private var snack: String?
    @State private var search = ""
    @State private var suggestions: [LocationSuggestion] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Text(Str.alert_body).font(.inter(13)).foregroundStyle(AppColors.body)
            Toggle(Str.alert_open_to, isOn: $alert.enabled).tint(AppColors.orange)
            Section(Str.alert_where) {
                if alert.hasWhere { Label(alert.areaLabel.isEmpty ? [alert.locality, alert.city].filter { !$0.isEmpty }.joined(separator: ", ") : alert.areaLabel, systemImage: "mappin") }
                else { Text(Str.alert_area_missing).foregroundStyle(AppColors.body) }
                TextField(Str.alert_area_hint, text: $search).onChange(of: search) { _, q in
                    Task { if q.trimmed.count >= 2, case .success(let s) = await BrowseRepository.shared.locations(q) { suggestions = s } else { suggestions = [] } }
                }
                ForEach(suggestions) { s in Button(s.label) { alert.locality = s.filter.locality ?? ""; alert.city = s.filter.city ?? ""; alert.areaLabel = s.label; alert.latitude = s.latitude; alert.longitude = s.longitude; suggestions = []; search = "" } }
                Button(locating ? Str.alert_locating : (alert.latitude == nil ? Str.alert_use_location : Str.alert_update_location)) { useLocation() }.disabled(locating)
            }
            Section {
                Picker(Str.alert_radius, selection: $alert.radiusKm) { ForEach([2, 5, 10, 20], id: \.self) { Text(F(Str.alert_km, $0)).tag($0) } }
                Picker(Str.alert_budget, selection: Binding(get: { alert.maxRent ?? 0 }, set: { alert.maxRent = $0 == 0 ? nil : $0 })) {
                    Text(Str.alert_any).tag(0); ForEach([10_000, 15_000, 20_000, 30_000, 50_000], id: \.self) { Text(Money.rupees(String($0))).tag($0) }
                }
            }
            Section(Str.alert_types) {
                ForEach([("APARTMENT", Str.explore_chip_apartment), ("INDEPENDENT_HOUSE", Str.explore_chip_house), ("VILLA", Str.explore_chip_villa), ("PG", Str.explore_chip_pg)], id: \.0) { t in
                    Toggle(t.1, isOn: Binding(get: { alert.propertyTypes.contains(t.0) }, set: { if $0 { alert.propertyTypes.insert(t.0) } else { alert.propertyTypes.remove(t.0) } })).tint(AppColors.orange)
                }
                Text(Str.alert_types_hint).font(.inter(11)).foregroundStyle(AppColors.body)
            }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.alert_title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Str.alert_save) {
                    Task {
                        saving = true
                        let r = await APIClient.shared.send("PUT home-alert", "PUT", "api/v1/me/home-alert", body: alert.body)
                        saving = false
                        switch r { case .success: snack = alert.enabled ? Str.alert_saved_on : Str.alert_saved_off; case .failure(let e): snack = e.shown }
                    }
                }
                .disabled(saving || (alert.enabled && !alert.hasWhere))
            }
        }
        .snackbar($snack)
        .task { if case .success(let r) = await APIClient.shared.send("GET home-alert", "GET", "api/v1/me/home-alert", noCache: true) { alert = HomeAlert.from(r.data) } }
        .sheet(isPresented: $askLocation) {
            PermissionSheet.location(onAllow: { askLocation = false; Task { if await LocationHelper.shared.requestPermission() { useLocation() } } }, onNotNow: { askLocation = false })
        }
    }

    private func useLocation() {
        let loc = LocationHelper.shared
        if !loc.isAllowed { if loc.needsAsk { askLocation = true } else { snack = Str.alert_no_location }; return }
        locating = true
        Task {
            defer { locating = false }
            guard let fix = await loc.fix() else { snack = Str.alert_no_location; return }
            alert.latitude = fix.coordinate.latitude; alert.longitude = fix.coordinate.longitude
            if case .success(let g) = await loc.place(for: fix) { alert.areaLabel = [g.locality, g.city].filter { !$0.isEmpty }.joined(separator: ", "); alert.locality = ""; alert.city = "" }
        }
    }
}
