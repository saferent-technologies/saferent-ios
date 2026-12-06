//
//  ListingDetailView.swift
//  SafeRent
//
//  Listing for tenants (Android ListingDetailScreen): photos, video tours, choose a flat / bed with its
//  costs, highlights, amenities, utilities, house rules, location, reviews, ask the owner, apply, report.
//

import SwiftUI
import Observation
import AVKit

@Observable
final class ListingDetailModel {
    let id: String
    var detail: ListingDetail?
    var loading = true
    var error: String?
    var unitId: String?
    var bedId: String?
    var reviews: ReviewsPreview?
    var snack: String?
    var applyOpen = false
    var visitOpen = false
    var askOpen = false
    var reportOpen = false
    var applied = false

    init(id: String) { self.id = id }

    func load() async {
        loading = detail == nil
        let r = await BrowseRepository.shared.listing(id)
        loading = false
        switch r {
        case .success(let d):
            detail = d
            if d.isUnitPriced { unitId = FlatSelection.default(d, current: unitId) }
            else if d.units.count == 1 { unitId = d.units.first?.id }
            await loadReviews()
        case .failure(let e): error = e.shown
        }
    }

    func loadReviews() async {
        if case .success(let r) = await BrowseRepository.shared.reviews(id, unitId: unitId, bedId: bedId) { reviews = r }
    }

    func withdraw() async {
        guard let a = detail?.myApplication else { return }
        switch await BrowseRepository.shared.withdraw(a.id) {
        case .success(let m): snack = m.nilIfEmpty; await load()
        case .failure(let e): snack = e.shown
        }
    }
}

struct ListingDetailView: View {
    private func roomLine(sharing: String, rentPerBed: String) -> String {
        var parts: [String] = []
        if !sharing.isEmpty { parts.append(F(Str.units_sharing, humanize(sharing))) }
        if !rentPerBed.isEmpty { parts.append(F(Str.units_per_bed, Money.rupees(rentPerBed))) }
        return parts.joined(separator: " · ")
    }

    private func lineKey(label: String, frequency: String) -> String {
        if frequency.isEmpty { return label }
        return label + " (" + humanize(frequency) + ")"
    }

    private func lineValue(_ amount: String?) -> String {
        guard let amount else { return Str.listing_not_disclosed }
        return Money.rupees(amount)
    }

    @State private var model: ListingDetailModel
    @State private var showAllAmenities = false
    @State private var expanded = false
    @State private var playing: PropertyVideo?
    @Environment(\.openURL) private var openURL

    init(id: String) { _model = State(initialValue: ListingDetailModel(id: id)) }

