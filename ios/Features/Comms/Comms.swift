//
//  Comms.swift
//  SafeRent
//
//  Announcements (landlord to tenants), in-app notifications, help & support tickets
//  (Android Announcements, Notifications, Support screens).
//

import SwiftUI
import PhotosUI

// MARK: - Announcements

struct Announcement: Equatable, Identifiable {
    var id: String; var title = "", body = "", imageUrl = "", audience = "ALL", audienceLabel = "", createdAt = ""
    var recipientCount = 0, viewCount = 0
    var fromName = ""; var viewed = false
    static func from(_ o: JSON) -> Announcement {
        let stats = o.obj("stats")
        return Announcement(id: o.text("id"), title: o.text("title"), body: o.textOrNil("body") ?? o.text("description"), imageUrl: o.textOrNil("imageUrl") ?? o.obj("image")?.text("url") ?? "",
                            audience: o.text("audience").uppercased(), audienceLabel: o.text("audienceLabel"), createdAt: o.textOrNil("createdAt") ?? o.text("sentAt"),
                            recipientCount: stats?.int("recipients") ?? o.int("recipientCount") ?? 0, viewCount: stats?.int("viewed") ?? o.int("viewCount") ?? 0,
                            fromName: o.obj("from")?.textOrNil("fullName") ?? o.text("fromName"), viewed: o.bool("viewed") || !o.text("viewedAt").isEmpty)
    }
}

final class AnnouncementsRepository {
    static let shared = AnnouncementsRepository()
    private let api = APIClient.shared
    func list(landlord: Bool, page: Int = 1) async -> Result<[Announcement], AppError> {
        Repo.call(await api.send("GET announcements", "GET", "api/v1/announcements", query: ["role": landlord ? "landlord" : "tenant", "page": String(page), "pageSize": "30"], noCache: true)) {
            $0.data.arrayAt("announcements", "items").map { Announcement.from($0) }.filter { !$0.id.isEmpty }
        }
    }
    func detail(_ id: String) async -> Result<Announcement, AppError> {
        Repo.call(await api.send("GET announcement", "GET", "api/v1/announcements/\(id)", noCache: true)) { Announcement.from($0.data.obj("announcement") ?? $0.data) }
    }
    func recipients(_ id: String) async -> Result<[(name: String, place: String, viewedAt: String)], AppError> {
        Repo.call(await api.send("GET recipients", "GET", "api/v1/announcements/\(id)/recipients", noCache: true)) { r in
            r.data.arrayAt("recipients", "items").map { o in (o.obj("tenant")?.textOrNil("fullName") ?? o.text("tenantName"), [o.obj("property")?.text("title") ?? "", o.text("place")].filter { !$0.isEmpty }.joined(separator: " · "), o.text("viewedAt")) }
        }
    }
    func view(_ id: String) async { _ = await api.send("POST announcement view", "POST", "api/v1/announcements/\(id)/view", body: .object([:])) }
    func create(title: String, body: String, audience: String, propertyIds: [String], leaseIds: [String], image: Data?) async -> Result<String, AppError> {
        var files: [(field: String, filename: String, mime: String, data: Data)] = []
        if let image { files.append(("image", "image.jpg", "image/jpeg", image)) }
        let repeated = propertyIds.map { ("propertyIds", $0) } + leaseIds.map { ("leaseIds", $0) }
        return Repo.done(await api.upload("POST announcement", "api/v1/announcements", fields: ["title": title.trimmed, "body": body.trimmed, "audience": audience], files: files, repeated: repeated))
    }
}

struct AnnouncementsView: View {
    let landlord: Bool
    @State private var items: [Announcement] = []
    @State private var compose = false
    @State private var loaded = false

