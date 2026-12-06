//
//  Shared.swift
//  SafeRent
//
//  Shared building blocks for the feature screens: formatted strings, signed-in images,
//  cards, chips, snackbar, empty states.
//

import SwiftUI
import UIKit

/// String(format:) shortcut for Str templates.
func F(_ template: String, _ args: CVarArg...) -> String { String(format: template, arguments: args) }

// MARK: - Images from our server (Bearer token)

final class ImageMemoryCache {
    static let shared = NSCache<NSString, UIImage>()
}

/// Photo from our API (signed-in) or any URL. Shows a soft placeholder while loading.
struct RemoteImage: View {
    let url: String?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                AppColors.surface
                Image(systemName: failed ? "photo" : "photo")
                    .font(.system(size: 22))
                    .foregroundStyle(AppColors.muted)
            }
        }
        .clipped()
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, !url.isEmpty else { failed = true; return }
        if let hit = ImageMemoryCache.shared.object(forKey: url as NSString) { image = hit; return }
        if let data = await APIClient.shared.fileData(url), let img = UIImage(data: data) {
            ImageMemoryCache.shared.setObject(img, forKey: url as NSString)
            image = img
        } else {
            failed = true
        }
    }
}

enum FileURLs {
    static func propertyImage(_ id: String?) -> String? { id.map { "/api/v1/files/property-images/\($0)" } }
}

// MARK: - Cards and chips

extension View {
    /// Rounded card: card colour, border.
    func cardStyle(padding: CGFloat = 16, fill: Color = AppColors.card, stroke: Color = AppColors.border) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(stroke))
    }
}

enum ChipTone { case green, orange, amber, red, grey, blue
    var fg: Color {
        switch self { case .green: return AppColors.greenText; case .orange: return AppColors.orangeText; case .amber: return AppColors.amber
        case .red: return AppColors.error; case .grey: return AppColors.body; case .blue: return AppColors.infoBlue }
    }
    var bg: Color {
        switch self { case .green: return AppColors.greenBg; case .orange: return AppColors.orangeSoft; case .amber: return AppColors.amber.opacity(0.12)
        case .red: return AppColors.error.opacity(0.12); case .grey: return AppColors.surface; case .blue: return AppColors.infoBlue.opacity(0.12) }
    }
}