    var body: some View {
        Group {
            if model.loading { SkeletonList(rows: 4) }
            else if let e = model.error, model.detail == nil { ErrorRetryView(message: e) { Task { await model.load() } } }
            else if let d = model.detail { content(d) }
        }
        .appBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ShareLink(item: URL(string: "https://saferenttechnologies.com/homes/\(model.id)")!) { Label(Str.listing_share, systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) { model.reportOpen = true } label: { Label(Str.listing_report, systemImage: "flag") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .task { if model.detail == nil { await model.load() } }
        .snackbar($model.snack)
        .sheet(isPresented: $model.applyOpen) {
            if let d = model.detail { ApplySheet(detail: d, unitId: model.unitId, bedId: model.bedId) { msg in model.applyOpen = false; model.snack = msg.nilIfEmpty ?? Str.listing_applied_title; Task { await model.load() } } }
        }
        .sheet(isPresented: $model.visitOpen) {
            if let d = model.detail { BookVisitSheet(detail: d) { m in model.visitOpen = false; model.snack = m.nilIfEmpty } }
        }
        .sheet(isPresented: $model.askOpen) { TextSheet(title: Str.listing_ask, placeholder: Str.listing_ask_hint, button: Str.listing_send, minLength: 2) { text in
            switch await BrowseRepository.shared.enquire(model.id, message: text) { case .success: model.snack = Str.listing_enquiry_sent; return nil; case .failure(let e): return e.shown }
        } }
        .sheet(isPresented: $model.reportOpen) { TextSheet(title: Str.listing_report_title, placeholder: Str.listing_report_hint, button: Str.listing_report_send, minLength: 10) { text in
            switch await BrowseRepository.shared.report(model.id, reason: "OTHER", details: text) { case .success: model.snack = Str.listing_report_sent; return nil; case .failure(let e): return e.shown }
        } }
        .fullScreenCover(item: $playing) { v in VideoPlayerScreen(url: v.url) }
    }

    private func content(_ d: ListingDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                photos(d)
                VStack(alignment: .leading, spacing: 6) {
                    HStack { if d.verified { StatusChip(text: Str.explore_verified, tone: .green) }; if d.ownerVerified { StatusChip(text: Str.explore_owner_verified, tone: .blue) } }
                    Text(d.title).font(.jakarta(22)).foregroundStyle(AppColors.ink)
                    Text([d.propertyTypeLabel, d.locality, d.city].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(14)).foregroundStyle(AppColors.body)
                    Text(F(Str.explore_transparency, d.completenessScore)).font(.inter(12)).foregroundStyle(AppColors.body)
                    if !d.missing.isEmpty { Text(F(Str.listing_missing, d.missing.joined(separator: ", "))).font(.inter(12)).foregroundStyle(AppColors.amber) }
                }
                chooser(d)
                costs(d)
                highlights(d)
                if !d.description.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(text: Str.listing_about)
                        Text(d.description).font(.inter(14)).foregroundStyle(AppColors.ink).lineLimit(expanded ? nil : 5)
                        Button(expanded ? Str.listing_read_less : Str.listing_read_more) { expanded.toggle() }.font(.inter(13, .medium)).tint(AppColors.orangeText)
                    }
                }
                disclosures(Str.add_property_amenities, unitAmenities(d) + d.amenities, limit: showAllAmenities ? nil : 8, toggle: { showAllAmenities.toggle() })
                disclosures(Str.listing_utilities, d.utilities)
                disclosures(Str.listing_rules, d.policies)
                if !d.videos.isEmpty {
                    SectionTitle(text: Str.listing_video_tours)
                    ForEach(d.videos.filter { $0.unitId == nil || $0.unitId == model.unitId }) { v in
                        Button { playing = v } label: { Label(v.unitId == nil ? Str.listing_building_video : F(Str.video_play, d.unitWord), systemImage: "play.circle.fill") }
                            .buttonStyle(.bordered).tint(AppColors.orangeText)
                    }
                }
                location(d)
                reviews
                Spacer().frame(height: 80)
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) { bottomBar(d) }
    }

    private func photos(_ d: ListingDetail) -> some View {
        let list = FlatSelection.photos(d, unitId: model.unitId)
        return TabView {
            if list.isEmpty { AppColors.surface }
            ForEach(list) { p in RemoteImage(url: p.url) }
        }
        .tabViewStyle(.page)
        .frame(height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func chooser(_ d: ListingDetail) -> some View {
        if d.isUnitPriced || d.units.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: F(Str.apartment_choose_flat, d.unitWord.lowercased()))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(d.units) { u in
                            let sel = model.unitId == u.id
                            Button { model.unitId = u.id; Task { await model.loadReviews() } } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(F(Str.listing_flat_n, u.unitNumber)).font(.inter(14, .medium))
                                    Text(u.monthlyRent.isEmpty ? Str.apartment_rent_not_disclosed : F(Str.apartment_per_month, Money.rupees(u.monthlyRent))).font(.inter(12))
                                    Text(u.availabilityLabel.isEmpty ? (u.available ? Str.unit_available_now : availabilityLabel(u.availabilityStatus)) : u.availabilityLabel).font(.inter(11))
                                }
                                .foregroundStyle(AppColors.ink)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12).fill(sel ? AppColors.orangeSoft : AppColors.card))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(sel ? AppColors.orange : AppColors.border))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        } else if d.usesBeds {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: Str.units_rooms)
                ForEach(d.rooms) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(Str.units_word_room) \(r.roomNumber)").font(.inter(15, .medium))
                            Spacer()
                            Text(F(Str.units_beds_free, r.availableBeds, r.totalBeds)).font(.inter(12)).foregroundStyle(AppColors.body)
                        }
                        Text(roomLine(sharing: r.sharingType, rentPerBed: r.rentPerBed))
                            .font(.inter(12)).foregroundStyle(AppColors.body)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(r.beds) { b in
                                    Button(F(Str.units_bed_n, b.bedNumber)) { model.bedId = b.id; Task { await model.loadReviews() } }
                                        .buttonStyle(.bordered).controlSize(.small)
                                        .tint(model.bedId == b.id ? AppColors.orange : AppColors.body)
                                        .disabled(!b.available)
                                }
                            }
                        }
                    }
                    .cardStyle(padding: 12)
                }
            }
        }
    }

    @ViewBuilder
    private func costs(_ d: ListingDetail) -> some View {
        let unit = d.units.first { $0.id == model.unitId }
        let room = d.rooms.first { r in r.beds.contains { $0.id == model.bedId } }
        let breakdown = unit?.breakdown ?? room?.breakdown
        let rent = unit?.monthlyRent ?? room?.rentPerBed ?? d.rentFrom
        let deposit = unit?.securityDeposit ?? room?.securityDeposit ?? ""
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: d.isUnitPriced ? F(Str.apartment_flat_costs, d.unitWord.lowercased()) : (d.usesBeds ? Str.units_bed_costs : Str.explore_rent))
            HStack {
                Text(rent.isEmpty ? Str.listing_not_disclosed : Money.rupees(rent)).font(.jakarta(24)).foregroundStyle(AppColors.ink)
                Text(Str.explore_per_month).font(.inter(13)).foregroundStyle(AppColors.body)
            }
            if !deposit.isEmpty { Text(F(Str.listing_deposit, Money.rupees(deposit))).font(.inter(13)).foregroundStyle(AppColors.body) }
            if let b = breakdown {
                if !b.monthlyTotal.isEmpty { KeyValueRow(key: Str.apartment_monthly_total, value: Money.rupees(b.monthlyTotal)) }
                if !b.moveInTotal.isEmpty { KeyValueRow(key: Str.apartment_move_in_total, value: Money.rupees(b.moveInTotal)) }
                DisclosureGroup(Str.listing_show_breakdown) {
                    ForEach(Array(b.lines.enumerated()), id: \.offset) { _, l in
                        KeyValueRow(key: lineKey(label: l.label, frequency: l.frequency), value: lineValue(l.amount))
                    }
                }
                .tint(AppColors.orangeText)
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private func highlights(_ d: ListingDetail) -> some View {
        let rows = highlightRows(d.units.first { $0.id == model.unitId })
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: Str.listing_highlights)
                ForEach(rows, id: \.0) { KeyValueRow(key: $0.0, value: $0.1) }
            }
            .cardStyle()
        }
    }

    private func highlightRows(_ u: UnitOption?) -> [(String, String)] {
        guard let u else { return [] }
        var rows: [(String, String)] = []
        let bedrooms: String = u.bedrooms.map { String($0) } ?? u.bhkType
        rows.append((Str.listing_h_bedrooms, bedrooms))
        rows.append((Str.listing_h_bathrooms, u.bathrooms.map { String($0) } ?? ""))
        rows.append((Str.listing_h_area, u.builtUpArea))
        rows.append((Str.listing_h_floor, u.floorNumber.map { String($0) } ?? ""))
        rows.append((Str.listing_h_furnishing, humanize(u.furnishing)))
        return rows.filter { !$0.1.isEmpty }
    }

    private func unitAmenities(_ d: ListingDetail) -> [Disclosure] {
        (d.units.first { $0.id == model.unitId }?.amenities ?? []) + (d.rooms.first { r in r.beds.contains { $0.id == model.bedId } }?.amenities ?? [])
    }

    @ViewBuilder
    private func disclosures(_ title: String, _ list: [Disclosure], limit: Int? = nil, toggle: (() -> Void)? = nil) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: title)
                ForEach(Array(list.prefix(limit ?? list.count))) { x in
                    HStack {
                        Image(systemName: x.status == "YES" ? "checkmark.circle.fill" : (x.status == "NO" ? "xmark.circle" : "questionmark.circle"))
                            .foregroundStyle(x.status == "YES" ? AppColors.green : AppColors.muted)
                        Text(x.label).font(.inter(14)).foregroundStyle(AppColors.ink)
                        Spacer()
                        if !["YES", "NO"].contains(x.status) { Text(optionLabel(x.status)).font(.inter(12)).foregroundStyle(AppColors.body) }
                    }
                }
                if let toggle, list.count > 8 {
                    Button(limit == nil ? Str.listing_show_less : F(Str.listing_show_all, list.count), action: toggle).font(.inter(13, .medium)).tint(AppColors.orangeText)
                }
            }
        }
    }

    @ViewBuilder
    private func location(_ d: ListingDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: Str.listing_location)
            Text([d.locality, d.city, d.state, d.pincode].filter { !$0.isEmpty }.joined(separator: ", ")).font(.inter(14))
            if let lat = d.latitude, let lng = d.longitude {
                Button { if let u = URL(string: "http://maps.apple.com/?ll=\(lat),\(lng)") { openURL(u) } } label: { Label(Str.listing_open_maps, systemImage: "map") }
                    .buttonStyle(.bordered).tint(AppColors.orangeText)
            }
        }
    }

    @ViewBuilder
    private var reviews: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: Str.listing_reviews)
            if let r = model.reviews, !r.reviews.isEmpty {
                if let a = r.average { Text("★ \(String(format: "%.1f", a)) · \(F(Str.listing_reviews_n, r.count))").font(.inter(14, .medium)) }
                ForEach(r.reviews) { rv in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(rv.authorName.isEmpty ? Str.listing_tenant : rv.authorName).font(.inter(13, .medium)); Spacer(); if let s = rv.rating { Text("★ \(String(format: "%.1f", s))").font(.inter(12)) } }
                        if !rv.comment.isEmpty { Text(rv.comment).font(.inter(13)).foregroundStyle(AppColors.ink) }
                        Text(DateText.pretty(rv.createdAt)).font(.inter(11)).foregroundStyle(AppColors.body)
                    }
                    .cardStyle(padding: 10)
                }
            } else {
                Text(Str.listing_no_reviews).font(.inter(13)).foregroundStyle(AppColors.body)
            }
        }
    }

    private func bottomBar(_ d: ListingDetail) -> some View {
        HStack(spacing: 12) {
            Menu {
                Button { model.askOpen = true } label: { Label(Str.listing_ask, systemImage: "bubble.left") }
                Button { model.visitOpen = true } label: { Label(Str.visit_book, systemImage: "calendar.badge.plus") }
            } label: { Image(systemName: "ellipsis.bubble").font(.system(size: 20)).frame(width: 48, height: 48) }
                .buttonStyle(.bordered).tint(AppColors.orangeText)
            if let a = d.myApplication, ["PENDING", "SUBMITTED"].contains(a.status.uppercased()) {
                VStack(alignment: .leading) {
                    Text(Str.listing_application_sent).font(.inter(14, .medium))
                    Button(Str.listing_withdraw, role: .destructive) { Task { await model.withdraw() } }.font(.inter(13))
                }
                .frame(maxWidth: .infinity)
            } else if let a = d.myApplication, a.status.uppercased() == "APPROVED" {
                Text(Str.listing_approved).font(.inter(13)).foregroundStyle(AppColors.green).frame(maxWidth: .infinity)
            } else {
                PrimaryButton(title: Str.listing_apply, enabled: d.availableCount > 0 || d.units.contains(where: \.available) || d.beds.contains(where: \.available)) { model.applyOpen = true }
            }
        }
        .padding(16)
        .background(.bar)
    }
}

