//
//  Visits.swift
//  SafeRent
//
//  Visit booking (Android Visits.kt, VisitRepositoryImpl, VisitScreens): host availability and requests,
//  tenant slot booking, my visits with cancel and feedback. Times are shown in IST.
//

import SwiftUI

// MARK: - Model

struct WeeklyWindow: Equatable { var day: Int; var start: String; var end: String }

struct VisitSettings: Equatable {
    var enabled = false, approvalMode = "MANUAL", slotMinutes = 30, capacityPerSlot = 1, minNoticeHours = 4, maxDaysAhead = 14
    var weekly: [WeeklyWindow] = []
    var blockedDates: [String] = []
    var hostId: String?
    var instructions = ""

    static func from(_ o: JSON?) -> VisitSettings {
        guard let o else { return VisitSettings() }
        return VisitSettings(enabled: o.bool("enabled"), approvalMode: o.textOrNil("approvalMode")?.uppercased() ?? "MANUAL", slotMinutes: o.int("slotMinutes", 30),
                             capacityPerSlot: o.int("capacityPerSlot", 1), minNoticeHours: o.int("minNoticeHours", 4), maxDaysAhead: o.int("maxDaysAhead", 14),
                             weekly: o.arrayAt("weekly").map { WeeklyWindow(day: $0.int("day", 0), start: $0.text("start"), end: $0.text("end")) },
                             blockedDates: (o["blockedDates"]?.array ?? []).map { String($0.string.prefix(10)) }, hostId: o.textOrNil("hostId"), instructions: o.text("instructions"))
    }
    var body: JSON {
        JSON(any: ["enabled": enabled, "approvalMode": approvalMode, "slotMinutes": slotMinutes, "capacityPerSlot": capacityPerSlot,
                   "minNoticeHours": minNoticeHours, "maxDaysAhead": maxDaysAhead,
                   "weekly": weekly.map { ["day": $0.day, "start": $0.start, "end": $0.end] },
                   "blockedDates": Array(Set(blockedDates)).sorted(), "hostId": hostId as Any? ?? NSNull(),
                   "instructions": instructions.trimmed.isEmpty ? NSNull() : instructions.trimmed as Any])
    }
}

struct VisitHost: Equatable, Identifiable { var id: String; var fullName: String; var role = "" }
struct VisitSlot: Equatable, Hashable { var start: String; var end: String; var remaining = 1 }
struct SlotDay: Equatable, Identifiable { var date: String; var weekday: Int; var slots: [VisitSlot]; var id: String { date } }
struct VisitSlots: Equatable { var enabled = false, approvalMode = "MANUAL", slotMinutes = 30, maxDaysAhead = 14; var days: [SlotDay] = []; var myUpcoming: (id: String, at: String, status: String)?
    static func == (a: VisitSlots, b: VisitSlots) -> Bool { a.days == b.days && a.enabled == b.enabled }
}
struct VisitFeedback: Equatable { var rating: Int; var interested: Bool; var comment = ""; var at = "" }

struct Visit: Equatable, Identifiable {
    var id: String
    var propertyId = "", propertyCode = "", propertyTitle = "", locality = "", city = ""
    var unitId: String?, bedId: String?
    var scheduledAt = "", endsAt = "", status = "REQUESTED"
    var visitors = 1
    var note = "", address = ""
    var latitude: Double?, longitude: Double?
    var hostName = "", hostPhone = "", instructions = "", rejectReason = "", cancelReason = "", cancelledBy = ""
    var canCancel = false, canGiveFeedback = false
    var feedback: VisitFeedback?
    var source = "", visitorName = "", visitorPhone = "", hostId = "", outcome = "", confirmedAt = "", completedAt = "", createdAt = ""
    var place: String { [locality, city].filter { !$0.isEmpty }.joined(separator: ", ") }
    var isOpen: Bool { status == "REQUESTED" || status == "SCHEDULED" }