    var body: some View {
        List {
            if loaded && items.isEmpty { Text(landlord ? Str.ann_empty_landlord : Str.ann_empty_tenant).foregroundStyle(AppColors.body) }
            ForEach(items) { a in
                NavigationLink { AnnouncementDetailView(announcement: a, landlord: landlord) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(a.title).font(.inter(15, .medium)); if !landlord && !a.viewed { Circle().fill(AppColors.orange).frame(width: 8, height: 8) } }
                        Text(a.body).font(.inter(13)).foregroundStyle(AppColors.body).fixedSize(horizontal: false, vertical: true)
                        Text([landlord ? F(Str.ann_seen_count, a.viewCount, a.recipientCount) : F(Str.ann_from_x, a.fromName), DateText.dateTime(a.createdAt)].joined(separator: " · ")).font(.inter(11)).foregroundStyle(AppColors.body)
                    }
                }
            }
        }
        .navigationTitle(Str.ann_title)
        .toolbar { if landlord { ToolbarItem(placement: .topBarTrailing) { Button { compose = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel(Str.ann_new) } } }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $compose) { ComposeAnnouncementView { compose = false; Task { await load() } } }
    }
    private func load() async { if case .success(let v) = await AnnouncementsRepository.shared.list(landlord: landlord) { items = v }; loaded = true }
}

struct AnnouncementDetailView: View {
    @State var announcement: Announcement
    let landlord: Bool
    @State private var recipients: [(name: String, place: String, viewedAt: String)] = []
    @State private var seenTab = true

    var body: some View {
        List {
            Section {
                Text(announcement.title).font(.jakarta(20))
                if !announcement.imageUrl.isEmpty { RemoteImage(url: announcement.imageUrl, contentMode: .fit).frame(maxHeight: 260) }
                Text(announcement.body).font(.inter(15))
                Text(landlord ? F(Str.ann_to_x, announcement.audienceLabel) : F(Str.ann_from_x, announcement.fromName)).font(.inter(12)).foregroundStyle(AppColors.body)
            }
            if landlord {
                let seen = recipients.filter { !$0.viewedAt.isEmpty }, not = recipients.filter { $0.viewedAt.isEmpty }
                Picker("", selection: $seenTab) { Text(F(Str.ann_tab_seen, seen.count)).tag(true); Text(F(Str.ann_tab_not_seen, not.count)).tag(false) }.pickerStyle(.segmented)
                let list = seenTab ? seen : not
                if list.isEmpty { Text(seenTab ? Str.ann_none_seen : Str.ann_all_seen).foregroundStyle(AppColors.body) }
                ForEach(Array(list.enumerated()), id: \.offset) { _, r in VStack(alignment: .leading) { Text(r.name).font(.inter(14, .medium)); Text(r.place).font(.inter(12)).foregroundStyle(AppColors.body) } }
            }
        }
        .navigationTitle(Str.ann_detail)
        .task {
            if landlord { if case .success(let r) = await AnnouncementsRepository.shared.recipients(announcement.id) { recipients = r } }
            else if !announcement.viewed { await AnnouncementsRepository.shared.view(announcement.id) }
        }
    }
}