private struct ApplySheet: View {
    let detail: ListingDetail
    @State var unitId: String?
    @State var bedId: String?
    let onDone: (String) -> Void
    @State private var moveIn = ""
    @State private var occupants = 1
    @State private var message = ""
    @State private var error: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if detail.usesBeds {
                    Picker(Str.listing_choose_home, selection: Binding(get: { bedId ?? "" }, set: { bedId = $0.isEmpty ? nil : $0 })) {
                        Text(Str.inv_choose).tag("")
                        ForEach(detail.beds.filter(\.available)) { b in Text(F(Str.listing_room_bed, b.roomNumber, b.bedNumber)).tag(b.id) }
                    }
                } else if !detail.units.isEmpty {
                    Picker(Str.listing_choose_home, selection: Binding(get: { unitId ?? "" }, set: { unitId = $0.isEmpty ? nil : $0 })) {
                        Text(Str.inv_choose).tag("")
                        ForEach(detail.units.filter(\.available)) { u in Text(F(Str.listing_flat_n, u.unitNumber)).tag(u.id) }
                    }
                }
                DateField(label: Str.listing_move_in, iso: $moveIn, range: Calendar.current.startOfDay(for: Date())...Date().addingTimeInterval(365 * 86400))
                Stepper("\(Str.listing_occupants): \(occupants)", value: $occupants, in: 1...20)
                LabeledField(label: Str.listing_message_owner, text: $message, placeholder: Str.listing_message_hint, axis: .vertical)
                if let error { Text(error).foregroundStyle(AppColors.error) }
            }
            .tint(AppColors.orange)
            .navigationTitle(Str.listing_apply_title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Str.listing_send_application) { Task { await send() } }.disabled(busy)
                }
            }
        }
    }

    private func send() async {
        let input = ApplyInput(unitId: unitId ?? (detail.units.count == 1 && !detail.usesBeds ? detail.units.first?.id : nil), bedId: bedId,
                               proposedMoveIn: SimpleDate.parse(moveIn), occupants: occupants, message: message)
        if let e = ApplyRules.validate(input) { error = e; return }
        busy = true
        let r = await BrowseRepository.shared.apply(detail.id, input)
        busy = false
        switch r { case .success(let m): onDone(m); case .failure(let e): error = e.shown }
    }
}