    static func from(_ o: JSON) -> Visit? {
        guard let id = o.textOrNil("id") else { return nil }
        let p = o.obj("property"), host = o.obj("host"), v = o.obj("visitor"), loc = o.obj("location"), fb = o.obj("feedback")
        return Visit(id: id, propertyId: p?.text("id") ?? "", propertyCode: p?.text("code") ?? "", propertyTitle: p?.text("title") ?? "", locality: p?.text("locality") ?? "", city: p?.text("city") ?? "",
                     unitId: o.textOrNil("unitId"), bedId: o.textOrNil("bedId"), scheduledAt: o.text("scheduledAt"), endsAt: o.text("endsAt"),
                     status: o.textOrNil("status")?.uppercased() ?? "REQUESTED", visitors: o.int("visitors", 1), note: o.textOrNil("note") ?? o.text("visitorNote"),
                     address: o.text("address"), latitude: loc?.double("latitude"), longitude: loc?.double("longitude"), hostName: host?.text("fullName") ?? "",
                     hostPhone: host?.text("phoneNumber") ?? "", instructions: o.text("instructions"), rejectReason: o.text("rejectReason"), cancelReason: o.text("cancelReason"),
                     cancelledBy: o.text("cancelledBy").uppercased(), canCancel: o.bool("canCancel"), canGiveFeedback: o.bool("canGiveFeedback"),
                     feedback: fb.map { VisitFeedback(rating: $0.int("rating", 0), interested: $0.bool("interested"), comment: $0.text("comment"), at: $0.text("at")) },
                     source: o.text("source").uppercased(), visitorName: v?.text("fullName") ?? "", visitorPhone: v?.text("phoneNumber") ?? "", hostId: host?.text("id") ?? "",
                     outcome: o.text("outcome"), confirmedAt: o.text("confirmedAt"), completedAt: o.text("completedAt"), createdAt: o.text("createdAt"))
    }
}

enum VisitRules {
    static let ist = TimeZone(identifier: "Asia/Kolkata")!
    static let slotLengths = [15, 30, 45, 60]
    static let maxWindows = 21, maxBlocked = 60
    static func minutes(_ t: String) -> Int? {
        guard t.range(of: "^([01]\\d|2[0-3]):([0-5]\\d)$", options: .regularExpression) != nil else { return nil }
        let p = t.split(separator: ":"); return Int(p[0])! * 60 + Int(p[1])!
    }
    static func validate(_ s: VisitSettings) -> [String: String] {
        var e: [String: String] = [:]
        if s.instructions.trimmed.count > 300 { e["instructions"] = Str.visit_err_instructions }
        if s.blockedDates.count > maxBlocked || s.weekly.count > maxWindows { e["weekly"] = Str.visit_err_too_many }
        guard s.enabled else { return e }
        if s.weekly.isEmpty { e["weekly"] = Str.visit_err_no_windows }
        for (i, w) in s.weekly.enumerated() {
            guard let a = minutes(w.start), let b = minutes(w.end) else { e["weekly.\(i)"] = Str.visit_err_time; continue }
            if b - a < 30 { e["weekly.\(i)"] = Str.visit_err_short }
        }
        for day in Set(s.weekly.map(\.day)) {
            let list = s.weekly.enumerated().filter { $0.element.day == day }.compactMap { x -> (Int, Int, Int)? in
                guard let a = minutes(x.element.start), let b = minutes(x.element.end) else { return nil }; return (x.offset, a, b)
            }.sorted { $0.1 < $1.1 }
            for (x, y) in zip(list, list.dropFirst()) where y.1 < x.2 { e["weekly.\(y.0)"] = Str.visit_err_overlap }
        }
        return e
    }
    static let weekends = [WeeklyWindow(day: 6, start: "10:00", end: "13:00"), WeeklyWindow(day: 0, start: "10:00", end: "13:00")]
    static let weekdayEvenings = (1...5).map { WeeklyWindow(day: $0, start: "18:00", end: "20:00") }
    private static func fmt(_ p: String) -> DateFormatter { let f = DateFormatter(); f.locale = Locale(identifier: "en_IN"); f.timeZone = ist; f.dateFormat = p; return f }
    static func time(_ iso: String) -> String { ISODate.parse(iso).map { fmt("h:mm a").string(from: $0) } ?? "" }
    static func dateTime(_ iso: String) -> String { ISODate.parse(iso).map { fmt("EEE d MMM, h:mm a").string(from: $0) } ?? "" }
    static func dayParts(_ date: String) -> (String, String, String) {
        guard let d = SimpleDate.parse(date) else { return ("", date, "") }
        var c = Calendar(identifier: .gregorian); c.timeZone = ist
        let dt = c.date(from: DateComponents(year: d.year, month: d.month, day: d.day)) ?? Date()
        return (fmt("EEE").string(from: dt), String(d.day), fmt("MMM").string(from: dt))
    }
    static func isPast(_ iso: String) -> Bool { (ISODate.parse(iso).map { $0 <= Date() }) ?? false }
    static func dayName(_ d: Int) -> String { [Str.visit_d_sun, Str.visit_d_mon, Str.visit_d_tue, Str.visit_d_wed, Str.visit_d_thu, Str.visit_d_fri, Str.visit_d_sat][max(0, min(6, d))] }
    static func statusText(_ v: Visit, host: Bool) -> String {
        switch v.status {
        case "REQUESTED": return host ? Str.visit_s_waiting_you : Str.visit_s_waiting
        case "SCHEDULED": return Str.visit_s_confirmed
        case "REJECTED": return Str.visit_s_declined
        case "COMPLETED": return Str.visit_s_done
        case "NO_SHOW": return Str.visit_s_no_show
        default: return Str.visit_s_cancelled
        }
    }
}