private struct ComposeAnnouncementView: View {
    let onDone: () -> Void
    @State private var audience = "ALL"
    @State private var title = ""
    @State private var text = ""
    @State private var properties: [PropertyListItem] = []
    @State private var tenants: [Lease] = []
    @State private var pickedProps: Set<String> = []
    @State private var pickedLeases: Set<String> = []
    @State private var photo: PhotosPickerItem?
    @State private var image: Data?
    @State private var error: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker(Str.ann_q_who, selection: $audience) { Text(Str.ann_aud_all).tag("ALL"); Text(Str.ann_aud_properties).tag("PROPERTIES"); Text(Str.ann_aud_tenants).tag("TENANTS") }
                if audience == "PROPERTIES" { ForEach(properties) { p in Toggle(p.title.isEmpty ? p.code : p.title, isOn: bind($pickedProps, p.id)) } }
                if audience == "TENANTS" {
                    if tenants.isEmpty { Text(Str.ann_no_tenants).foregroundStyle(AppColors.body) }
                    ForEach(tenants) { l in Toggle("\(l.tenantName) · \(l.place)", isOn: bind($pickedLeases, l.id)) }
                }
                TextField(Str.ann_title_ph, text: $title)
                TextField(Str.ann_body_ph, text: $text, axis: .vertical).lineLimit(4...10)
                PhotosPicker(selection: $photo, matching: .images) { Label(image == nil ? Str.ann_q_image : Str.pay_change_screenshot, systemImage: "photo") }
                if let image, let i = UIImage(data: image) { Image(uiImage: i).resizable().scaledToFit().frame(maxHeight: 160) }
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.ann_new)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: photo) { _, p in Task { if let d = try? await p?.loadTransferable(type: Data.self), let i = UIImage(data: d) { image = ImageTools.jpeg(i, maxSide: 1600) } } }
            .task {
                if case .success(let p) = await ManageRepository.shared.list(.live, query: "", page: 1) { properties = p.items }
                if case .success(let l) = await ManageRepository.shared.leases(propertyId: nil, active: true) { tenants = l }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.ann_send) {
                        if audience == "PROPERTIES" && pickedProps.isEmpty { error = Str.ann_err_property; return }
                        if audience == "TENANTS" && pickedLeases.isEmpty { error = Str.ann_err_tenant; return }
                        Task {
                            busy = true
                            let r = await AnnouncementsRepository.shared.create(title: title, body: text, audience: audience, propertyIds: Array(pickedProps), leaseIds: Array(pickedLeases), image: image)
                            busy = false
                            switch r { case .success: onDone(); case .failure(let e): error = e.shown }
                        }
                    }
                    .disabled(busy || title.trimmed.count < 3 || text.trimmed.count < 3)
                }
            }
        }
    }
    private func bind(_ set: Binding<Set<String>>, _ id: String) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(id) }, set: { if $0 { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) } })
    }
}

// MARK: - Notifications

struct AppNotification: Equatable, Identifiable {
    var id: String; var title = "", body = "", link = "", leaseId = ""; var readAt: String?; var createdAt = ""
    var isUnread: Bool { readAt == nil }
}

struct NotificationsView: View {
    let onOpen: (String) -> Void
    @State private var items: [AppNotification] = []
    @State private var unreadOnly = false
    @State private var unread = 0

    var body: some View {
        List {
            Picker("", selection: $unreadOnly) { Text(Str.notifications_tab_all).tag(false); Text(unread > 0 ? F(Str.notifications_tab_unread_n, unread) : Str.notifications_tab_unread).tag(true) }.pickerStyle(.segmented)
            if items.isEmpty { Text(Str.notifications_empty).foregroundStyle(AppColors.body) }
            ForEach(items) { n in
                Button {
                    Task { _ = await APIClient.shared.send("POST notifications/read", "POST", "api/v1/notifications/read", body: JSON(any: ["id": n.id])) }
                    onOpen(n.link)
                } label: {
                    HStack(alignment: .top) {
                        Circle().fill(n.isUnread ? AppColors.orange : .clear).frame(width: 8, height: 8).padding(.top, 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(n.title).font(.inter(15, n.isUnread ? .medium : .regular)).foregroundStyle(AppColors.ink)
                            Text(n.body).font(.inter(13)).foregroundStyle(AppColors.body)
                            Text(relative(n.createdAt)).font(.inter(11)).foregroundStyle(AppColors.muted)
                        }
                    }
                }
            }
        }
        .navigationTitle(Str.notifications_title)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(Str.notifications_mark_all) { Task { _ = await APIClient.shared.send("POST notifications/read", "POST", "api/v1/notifications/read", body: .object([:])); await load() } }.font(.inter(13)) } }
        .refreshable { await load() }
        .task(id: unreadOnly) { await load() }
    }

    private func relative(_ iso: String) -> String {
        guard let d = ISODate.parse(iso) else { return "" }
        let s = Date().timeIntervalSince(d)
        if s < 60 { return Str.notifications_just_now }
        if s < 3600 { return F(Str.notifications_minutes_ago, Int(s / 60)) }
        if s < 86400 { return F(Str.notifications_hours_ago, Int(s / 3600)) }
        if s < 172800 { return Str.notifications_yesterday }
        return DateText.pretty(iso)
    }

    private func load() async {
        let r = await APIClient.shared.send("GET notifications", "GET", "api/v1/notifications", query: ["page": "1", "pageSize": "50", "unread": unreadOnly ? "true" : nil], noCache: true)
        if case .success(let resp) = r {
            items = resp.data.arrayAt("items", "notifications").compactMap { o in
                o.textOrNil("id").map { AppNotification(id: $0, title: o.text("title"), body: o.text("body"), link: o.text("link"), leaseId: o.textOrNil("leaseId") ?? o.obj("data")?.text("leaseId") ?? "", readAt: o.textOrNil("readAt"), createdAt: o.text("createdAt")) }
            }
            unread = resp.meta.int("unread", items.filter(\.isUnread).count)
        }
    }
}