/// Simple "write a message" sheet; `send` returns an error message or nil when done.
struct TextSheet: View {
    let title: String
    let placeholder: String
    let button: String
    var minLength = 1
    let send: (String) async -> String?
    @State private var text = ""
    @State private var error: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField(placeholder, text: $text, axis: .vertical).lineLimit(4...10).fieldBox()
                if let error { Text(error).font(.inter(12)).foregroundStyle(AppColors.error) }
                Spacer()
            }
            .padding(20)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Str.add_property_cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(button) {
                        Task {
                            busy = true
                            let e = await send(text)
                            busy = false
                            if let e { error = e } else { dismiss() }
                        }
                    }
                    .disabled(busy || text.trimmed.count < minLength)
                }
            }
        }
        .presentationDetents([.medium])
        .tint(AppColors.orange)
    }
}

/// Full-screen player for a tour video (signed-in URL).
struct VideoPlayerScreen: View {
    let url: String
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() } else { ProgressView().tint(.white) }
            Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 30)).foregroundStyle(.white) }.padding()
        }
        .task {
            guard let u = APIClient.shared.absoluteURL(url) else { return }
            var headers: [String: String] = [:]
            if u.host == APIConfig.host, let t = await APIClient.shared.tokens?.idToken(forceRefresh: false) { headers["Authorization"] = "Bearer \(t)" }
            let asset = AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            let p = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player = p
            p.play()
        }
        .onDisappear { player?.pause() }
    }
}

extension PropertyVideo: Hashable {
    func hash(into h: inout Hasher) { h.combine(id) }
}