final class VisitRepository {
    static let shared = VisitRepository()
    private let api = APIClient.shared
    func settings(_ pid: String) async -> Result<(VisitSettings, [VisitHost]), AppError> {
        Repo.call(await api.send("GET visit-settings", "GET", "api/v1/properties/\(pid)/visit-settings", noCache: true)) { r in
            (VisitSettings.from(r.data.obj("settings")), r.data.arrayAt("hosts").map { VisitHost(id: $0.text("id"), fullName: $0.text("fullName"), role: $0.text("role").uppercased()) })
        }
    }
    func saveSettings(_ pid: String, _ s: VisitSettings) async -> Result<String, AppError> { Repo.done(await api.send("PUT visit-settings", "PUT", "api/v1/properties/\(pid)/visit-settings", body: s.body)) }
    func slots(_ pid: String, from: String?, days: Int = 7) async -> Result<VisitSlots, AppError> {
        Repo.call(await api.send("GET visit-slots", "GET", "api/v1/browse/\(pid)/visit-slots", query: ["from": from, "days": String(min(max(days, 1), 31))], noCache: true)) { r in
            let o = r.data
            return VisitSlots(enabled: o.bool("enabled"), approvalMode: o.textOrNil("approvalMode")?.uppercased() ?? "MANUAL", slotMinutes: o.int("slotMinutes", 30), maxDaysAhead: o.int("maxDaysAhead", 14),
                              days: o.arrayAt("days").map { x in SlotDay(date: String(x.text("date").prefix(10)), weekday: x.int("weekday", 0), slots: x.arrayAt("slots").map { VisitSlot(start: $0.text("start"), end: $0.text("end"), remaining: $0.int("remaining", 1)) }) },
                              myUpcoming: o.obj("myUpcomingVisit").map { ($0.text("id"), $0.text("scheduledAt"), $0.text("status").uppercased()) })
        }
    }
    func book(_ pid: String, start: String, unitId: String?, bedId: String?, visitors: Int, note: String) async -> Result<String, AppError> {
        var b: [String: Any] = ["start": start, "visitors": min(max(visitors, 1), 10)]
        if let u = unitId { b["unitId"] = u }
        if let bd = bedId { b["bedId"] = bd }
        if !note.trimmed.isEmpty { b["note"] = String(note.trimmed.prefix(300)) }
        return Repo.done(await api.send("POST visit", "POST", "api/v1/browse/\(pid)/visits", body: JSON(any: b)))
    }
    func myVisits(upcoming: Bool) async -> Result<[Visit], AppError> {
        Repo.call(await api.send("GET my visits", "GET", "api/v1/my/visits", query: ["upcoming": upcoming ? "true" : nil, "page": "1", "pageSize": "50"], noCache: true)) { $0.data.arrayAt("items").compactMap { Visit.from($0) } }
    }
    func cancelMine(_ id: String, reason: String) async -> Result<String, AppError> { Repo.done(await api.send("POST my visit cancel", "POST", "api/v1/my/visits/\(id)/cancel", body: JSON(any: ["reason": reason.trimmed]))) }
    func feedback(_ id: String, rating: Int, interested: Bool, comment: String) async -> Result<String, AppError> {
        var b: [String: Any] = ["rating": min(max(rating, 1), 5), "interested": interested]
        if !comment.trimmed.isEmpty { b["comment"] = comment.trimmed }
        return Repo.done(await api.send("POST visit feedback", "POST", "api/v1/my/visits/\(id)/feedback", body: JSON(any: b)))
    }
    func hostVisits(_ pid: String?) async -> Result<[Visit], AppError> {
        Repo.call(await api.send("GET host visits", "GET", "api/v1/visits", query: ["propertyId": pid, "page": "1", "pageSize": "50"], noCache: true)) { $0.data.arrayAt("items").compactMap { Visit.from($0) } }
    }
    func hostAction(_ id: String, _ action: String, reason: String? = nil, outcome: String? = nil) async -> Result<String, AppError> {
        var b: [String: Any] = [:]
        if let r = reason?.trimmed, !r.isEmpty { b["reason"] = r }
        if let o = outcome?.trimmed, !o.isEmpty { b["outcome"] = String(o.prefix(300)) }
        return Repo.done(await api.send("POST visit \(action)", "POST", "api/v1/visits/\(id)/\(action)", body: JSON(any: b)))
    }
}

