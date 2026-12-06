//
//  Inspections.swift
//  SafeRent
//
//  Property inspections (Android Inspection.kt, InspectionRepositoryImpl, InspectionScreens):
//  schedule (move in / move out / routine), record the report (conditions, furniture, appliances,
//  repairs, handover), photos, acknowledge.
//

import SwiftUI

// MARK: - Model

enum Condition: String, CaseIterable { case good = "GOOD", fair = "FAIR", poor = "POOR", notApplicable = "NOT_APPLICABLE", notInspected = "NOT_INSPECTED"
    var label: String { switch self { case .good: return Str.insp_c_good; case .fair: return Str.insp_c_fair; case .poor: return Str.insp_c_poor; case .notApplicable: return Str.insp_c_na; case .notInspected: return Str.insp_c_not_inspected } }
}

struct InventoryItem: Equatable { var item = "", quantity = "1"; var condition: Condition = .good; var inventoryItemId: String?; var workingStatus: String? }
struct RepairItem: Equatable { var item = "", description = "", priority = "MEDIUM", estimatedCost = "", responsibility = "OWNER", status = "OPEN" }
struct InspectionPhoto: Equatable, Identifiable { var id: String; var category: String; var url: String }

struct Inspection: Equatable, Identifiable {
    var id: String
    var propertyId = "", type = "ROUTINE"
    var unitId: String?, roomId: String?, bedId: String?, leaseId: String?
    var scheduledAt = "", inspectionDate = "", status = "SCHEDULED"
    var conditions: [String: Condition] = [:]
    var furniture: [InventoryItem] = [], appliances: [InventoryItem] = []
    var repairs: [RepairItem] = []
    var existingDamages = "", meterReading = "", keysHandedOver = "", result = "", notes = ""
    var landlordAcknowledgedAt = "", tenantAcknowledgedAt = ""
    var photos: [InspectionPhoto] = []
    var isCompleted: Bool { status == "COMPLETED" }
    var isCancelled: Bool { status == "CANCELLED" }
    var acknowledged: Bool { !landlordAcknowledgedAt.isEmpty || !tenantAcknowledgedAt.isEmpty }
    var shownDate: String { inspectionDate.isEmpty ? scheduledAt : inspectionDate }

    private static func inventory(_ e: JSON?) -> [InventoryItem] {
        (e?.array ?? []).map { InventoryItem(item: $0.text("item"), quantity: $0.textOrNil("quantity") ?? "1", condition: Condition(rawValue: $0.text("condition").uppercased()) ?? .good,
                                             inventoryItemId: $0.textOrNil("inventoryItemId"), workingStatus: $0.textOrNil("workingStatus")) }
    }
    static func from(_ o: JSON) -> Inspection? {
        guard let id = o.textOrNil("id") else { return nil }
        var c: [String: Condition] = [:]
        for k in InspectionRules.conditionKeys { if let v = Condition(rawValue: o.text(k).uppercased()) { c[k] = v } }
        return Inspection(id: id, propertyId: o.text("propertyId"), type: o.textOrNil("type")?.uppercased() ?? "ROUTINE", unitId: o.textOrNil("unitId"), roomId: o.textOrNil("roomId"),
                          bedId: o.textOrNil("bedId"), leaseId: o.textOrNil("leaseId"), scheduledAt: o.text("scheduledAt"), inspectionDate: o.text("inspectionDate"),
                          status: o.textOrNil("status")?.uppercased() ?? "SCHEDULED", conditions: c, furniture: inventory(o["furnitureInventory"]), appliances: inventory(o["applianceInventory"]),
                          repairs: (o["repairRequirements"]?.array ?? []).map { RepairItem(item: $0.text("item"), description: $0.text("description"), priority: $0.textOrNil("priority")?.uppercased() ?? "MEDIUM",
                                                                                           estimatedCost: $0.text("estimatedCost"), responsibility: $0.textOrNil("responsibility")?.uppercased() ?? "OWNER", status: $0.textOrNil("status")?.uppercased() ?? "OPEN") },
                          existingDamages: o.text("existingDamages"), meterReading: o.text("handoverMeterReading"), keysHandedOver: o.text("keysHandedOver"),
                          result: o.text("result").uppercased(), notes: o.text("notes"), landlordAcknowledgedAt: o.text("landlordAcknowledgedAt"), tenantAcknowledgedAt: o.text("tenantAcknowledgedAt"),
                          photos: o.arrayAt("photos").compactMap { p in p.textOrNil("id").map { InspectionPhoto(id: $0, category: p.textOrNil("category")?.uppercased() ?? "OTHER", url: p.textOrNil("url") ?? "/api/v1/files/property-images/\($0)") } })
    }
}