// MARK: - Support

struct SupportTicket: Equatable, Identifiable {
    var id: String; var category = "", subject = "", description = "", priority = "MEDIUM", status = "OPEN", createdAt = "", updatedAt = ""
    var propertyTitle = ""
    var connectedName = ""
    var messages: [(id: String, body: String, at: String, mine: Bool, author: String)] = []
    static func == (a: SupportTicket, b: SupportTicket) -> Bool { a.id == b.id && a.status == b.status && a.messages.count == b.messages.count }
    static func from(_ o: JSON, myId: String) -> SupportTicket {
        let agent = o.obj("assignee") ?? o.obj("agent")
        return SupportTicket(id: o.text("id"), category: o.text("category").uppercased(), subject: o.text("subject"), description: o.text("description"),
                             priority: o.textOrNil("priority")?.uppercased() ?? "MEDIUM", status: o.textOrNil("status")?.uppercased() ?? "OPEN", createdAt: o.text("createdAt"), updatedAt: o.text("updatedAt"),
                             propertyTitle: o.obj("property")?.text("title") ?? "", connectedName: o.textOrNil("connectedAt") != nil ? (agent?.text("fullName") ?? "") : "",
                             messages: o.arrayAt("messages").filter { $0.text("internal").lowercased() != "true" }.map { m in
                                 (m.text("id"), m.text("body"), m.text("createdAt"), m.text("authorId") == myId, m.obj("author")?.text("fullName") ?? "")
                             })
    }
}

struct SupportView: View {
    let userId: String
    @State private var tab = "OPEN"
    @State private var tickets: [SupportTicket] = []
    @State private var compose = false

    var body: some View {
        List {
            Picker("", selection: $tab) { Text(Str.sup_tab_open).tag("OPEN"); Text(Str.sup_tab_resolved).tag("RESOLVED"); Text(Str.sup_tab_closed).tag("CLOSED") }.pickerStyle(.segmented)
            if tickets.isEmpty { Text(Str.sup_empty).foregroundStyle(AppColors.body) }
            ForEach(tickets) { t in
                NavigationLink { TicketView(id: t.id, userId: userId) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.subject).font(.inter(15, .medium))
                        Text([categoryLabel(t.category), statusLabel(t.status), DateText.pretty(t.updatedAt.isEmpty ? t.createdAt : t.updatedAt)].joined(separator: " · ")).font(.inter(12)).foregroundStyle(AppColors.body)
                    }
                }
            }
        }
        .navigationTitle(Str.sup_title)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { compose = true } label: { Image(systemName: "plus") }.accessibilityLabel(Str.sup_new) } }
        .refreshable { await load() }
        .task(id: tab) { await load() }
        .sheet(isPresented: $compose) { NewTicketView { compose = false; Task { await load() } } }
    }
    private func load() async {
        let status: String? = tab == "OPEN" ? "OPEN,IN_PROGRESS" : tab
        if case .success(let r) = await APIClient.shared.send("GET support tickets", "GET", "api/v1/support/tickets", query: ["status": status, "page": "1", "pageSize": "50"], noCache: true) {
            tickets = r.data.arrayAt("tickets", "items").map { SupportTicket.from($0, myId: userId) }.filter { !$0.id.isEmpty }
        }
    }
}