// MARK: - Host

struct HostVisitsView: View {
    let propertyId: String?
    @State private var availability = false
    @State private var visits: [Visit] = []
    @State private var settings = VisitSettings()
    @State private var hosts: [VisitHost] = []
    @State private var errors: [String: String] = [:]
    @State private var snack: String?
    @State private var ask: (Visit, String)?
    @State private var askText = ""
    @State private var addDate = false
    @State private var newDate = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if propertyId != nil {
                Picker("", selection: $availability) { Text(Str.visit_tab_requests).tag(false); Text(Str.visit_tab_availability).tag(true) }.pickerStyle(.segmented).listRowBackground(Color.clear)
            }
            if availability { settingsForm } else { requests }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.visit_host_title)
        .toolbar { if availability { ToolbarItem(placement: .confirmationAction) { Button(Str.visit_save) { Task { await save() } } } } }
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
        .alert(ask?.1 == "complete" ? Str.visit_done_title : Str.visit_decline_title, isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } })) {
            TextField(ask?.1 == "complete" ? Str.visit_outcome : Str.visit_reason, text: $askText)
            Button(Str.visit_send) { if let a = ask { Task { await act(a.0, a.1, text: askText) } } }
            Button(Str.add_property_cancel, role: .cancel) {}
        }
    }

    @ViewBuilder private var requests: some View {
        let confirm = visits.filter { $0.status == "REQUESTED" }.sorted { $0.scheduledAt < $1.scheduledAt }
        let upcoming = visits.filter { $0.status == "SCHEDULED" }.sorted { $0.scheduledAt < $1.scheduledAt }
        let past = visits.filter { !$0.isOpen }.sorted { $0.scheduledAt > $1.scheduledAt }
        if visits.isEmpty { Text(Str.visit_none_host).foregroundStyle(AppColors.body) }
        if !confirm.isEmpty { Section(Str.visit_section_confirm) { ForEach(confirm) { row($0) } } }
        if !upcoming.isEmpty { Section(Str.visit_section_upcoming) { ForEach(upcoming) { row($0) } } }
        if !past.isEmpty { Section(Str.visit_section_past) { ForEach(past) { row($0) } } }
    }

    private func row(_ v: Visit) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(VisitRules.dateTime(v.scheduledAt)).font(.inter(15, .medium)); Spacer(); StatusChip(text: VisitRules.statusText(v, host: true), tone: v.status == "SCHEDULED" ? .green : (v.status == "REQUESTED" ? .amber : .grey)) }
            Text("\(v.visitorName) · \(F(Str.inv_people + ": %d", v.visitors))").font(.inter(13))
            Text([v.propertyTitle, v.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
            if !v.note.isEmpty { Text(v.note).font(.inter(12)) }
            if !v.outcome.isEmpty { Text(F(Str.visit_outcome_value, v.outcome)).font(.inter(12)).foregroundStyle(AppColors.body) }
            if let f = v.feedback, f.interested { StatusChip(text: Str.visit_interested_tag, tone: .green) }
            HStack {
                if v.status == "REQUESTED" && !VisitRules.isPast(v.scheduledAt) { Button(Str.visit_confirm) { Task { await act(v, "confirm") } }.buttonStyle(.borderedProminent).tint(AppColors.orange) }
                if v.status == "REQUESTED" { Button(Str.visit_decline) { askText = ""; ask = (v, "reject") }.buttonStyle(.bordered) }
                if v.status == "SCHEDULED" && VisitRules.isPast(v.scheduledAt) {
                    Button(Str.visit_done) { askText = ""; ask = (v, "complete") }.buttonStyle(.borderedProminent).tint(AppColors.orange)
                    Button(Str.visit_no_show) { Task { await act(v, "no-show") } }.buttonStyle(.bordered)
                }
                if v.isOpen && !(v.status == "SCHEDULED" && VisitRules.isPast(v.scheduledAt)) { Button(Str.visit_cancel, role: .destructive) { askText = ""; ask = (v, "cancel") }.buttonStyle(.bordered) }
                Spacer()
                if v.isOpen, !v.visitorPhone.isEmpty, let u = Links.call(v.visitorPhone) { Button { openURL(u) } label: { Image(systemName: "phone.fill") }.buttonStyle(.bordered) }
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder private var settingsForm: some View {
        Section {
            Toggle(Str.visit_take_bookings, isOn: $settings.enabled).tint(AppColors.orange)
            Picker(Str.visit_approval, selection: $settings.approvalMode) { Text(Str.visit_manual).tag("MANUAL"); Text(Str.visit_auto).tag("AUTO") }
            Picker(Str.visit_slot_length, selection: $settings.slotMinutes) { ForEach(VisitRules.slotLengths, id: \.self) { Text(F(Str.visit_minutes, $0)).tag($0) } }
            Stepper("\(Str.visit_per_slot): \(settings.capacityPerSlot)", value: $settings.capacityPerSlot, in: 1...10)
            Stepper(F(Str.visit_notice_hours, settings.minNoticeHours), value: $settings.minNoticeHours, in: 0...72)
            Stepper(F(Str.visit_days_ahead, settings.maxDaysAhead), value: $settings.maxDaysAhead, in: 1...60)
            if !hosts.isEmpty {
                Picker(Str.visit_who_shows, selection: Binding(get: { settings.hostId ?? "" }, set: { settings.hostId = $0.isEmpty ? nil : $0 })) {
                    Text(Str.visit_host_auto).tag("")
                    ForEach(hosts) { h in Text("\(h.fullName) (\(h.role == "MANAGER" ? Str.visit_role_manager : (h.role == "AGENT" ? Str.visit_role_agent : Str.visit_role_owner)))").tag(h.id) }
                }
            }
        }
        Section(Str.visit_days_times) {
            if let e = errors["weekly"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
            ForEach(Array(settings.weekly.enumerated()), id: \.offset) { i, w in
                VStack(alignment: .leading) {
                    HStack {
                        Picker("", selection: Binding(get: { w.day }, set: { settings.weekly[i].day = $0 })) { ForEach(0..<7, id: \.self) { Text(VisitRules.dayName($0)).tag($0) } }.labelsHidden()
                        timePicker(Binding(get: { settings.weekly[i].start }, set: { settings.weekly[i].start = $0 }))
                        Text("to")
                        timePicker(Binding(get: { settings.weekly[i].end }, set: { settings.weekly[i].end = $0 }))
                        Button(role: .destructive) { settings.weekly.remove(at: i) } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.borderless)
                    }
                    if let e = errors["weekly.\(i)"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
                }
            }
            Button(Str.visit_add_time) { settings.weekly.append(WeeklyWindow(day: 6, start: "10:00", end: "12:00")) }
            Button(Str.visit_preset_weekends) { add(VisitRules.weekends) }
            Button(Str.visit_preset_evenings) { add(VisitRules.weekdayEvenings) }
        }
        Section(Str.visit_blocked) {
            ForEach(settings.blockedDates, id: \.self) { d in HStack { Text(DateText.pretty(d)); Spacer(); Button(role: .destructive) { settings.blockedDates.removeAll { $0 == d } } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.borderless) } }
            DateField(label: Str.visit_add_date, iso: Binding(get: { "" }, set: { d in if !d.isEmpty && !settings.blockedDates.contains(d) { settings.blockedDates = (settings.blockedDates + [d]).sorted() } }),
                      range: Date()...Date().addingTimeInterval(365 * 86400))
        }
        Section(Str.visit_instructions) {
            TextField(Str.visit_instructions_hint, text: $settings.instructions, axis: .vertical)
            Text(Str.visit_instructions_note).font(.inter(11)).foregroundStyle(AppColors.body)
            if let e = errors["instructions"] { Text(e).font(.inter(12)).foregroundStyle(AppColors.error) }
        }
    }

    private func timePicker(_ s: Binding<String>) -> some View {
        DatePicker("", selection: Binding(get: {
            var c = DateComponents(); let m = VisitRules.minutes(s.wrappedValue) ?? 600; c.hour = m / 60; c.minute = m % 60
            return Calendar.current.date(from: c) ?? Date()
        }, set: { d in let c = Calendar.current.dateComponents([.hour, .minute], from: d); s.wrappedValue = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }),
                   displayedComponents: .hourAndMinute).labelsHidden()
    }

    private func add(_ preset: [WeeklyWindow]) { settings.weekly = Array((settings.weekly + preset.filter { !settings.weekly.contains($0) }).prefix(VisitRules.maxWindows)) }

    private func load() async {
        if case .success(let v) = await VisitRepository.shared.hostVisits(propertyId) { visits = v }
        if let pid = propertyId, case .success(let s) = await VisitRepository.shared.settings(pid) { settings = s.0; hosts = s.1 }
    }
    private func save() async {
        errors = VisitRules.validate(settings)
        guard errors.isEmpty, let pid = propertyId else { return }
        switch await VisitRepository.shared.saveSettings(pid, settings) { case .success(let m): snack = m.nilIfEmpty ?? Str.visit_save; case .failure(let e): snack = e.shown }
    }
    private func act(_ v: Visit, _ action: String, text: String = "") async {
        if action == "reject" || action == "cancel", !(3...300).contains(text.trimmed.count) { snack = Str.visit_reason; return }
        let r = await VisitRepository.shared.hostAction(v.id, action, reason: action == "complete" ? nil : text, outcome: action == "complete" ? text : nil)
        switch r { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown }
    }
}

// MARK: - Tenant

struct BookVisitSheet: View {
    let detail: ListingDetail
    let onDone: (String) -> Void
    @State private var slots: VisitSlots?
    @State private var day: String?
    @State private var slot: VisitSlot?
    @State private var unitId: String?
    @State private var visitors = 1
    @State private var note = ""
    @State private var error: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let s = slots {
                    if let mine = s.myUpcoming { Text(F(Str.visit_your_visit, VisitRules.dateTime(mine.at))).foregroundStyle(AppColors.green) }
                    if s.days.allSatisfy({ $0.slots.isEmpty }) { Text(Str.visit_no_slots).foregroundStyle(AppColors.body) }
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(s.days.filter { !$0.slots.isEmpty }) { d in
                                    let p = VisitRules.dayParts(d.date)
                                    Button { day = d.date; slot = nil } label: {
                                        VStack { Text(p.0).font(.inter(11)); Text(p.1).font(.jakarta(18)); Text(p.2).font(.inter(11)) }
                                            .frame(width: 56, height: 70)
                                            .background(RoundedRectangle(cornerRadius: 10).fill(day == d.date ? AppColors.orangeSoft : AppColors.card))
                                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(day == d.date ? AppColors.orange : AppColors.border))
                                    }
                                    .buttonStyle(.plain)
                                }
                                Button(Str.visit_more_dates) { Task { await load(from: s.days.last.map { SimpleDate.parse($0.date).map { SimpleDate.from($0.date.addingTimeInterval(86400)).iso } ?? nil } ?? nil) } }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                        if let d = s.days.first(where: { $0.date == day }) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))]) {
                                ForEach(d.slots, id: \.self) { sl in
                                    Button(VisitRules.time(sl.start)) { slot = sl }.buttonStyle(.bordered).tint(slot == sl ? AppColors.orange : AppColors.body)
                                }
                            }
                        }
                    }
                    if detail.units.count > 1 {
                        Picker(Str.visit_which_place, selection: Binding(get: { unitId ?? "" }, set: { unitId = $0.isEmpty ? nil : $0 })) {
                            Text(Str.visit_any_place).tag(""); ForEach(detail.units) { Text(F(Str.listing_flat_n, $0.unitNumber)).tag($0.id) }
                        }
                    }
                    Stepper("\(Str.visit_visitors): \(visitors)", value: $visitors, in: 1...10)
                    TextField(Str.visit_note_hint, text: $note, axis: .vertical)
                    Text(s.approvalMode == "AUTO" ? Str.visit_info_auto : Str.visit_info_manual).font(.inter(12)).foregroundStyle(AppColors.body)
                    if let error { Text(error).foregroundStyle(AppColors.error) }
                } else { ProgressView(Str.visit_loading) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.visit_book)
            .navigationBarTitleDisplayMode(.inline)
            .task { await load(from: nil) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.visit_book_go) {
                        guard let slot else { error = Str.visit_pick_slot; return }
                        Task {
                            busy = true
                            let r = await VisitRepository.shared.book(detail.id, start: slot.start, unitId: unitId, bedId: nil, visitors: visitors, note: note)
                            busy = false
                            switch r { case .success(let m): onDone(m); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(busy || slot == nil)
                }
            }
        }
    }

    private func load(from: String?) async {
        if case .success(let s) = await VisitRepository.shared.slots(detail.id, from: from) {
            if from != nil, let old = slots { var n = s; n.days = old.days + s.days; slots = n } else { slots = s }
            if day == nil { day = slots?.days.first { !$0.slots.isEmpty }?.date }
        }
    }
}