struct InspectionForm: Equatable {
    var complete = true
    var inspectionDate = ""
    var conditions: [String: Condition] = Dictionary(uniqueKeysWithValues: InspectionRules.conditionKeys.map { ($0, Condition.notInspected) })
    var furniture: [InventoryItem] = [], appliances: [InventoryItem] = []
    var repairs: [RepairItem] = []
    var existingDamages = "", meterReading = "", keysHandedOver = "", result = "", notes = ""

    static func from(_ i: Inspection) -> InspectionForm {
        var f = InspectionForm()
        f.inspectionDate = i.inspectionDate
        for k in InspectionRules.conditionKeys { f.conditions[k] = i.conditions[k] ?? .notInspected }
        f.furniture = i.furniture; f.appliances = i.appliances; f.repairs = i.repairs
        f.existingDamages = i.existingDamages; f.meterReading = i.meterReading; f.keysHandedOver = i.keysHandedOver; f.result = i.result; f.notes = i.notes
        return f
    }

    var body: JSON {
        func inv(_ rows: [InventoryItem]) -> [[String: Any]] {
            rows.filter { !$0.item.trimmed.isEmpty }.map { r in
                var o: [String: Any] = ["item": r.item.trimmed, "quantity": Int(r.quantity.trimmed) ?? 0, "condition": r.condition.rawValue]
                if let x = r.inventoryItemId { o["inventoryItemId"] = x }
                if let w = r.workingStatus { o["workingStatus"] = w }
                return o
            }
        }
        var b: [String: Any] = [:]
        if complete { b["status"] = "COMPLETED" }
        if !inspectionDate.isEmpty { b["inspectionDate"] = inspectionDate }
        for (k, v) in conditions { b[k] = v.rawValue }
        b["furnitureInventory"] = inv(furniture)
        b["applianceInventory"] = inv(appliances)
        b["repairRequirements"] = repairs.filter { !$0.item.trimmed.isEmpty }.map { r -> [String: Any] in
            ["item": r.item.trimmed, "description": r.description.trimmed.isEmpty ? NSNull() : r.description.trimmed as Any, "priority": r.priority,
             "estimatedCost": Double(r.estimatedCost).map { $0 as Any } ?? NSNull(), "responsibility": r.responsibility, "status": r.status]
        }
        b["existingDamages"] = existingDamages.trimmed.isEmpty ? NSNull() : existingDamages.trimmed
        b["handoverMeterReading"] = Double(meterReading).map { Money.plain($0) as Any } ?? NSNull()
        b["keysHandedOver"] = Int(keysHandedOver).map { $0 as Any } ?? NSNull()
        b["result"] = result.isEmpty ? NSNull() : result
        b["notes"] = notes.trimmed.isEmpty ? NSNull() : notes.trimmed
        return JSON(any: b)
    }
}