func categoryLabel(_ c: String) -> String {
    switch c { case "PAYMENT": return Str.sup_cat_payment; case "TENANT_COMPLAINT": return Str.sup_cat_tenant; case "LANDLORD_COMPLAINT": return Str.sup_cat_landlord
    case "ACCOUNT": return Str.sup_cat_account; case "PROPERTY": return Str.sup_cat_property; default: return Str.sup_cat_other }
}
func statusLabel(_ s: String) -> String {
    switch s { case "IN_PROGRESS": return Str.sup_st_progress; case "RESOLVED": return Str.sup_st_resolved; case "CLOSED": return Str.sup_st_closed; default: return Str.sup_st_open }
}

private struct NewTicketView: View {
    let onDone: () -> Void
    @State private var category = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker(Str.sup_q_about, selection: $category) {
                    Text(Str.inv_choose).tag("")
                    ForEach(["PAYMENT", "TENANT_COMPLAINT", "LANDLORD_COMPLAINT", "ACCOUNT", "PROPERTY", "OTHER"], id: \.self) { Text(categoryLabel($0)).tag($0) }
                }
                TextField(Str.sup_subject_ph, text: $subject)
                TextField(Str.sup_description_ph, text: $text, axis: .vertical).lineLimit(4...10)
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.sup_new)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.sup_send) {
                        Task {
                            let r = await APIClient.shared.send("POST support ticket", "POST", "api/v1/support/tickets",
                                                                body: JSON(any: ["category": category, "subject": subject.trimmed, "description": text.trimmed, "priority": "MEDIUM"]))
                            switch r { case .success: onDone(); case .failure(let e): error = e.withFieldIssues().shown }
                        }
                    }
                    .disabled(category.isEmpty || subject.trimmed.count < 3 || text.trimmed.count < 10)
                }
            }
        }
    }
}

private struct TicketView: View {
    let id: String
    let userId: String
    @State private var t: SupportTicket?
    @State private var reply = ""
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let t {
                        Text(t.subject).font(.jakarta(20))
                        Text(t.description).font(.inter(14))
                        Text(t.connectedName.isEmpty ? Str.sup_waiting_agent : F(Str.sup_connected_name, t.connectedName)).font(.inter(12)).foregroundStyle(AppColors.body)
                        ForEach(t.messages, id: \.id) { m in
                            VStack(alignment: m.mine ? .trailing : .leading, spacing: 2) {
                                Text(m.body).font(.inter(14)).padding(10)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(m.mine ? AppColors.orangeSoft : AppColors.surface))
                                Text(m.mine ? DateText.dateTime(m.at) : "\(m.author.isEmpty ? Str.sup_safe_rent_support : m.author) · \(DateText.dateTime(m.at))").font(.inter(10)).foregroundStyle(AppColors.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
                        }
                    } else { ProgressView() }
                }
                .padding(16)
            }
            if let t, t.status != "CLOSED" {
                HStack {
                    TextField(Str.sup_reply_ph, text: $reply, axis: .vertical).fieldBox()
                    Button(Str.sup_send_reply) {
                        Task {
                            if case .success = await APIClient.shared.send("POST ticket reply", "POST", "api/v1/support/tickets/\(id)/messages", body: JSON(any: ["body": reply.trimmed])) { reply = ""; await load() }
                        }
                    }
                    .buttonStyle(.borderedProminent).tint(AppColors.orange).disabled(reply.trimmed.isEmpty)
                }
                .padding(12)
            } else if t != nil { Text(Str.sup_closed_note).font(.inter(12)).foregroundStyle(AppColors.body).padding() }
        }
        .navigationTitle(Str.sup_ticket)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }
    private func load() async {
        if case .success(let r) = await APIClient.shared.send("GET support ticket", "GET", "api/v1/support/tickets/\(id)", noCache: true) { t = SupportTicket.from(r.data.obj("ticket") ?? r.data, myId: userId) }
    }
}