struct MyVisitsView: View {
    @State private var upcoming = true
    @State private var items: [Visit] = []
    @State private var snack: String?
    @State private var cancel: Visit?
    @State private var reason = ""
    @State private var feedback: Visit?
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Picker("", selection: $upcoming) { Text(Str.visit_tab_upcoming).tag(true); Text(Str.visit_tab_past).tag(false) }.pickerStyle(.segmented).listRowBackground(Color.clear)
            let shown = upcoming ? items.filter(\.isOpen) : items.filter { !$0.isOpen }
            if shown.isEmpty { Text(upcoming ? Str.visit_none_upcoming : Str.visit_none_past).foregroundStyle(AppColors.body) }
            ForEach(shown) { v in
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(VisitRules.dateTime(v.scheduledAt)).font(.inter(15, .medium)); Spacer(); StatusChip(text: VisitRules.statusText(v, host: false), tone: v.status == "SCHEDULED" ? .green : (v.status == "REQUESTED" ? .amber : .grey)) }
                    Text([v.propertyTitle, v.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(13))
                    if !v.address.isEmpty { Text(v.address).font(.inter(12)).foregroundStyle(AppColors.body) }
                    if !v.instructions.isEmpty { Text(v.instructions).font(.inter(12)) }
                    if !v.rejectReason.isEmpty { Text(F(Str.visit_declined_reason, v.rejectReason)).font(.inter(12)).foregroundStyle(AppColors.error) }
                    if let f = v.feedback { Text(F(Str.visit_your_feedback, String(repeating: "★", count: f.rating))).font(.inter(12)) }
                    HStack {
                        if let lat = v.latitude, let lng = v.longitude { Button(Str.visit_directions) { if let u = URL(string: "http://maps.apple.com/?daddr=\(lat),\(lng)") { openURL(u) } }.buttonStyle(.bordered) }
                        if v.status == "SCHEDULED", !v.hostPhone.isEmpty, let u = Links.call(v.hostPhone) { Button(F(Str.visit_call_host, v.hostName)) { openURL(u) }.buttonStyle(.bordered) }
                        if v.canCancel { Button(Str.visit_cancel, role: .destructive) { reason = ""; cancel = v }.buttonStyle(.bordered) }
                        if v.canGiveFeedback { Button(Str.visit_how_was) { feedback = v }.buttonStyle(.borderedProminent).tint(AppColors.orange) }
                    }
                    .controlSize(.small)
                }
            }
        }
        .tint(AppColors.orangeText)
        .navigationTitle(Str.visit_my_title)
        .refreshable { await load() }
        .task { await load() }
        .snackbar($snack)
        .alert(Str.visit_cancel_title, isPresented: Binding(get: { cancel != nil }, set: { if !$0 { cancel = nil } })) {
            TextField(Str.visit_reason, text: $reason)
            Button(Str.visit_cancel, role: .destructive) { if let v = cancel { Task { switch await VisitRepository.shared.cancelMine(v.id, reason: reason) { case .success(let m): snack = m.nilIfEmpty; await load(); case .failure(let e): snack = e.shown } } } }
            Button(Str.lease_not_now, role: .cancel) {}
        }
        .sheet(item: $feedback) { v in VisitFeedbackSheet(visit: v) { m in feedback = nil; snack = m.nilIfEmpty; Task { await load() } } }
    }

    private func load() async { if case .success(let v) = await VisitRepository.shared.myVisits(upcoming: false) { items = v } }
}

private struct VisitFeedbackSheet: View {
    let visit: Visit
    let onDone: (String) -> Void
    @State private var rating = 0
    @State private var interested = false
    @State private var comment = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                HStack { ForEach(1...5, id: \.self) { n in Button { rating = n } label: { Image(systemName: rating >= n ? "star.fill" : "star").font(.system(size: 26)).foregroundStyle(AppColors.orange) }.buttonStyle(.plain) } }
                Toggle(Str.visit_interested, isOn: $interested).tint(AppColors.orange)
                TextField(Str.visit_comment, text: $comment, axis: .vertical)
                if interested { NavigationLink(Str.visit_apply, value: TenantRoute.listing(visit.propertyId)) }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .navigationTitle(Str.visit_how_was)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.visit_send_feedback) { Task { switch await VisitRepository.shared.feedback(visit.id, rating: rating, interested: interested, comment: comment) { case .success(let m): onDone(m); case .failure(let e): error = e.shown } } }.disabled(rating == 0)
                }
            }
        }
    }
}