enum InspectionRules {
    static let conditionKeys = ["propertyCondition", "wallCondition", "flooringCondition", "doorsAndWindows", "electricalCondition",
                                "plumbingCondition", "bathroomCondition", "kitchenCondition", "furnitureCondition", "applianceCondition"]
    static func conditionLabel(_ k: String) -> String {
        switch k {
        case "propertyCondition": return Str.insp_a_overall; case "wallCondition": return Str.insp_a_walls; case "flooringCondition": return Str.insp_a_flooring
        case "doorsAndWindows": return Str.insp_a_doors; case "electricalCondition": return Str.insp_a_electrical; case "plumbingCondition": return Str.insp_a_plumbing
        case "bathroomCondition": return Str.insp_a_bathroom; case "kitchenCondition": return Str.insp_a_kitchen; case "furnitureCondition": return Str.insp_a_furniture
        default: return Str.insp_a_appliances
        }
    }
    static let furnitureSuggestions = ["Bed", "Sofa", "Wardrobe", "Dining table", "Chair", "Curtains"]
    static let applianceSuggestions = ["Refrigerator", "Washing machine", "AC", "Geyser", "TV", "Microwave", "Fan", "Inverter"]
    static let photoAreas = ["LIVING_ROOM", "BEDROOM", "KITCHEN", "BATHROOM", "BALCONY", "ENTRANCE", "METER_READING", "OTHER"]
    static func areaLabel(_ a: String) -> String {
        switch a { case "LIVING_ROOM": return Str.insp_area_living; case "BEDROOM": return Str.insp_area_bedroom; case "KITCHEN": return Str.insp_area_kitchen
        case "BATHROOM": return Str.insp_area_bathroom; case "BALCONY": return Str.insp_area_balcony; case "ENTRANCE": return Str.insp_area_entrance; case "METER_READING": return Str.insp_area_meter; default: return Str.insp_area_other }
    }
    static func validate(_ f: InspectionForm) -> [String: String] {
        var e: [String: String] = [:]
        if f.complete && f.inspectionDate.isEmpty { e["inspectionDate"] = Str.insp_err_date }
        for (name, rows) in [("furniture", f.furniture), ("appliances", f.appliances)] {
            for (i, r) in rows.enumerated() where !r.item.trimmed.isEmpty {
                if r.item.trimmed.count > 80 { e["\(name).\(i)"] = Str.insp_err_item }
                if let q = Int(r.quantity), (0...1000).contains(q) {} else { e["\(name).\(i)"] = Str.insp_err_qty }
            }
        }
        for (i, r) in f.repairs.enumerated() where !r.item.trimmed.isEmpty || !r.estimatedCost.isEmpty {
            if !(2...120).contains(r.item.trimmed.count) { e["repairs.\(i)"] = Str.insp_err_repair_item }
            if r.description.count > 1000 { e["repairs.\(i)"] = Str.insp_err_description }
            if !r.estimatedCost.isEmpty { if let c = Double(r.estimatedCost), c >= 0, c <= 10_000_000 {} else { e["repairs.\(i)"] = Str.insp_err_cost } }
        }
        if f.existingDamages.count > 5000 || f.notes.count > 5000 { e["text"] = Str.insp_err_text }
        if !f.keysHandedOver.isEmpty { if let k = Int(f.keysHandedOver), (0...100).contains(k) {} else { e["keys"] = Str.insp_err_keys } }
        if !f.meterReading.isEmpty { if let m = Double(f.meterReading), m >= 0 {} else { e["meter"] = Str.insp_err_meter } }
        return e
    }
    static func typeLabel(_ t: String) -> String {
        switch t { case "MOVE_IN": return Str.insp_type_move_in; case "MOVE_OUT": return Str.insp_type_move_out; case "VERIFICATION": return Str.insp_type_verification; default: return Str.insp_type_routine }
    }
}

final class InspectionRepository {
    static let shared = InspectionRepository()
    private let api = APIClient.shared
    func list(_ pid: String) async -> Result<[Inspection], AppError> {
        Repo.call(await api.send("GET inspections", "GET", "api/v1/properties/\(pid)/inspections", query: ["page": "1", "pageSize": "50"], noCache: true)) { $0.data.arrayAt("items", "inspections").compactMap { Inspection.from($0) } }
    }
    func schedule(_ pid: String, type: String, at: String, unitId: String?, leaseId: String?, notes: String) async -> Result<String, AppError> {
        var b: [String: Any] = ["type": type, "scheduledAt": at]
        if let u = unitId { b["unitId"] = u }
        if let l = leaseId { b["leaseId"] = l }
        if !notes.trimmed.isEmpty { b["notes"] = notes.trimmed }
        return Repo.done(await api.send("POST inspection", "POST", "api/v1/properties/\(pid)/inspections", body: JSON(any: b)))
    }
    func save(_ pid: String, _ id: String, _ f: InspectionForm) async -> Result<String, AppError> {
        Repo.done(await api.send("PATCH inspection", "PATCH", "api/v1/properties/\(pid)/inspections/\(id)", body: f.body))
    }
    func acknowledge(_ pid: String, _ id: String) async -> Result<String, AppError> {
        Repo.done(await api.send("POST inspection ack", "POST", "api/v1/properties/\(pid)/inspections/\(id)/acknowledge"))
    }
    func uploadPhoto(_ pid: String, inspectionId: String, category: String, jpeg: Data) async -> Result<String, AppError> {
        Repo.done(await api.upload("POST inspection photo", "api/v1/properties/\(pid)/images", fields: ["inspectionId": inspectionId, "category": category], files: [("files", "photo.jpg", "image/jpeg", jpeg)]))
    }
}