struct StatusChip: View {
    let text: String
    var tone: ChipTone = .grey
    var body: some View {
        Text(text)
            .font(.inter(11, .medium))
            .foregroundStyle(tone.fg)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(tone.bg))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Tone for a property status.
func propertyTone(pub: String, active: String) -> ChipTone {
    switch active.uppercased() { case "ARCHIVED", "INACTIVE": return .grey; case "SUSPENDED": return .red; default: break }
    switch pub.uppercased() {
    case "PUBLISHED": return .green
    case "APPROVED": return .blue
    case "PENDING_VERIFICATION": return .amber
    case "REJECTED": return .red
    default: return .grey
    }
}

/// Status chip text, from the Android strings.
func propertyStatusText(pub: String, active: String) -> String {
    switch active.uppercased() {
    case "ARCHIVED": return Str.status_archived
    case "INACTIVE": return Str.status_inactive
    case "SUSPENDED": return Str.status_suspended
    default: break
    }
    switch pub.uppercased() {
    case "PUBLISHED": return Str.status_live
    case "PENDING_VERIFICATION": return Str.status_under_verification
    case "REJECTED": return Str.status_needs_changes
    case "APPROVED": return Str.status_approved
    default: return Str.status_draft
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.inter(13, .medium)).tracking(0.6).foregroundStyle(AppColors.body).textCase(.uppercase)
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var body: some View {
        HStack(alignment: .top) {
            Text(key).font(.inter(14)).foregroundStyle(AppColors.body)
            Spacer(minLength: 12)
            Text(value).font(.inter(14, .medium)).foregroundStyle(AppColors.ink).multilineTextAlignment(.trailing)
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(AppColors.muted)
            Text(title).font(.inter(16, .medium)).foregroundStyle(AppColors.ink).multilineTextAlignment(.center)
            if let message { Text(message).font(.inter(14)).foregroundStyle(AppColors.body).multilineTextAlignment(.center) }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Snackbar

/// Short message at the bottom (Android snackbar): toast colours, auto hides.
struct SnackbarModifier: ViewModifier {
    @Binding var message: String?
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let m = message {
                Text(m)
                    .font(.inter(14, .medium))
                    .foregroundStyle(AppColors.onToast)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(AppColors.toast))
                    .padding(.horizontal, 16).padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: m) {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        withAnimation { if message == m { message = nil } }
                    }
                    .onTapGesture { withAnimation { message = nil } }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: message)
    }
}

extension View {
    func snackbar(_ message: Binding<String?>) -> some View { modifier(SnackbarModifier(message: message)) }
}

// MARK: - Misc

/// Opens tel / WhatsApp / share links.
enum Links {
    static func call(_ phone: String) -> URL? { URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") }
    static func whatsapp(_ phone: String, text: String = "") -> URL? {
        var digits = phone.filter(\.isNumber)
        if digits.count == 10 { digits = "91" + digits }
        let q = text.isEmpty ? "" : "?text=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        return URL(string: "https://wa.me/\(digits)\(q)")
    }
}

/// Number of whole months / days etc. helpers for form fields.
extension Binding where Value == String {
    /// Digits only, max length.
    func digits(max: Int) -> Binding<String> {
        Binding(get: { wrappedValue }, set: { wrappedValue = String($0.filter(\.isNumber).prefix(max)) })
    }
    /// Money: digits + one dot.
    func money() -> Binding<String> {
        Binding(get: { wrappedValue }, set: { v in
            var seenDot = false
            wrappedValue = String(v.filter { c in
                if c == "." { if seenDot { return false }; seenDot = true; return true }
                return c.isNumber
            }.prefix(12))
        })
    }
}

/// Labelled text field used across forms.
struct LabeledField: View {
    let label: String
    @Binding var text: String
    var placeholder: String = ""
    var keyboard: UIKeyboardType = .default
    var error: String? = nil
    var axis: Axis = .horizontal
    var disabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
            TextField(placeholder, text: $text, axis: axis)
                .keyboardType(keyboard)
                .lineLimit(axis == .vertical ? 3...8 : 1...1)
                .padding(.vertical, axis == .vertical ? 12 : 0)
                .disabled(disabled)
                .fieldBox(error: error != nil)
            if let error { Text(error).font(.inter(12)).foregroundStyle(AppColors.error) }
        }
    }
}

/// Small date button that opens a native date picker sheet; value "YYYY-MM-DD".
struct DateField: View {
    let label: String
    @Binding var iso: String
    var range: ClosedRange<Date>? = nil
    var error: String? = nil
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.inter(14, .medium)).foregroundStyle(AppColors.ink)
            Button { open = true } label: {
                HStack {
                    Text(SimpleDate.parse(iso)?.pretty ?? Str.listing_pick_date)
                        .foregroundStyle(iso.isEmpty ? AppColors.muted : AppColors.ink)
                    Spacer()
                    Image(systemName: "calendar").foregroundStyle(AppColors.body)
                }
                .fieldBox(error: error != nil)
            }
            .buttonStyle(.plain)
            if let error { Text(error).font(.inter(12)).foregroundStyle(AppColors.error) }
        }
        .sheet(isPresented: $open) {
            NavigationStack {
                Group {
                    if let range {
                        DatePicker(label, selection: binding, in: range, displayedComponents: .date)
                    } else {
                        DatePicker(label, selection: binding, displayedComponents: .date)
                    }
                }
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle(label)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Str.ok) { if iso.isEmpty { iso = SimpleDate.from(binding.wrappedValue).iso }; open = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .tint(AppColors.orange)
        }
    }

    private var binding: Binding<Date> {
        Binding(get: { SimpleDate.parse(iso)?.date ?? range?.lowerBound ?? Date() }, set: { iso = SimpleDate.from($0).iso })
    }
}