// MARK: - Screens

struct InspectionsView: View {
    let propertyId: String
    @State private var items: [Inspection] = []
    @State private var loaded = false
    @State private var schedule = false
    @State private var snack: String?

    var body: some View {
        List {
            if loaded && items.isEmpty { Text(Str.insp_empty).foregroundStyle(AppColors.body) }
            ForEach(items) { i in
                NavigationLink { InspectionDetailView(propertyId: propertyId, inspection: i) { Task { await load() } } } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(InspectionRules.typeLabel(i.type)).font(.inter(15, .medium)); Spacer()
                            StatusChip(text: i.isCompleted ? Str.insp_status_completed : (i.isCancelled ? Str.insp_status_cancelled : Str.insp_status_scheduled), tone: i.isCompleted ? .green : (i.isCancelled ? .grey : .amber)) }
                        Text(DateText.dateTime(i.shownDate)).font(.inter(12)).foregroundStyle(AppColors.body)
                        if !i.result.isEmpty { Text("\(Str.insp_result): \(resultLabel(i.result))").font(.inter(12)) }
                    }
                }
            }
        }
        .navigationTitle(Str.insp_title)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { schedule = true } label: { Image(systemName: "plus") }.accessibilityLabel(Str.insp_schedule) } }
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
        .sheet(isPresented: $schedule) { ScheduleInspectionSheet(propertyId: propertyId) { m in schedule = false; snack = m.nilIfEmpty; Task { await load() } } }
    }
    private func load() async { if case .success(let v) = await InspectionRepository.shared.list(propertyId) { items = v }; loaded = true }
}

func resultLabel(_ r: String) -> String { switch r { case "PASSED": return Str.insp_result_passed; case "NEEDS_REPAIRS": return Str.insp_result_repairs; case "FAILED": return Str.insp_result_failed; default: return humanize(r) } }

private struct ScheduleInspectionSheet: View {
    let propertyId: String
    let onDone: (String) -> Void
    @State private var type = "ROUTINE"
    @State private var at = Date().addingTimeInterval(86400)
    @State private var leases: [Lease] = []
    @State private var leaseId: String?
    @State private var notes = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker(Str.insp_type, selection: $type) { ForEach(["MOVE_IN", "MOVE_OUT", "ROUTINE", "VERIFICATION"], id: \.self) { Text(InspectionRules.typeLabel($0)).tag($0) } }
                DatePicker(Str.insp_when, selection: $at, in: Date()...)
                if type == "MOVE_IN" || type == "MOVE_OUT" {
                    if leases.isEmpty { Text(Str.insp_no_lease).font(.inter(12)).foregroundStyle(AppColors.body) }
                    else { Picker(Str.insp_lease, selection: Binding(get: { leaseId ?? "" }, set: { leaseId = $0.isEmpty ? nil : $0 })) { Text(Str.inv_choose).tag(""); ForEach(leases) { Text("\($0.tenantName) · \($0.place)").tag($0.id) } } }
                }
                TextField(Str.insp_schedule_notes, text: $notes, axis: .vertical)
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.insp_schedule)
            .navigationBarTitleDisplayMode(.inline)
            .task { if case .success(let l) = await ManageRepository.shared.leases(propertyId: propertyId, active: true) { leases = l } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.insp_schedule_go) {
                        if (type == "MOVE_IN" || type == "MOVE_OUT") && leaseId == nil { error = Str.insp_pick_lease; return }
                        let lease = leases.first { $0.id == leaseId }
                        Task {
                            switch await InspectionRepository.shared.schedule(propertyId, type: type, at: ISO8601DateFormatter().string(from: at), unitId: lease?.unitId, leaseId: leaseId, notes: notes) {
                            case .success(let m): onDone(m); case .failure(let e): error = e.shown
                            }
                        }
                    }
                }
            }
        }
    }
}

struct InspectionDetailView: View {
    let propertyId: String
    @State var inspection: Inspection
    let onChange: () -> Void
    @State private var form = InspectionForm()
    @State private var editing = false
    @State private var errors: [String: String] = [:]
    @State private var snack: String?
    @State private var area = "LIVING_ROOM"
    @State private var camera = false
    @State private var ack = false
    @State private var uploading = 0

    var body: some View {
        Form {
            if inspection.acknowledged { Text(Str.insp_locked).font(.inter(12)).foregroundStyle(AppColors.body) }
            Section(Str.insp_date) {
                DatePicker(Str.insp_date, selection: Binding(get: { ISODate.parse(form.inspectionDate) ?? Date() }, set: { form.inspectionDate = ISO8601DateFormatter().string(from: $0) }), in: ...Date())
                    .disabled(!editing)
                if let e = errors["inspectionDate"] { Text(e).foregroundStyle(AppColors.error).font(.inter(12)) }
            }
            Section(Str.insp_condition) {
                ForEach(InspectionRules.conditionKeys, id: \.self) { k in
                    Picker(InspectionRules.conditionLabel(k), selection: Binding(get: { form.conditions[k] ?? .notInspected }, set: { form.conditions[k] = $0 })) {
                        ForEach(Condition.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .disabled(!editing)
                }
            }
            inventory(Str.insp_furniture, $form.furniture, InspectionRules.furnitureSuggestions)
            inventory(Str.insp_appliances, $form.appliances, InspectionRules.applianceSuggestions)
            Section(Str.insp_repairs) {
                ForEach(Array(form.repairs.enumerated()), id: \.offset) { i, _ in
                    VStack(alignment: .leading) {
                        TextField(Str.insp_repair_item, text: $form.repairs[i].item)
                        TextField(Str.insp_repair_details, text: $form.repairs[i].description)
                        TextField(Str.insp_repair_cost, text: $form.repairs[i].estimatedCost.money()).keyboardType(.decimalPad)
                        Picker(Str.insp_priority, selection: $form.repairs[i].priority) { Text(Str.insp_p_low).tag("LOW"); Text(Str.insp_p_medium).tag("MEDIUM"); Text(Str.insp_p_high).tag("HIGH"); Text(Str.insp_p_urgent).tag("URGENT") }
                        Picker(Str.insp_who_pays, selection: $form.repairs[i].responsibility) { Text(Str.insp_pay_owner).tag("OWNER"); Text(Str.insp_pay_tenant).tag("TENANT"); Text(Str.insp_pay_shared).tag("SHARED") }
                        Picker(Str.insp_repair_status, selection: $form.repairs[i].status) { Text(Str.insp_rs_open).tag("OPEN"); Text(Str.insp_rs_progress).tag("IN_PROGRESS"); Text(Str.insp_rs_done).tag("DONE") }
                        if let e = errors["repairs.\(i)"] { Text(e).foregroundStyle(AppColors.error).font(.inter(12)) }
                        if editing { Button(Str.insp_remove, role: .destructive) { form.repairs.remove(at: i) } }
                    }
                    .disabled(!editing)
                }
                if editing { Button(Str.insp_add_repair) { form.repairs.append(RepairItem()) } }
            }
            Section(Str.insp_damages) { TextField(Str.insp_damages, text: $form.existingDamages, axis: .vertical).disabled(!editing) }
            Section(Str.insp_handover) {
                TextField(Str.insp_meter, text: $form.meterReading.money()).keyboardType(.decimalPad).disabled(!editing)
                TextField(Str.insp_keys, text: $form.keysHandedOver.digits(max: 3)).keyboardType(.numberPad).disabled(!editing)
            }
            Section(Str.insp_result) {
                Picker(Str.insp_result, selection: $form.result) { Text(Str.inv_choose).tag(""); Text(Str.insp_result_passed).tag("PASSED"); Text(Str.insp_result_repairs).tag("NEEDS_REPAIRS"); Text(Str.insp_result_failed).tag("FAILED") }
                    .disabled(!editing)
                TextField(Str.insp_remarks, text: $form.notes, axis: .vertical).disabled(!editing)
                if editing { Toggle(Str.insp_mark_completed, isOn: $form.complete) }
            }
            Section(Str.insp_photos) {
                if inspection.photos.isEmpty { Text(Str.insp_no_photos).foregroundStyle(AppColors.body) }
                ScrollView(.horizontal) { HStack { ForEach(inspection.photos) { RemoteImage(url: $0.url).frame(width: 90, height: 90).clipShape(RoundedRectangle(cornerRadius: 8)) } } }
                if !inspection.acknowledged {
                    Picker(Str.insp_which_area, selection: $area) { ForEach(InspectionRules.photoAreas, id: \.self) { Text(InspectionRules.areaLabel($0)).tag($0) } }
                    Button(uploading > 0 ? F(Str.insp_uploading, uploading) : Str.insp_add_photo) { camera = true }
                }
            }
            if inspection.isCompleted && inspection.landlordAcknowledgedAt.isEmpty { Button(Str.insp_ack) { ack = true } }
        }
        .tint(AppColors.orange)
        .navigationTitle(InspectionRules.typeLabel(inspection.type))
        .toolbar {
            if !inspection.acknowledged && !inspection.isCancelled {
                ToolbarItem(placement: .confirmationAction) {
                    if editing { Button(Str.insp_save) { Task { await save() } } } else { Button(inspection.isCompleted ? Str.insp_edit_report : Str.insp_record) { editing = true } }
                }
            }
        }
        .onAppear { form = InspectionForm.from(inspection); if form.inspectionDate.isEmpty { form.inspectionDate = inspection.scheduledAt } }
        .snackbar($snack)
        .camera(isPresented: $camera) { d in
            Task {
                uploading += 1
                let r = await InspectionRepository.shared.uploadPhoto(propertyId, inspectionId: inspection.id, category: area, jpeg: d)
                uploading -= 1
                if case .failure(let e) = r { snack = e.shown } else { await reload() }
            }
        }
        .alert(Str.insp_ack_title, isPresented: $ack) {
            Button(Str.insp_ack_confirm) { Task { switch await InspectionRepository.shared.acknowledge(propertyId, inspection.id) { case .success(let m): snack = m.nilIfEmpty; await reload(); case .failure(let e): snack = e.shown } } }
            Button(Str.add_property_cancel, role: .cancel) {}
        } message: { Text(Str.insp_ack_body) }
    }

    private func inventory(_ title: String, _ rows: Binding<[InventoryItem]>, _ suggestions: [String]) -> some View {
        Section(title) {
            ForEach(Array(rows.wrappedValue.enumerated()), id: \.offset) { i, _ in
                HStack {
                    TextField(Str.insp_item, text: rows[i].item)
                    TextField("1", text: rows[i].quantity.digits(max: 4)).keyboardType(.numberPad).frame(width: 44)
                    Picker("", selection: rows[i].condition) { ForEach([Condition.good, .fair, .poor], id: \.self) { Text($0.label).tag($0) } }.labelsHidden()
                    if editing { Button(role: .destructive) { rows.wrappedValue.remove(at: i) } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.borderless) }
                }
                .disabled(!editing)
            }
            if editing {
                Menu(Str.insp_add_item) {
                    ForEach(suggestions, id: \.self) { s in Button(s) { rows.wrappedValue.append(InventoryItem(item: s)) } }
                    Button(Str.inv_doc_other) { rows.wrappedValue.append(InventoryItem()) }
                }
            }
        }
    }

    private func save() async {
        errors = InspectionRules.validate(form)
        guard errors.isEmpty else { return }
        switch await InspectionRepository.shared.save(propertyId, inspection.id, form) {
        case .success(let m): snack = m.nilIfEmpty; editing = false; await reload(); onChange()
        case .failure(let e): snack = e.shown
        }
    }
    private func reload() async {
        if case .success(let list) = await InspectionRepository.shared.list(propertyId), let i = list.first(where: { $0.id == inspection.id }) { inspection = i; form = InspectionForm.from(i) }
    }
}
