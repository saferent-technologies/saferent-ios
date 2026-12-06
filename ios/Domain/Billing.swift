//
//  Billing.swift
//  SafeRent
//
//  Landlord billing (Android Billing.kt + BillingRepositoryImpl). Plans, codes and prices always come
//  from the API. iOS shows plans, status, history and invoices; buying a plan is not offered here
//  (App Store rules), redeeming a coupon and cancel / resume are.
//

import Foundation

// MARK: - /billing/me

struct BillingTypeRef: Equatable, Hashable { var key: String; var label: String }
struct BillingUncovered: Equatable { var typeKey: String; var label: String; var group: String; var count: Int }

/// One plan the landlord has. `family` = RESIDENTIAL | PG | COMMERCIAL | LAND | ALL (admin can add more).
struct BillingOwnedPlan: Equatable, Identifiable {
    var family: String
    var groupLabel: String
    var planCode: String?
    var planName: String?
    /// nil = every type of the group (ALL: every type).
    var propertyTypes: [BillingTypeRef]?
    /// NONE | ACTIVE | GRACE | EXPIRED | CANCELLED
    var status: String
    var live: Bool
    var unitLimit: Int?
    var unitsUsed: Int
    var occupied: Int
    var periodMonths: Int?
    var endsAt: String?
    var graceEndsAt: String?
    var cancelAtPeriodEnd: Bool
    var scheduledPlanCode: String?
    var source: String?
    var id: String { family }

    var hasPlan: Bool { planCode != nil && status != "NONE" }
    func covers(group: String, typeKey: String) -> Bool {
        family == BillingGroups.all || (family == group && (propertyTypes.map { $0.contains { $0.key.caseInsensitiveCompare(typeKey) == .orderedSame } } ?? true))
    }

    static func from(_ f: JSON) -> BillingOwnedPlan? {
        guard let fam = f.textOrNil("family")?.uppercased() else { return nil }
        let p = f.obj("plan")
        return BillingOwnedPlan(
            family: fam, groupLabel: f.text("groupLabel"), planCode: p?.textOrNil("code")?.uppercased(), planName: p?.textOrNil("name"),
            propertyTypes: BillingMapper.types(f), status: f.textOrNil("status")?.uppercased() ?? "NONE", live: f.bool("live"),
            unitLimit: f.int("unitLimit"), unitsUsed: f.int("unitsUsed", 0), occupied: f.int("occupied", 0), periodMonths: f.int("periodMonths"),
            endsAt: f.textOrNil("endsAt"), graceEndsAt: f.textOrNil("graceEndsAt"), cancelAtPeriodEnd: f.bool("cancelAtPeriodEnd"),
            scheduledPlanCode: f.obj("scheduledChange")?.textOrNil("planCode")?.uppercased() ?? f.textOrNil("scheduledChange")?.uppercased(),
            source: f.textOrNil("source"))
    }
}

struct BillingFree: Equatable {
    /// AVAILABLE | IN_USE | USED_UP | RESET | USED_ON_ANOTHER_ACCOUNT
    var status: String
    var kind: String?
    var listingLive: Bool
    var listingEndsAt: String?
    var listingRenewalsLeft: Int
    var pgFreeUntil: String?
    var pgBedsLimit: Int
    var firstTenancyUsed: Bool
}

struct BillingBanner: Equatable { var type: String; var family: String?; var message: String }

struct BillingMe: Equatable {
    var enforcement = false
    var plans: [BillingOwnedPlan] = []
    var uncovered: [BillingUncovered] = []
    var free: BillingFree?
    var features: [String: Bool] = [:]
    var balances: [(String, Int)] = []
    var billingGstin: String?
    var banner: BillingBanner?

    func plan(_ family: String) -> BillingOwnedPlan? { plans.first { $0.family == family } }
    func covered(group: String, typeKey: String) -> Bool { plans.contains { $0.live && $0.covers(group: group, typeKey: typeKey) } }
    /// Missing key = allowed (the server decides).
    func allows(_ feature: String) -> Bool { features[feature] != false }

    static func == (a: BillingMe, b: BillingMe) -> Bool {
        a.enforcement == b.enforcement && a.plans == b.plans && a.uncovered == b.uncovered && a.free == b.free && a.features == b.features
            && a.balances.map(\.0) == b.balances.map(\.0) && a.balances.map(\.1) == b.balances.map(\.1) && a.billingGstin == b.billingGstin && a.banner == b.banner
    }
}

// MARK: - /billing/plans

struct BillingPeriod: Equatable, Hashable { var months: Int; var pricePaise: Int64; var savePercent: Int }
struct BillingFeature: Equatable, Hashable { var key: String; var label: String; var included: Bool?; var value: Int? }

struct BillingPlan: Equatable, Identifiable, Hashable {
    var code: String
    var name: String
    var family: String
    var groupLabel: String
    var propertyTypes: [BillingTypeRef]?
    var description: String
    var sortOrder: Int
    var unitLimit: Int?
    var unitLabel: String
    var periods: [BillingPeriod]
    var features: [BillingFeature]
    var id: String { code }
    func period(_ months: Int?) -> BillingPeriod? { periods.first { $0.months == months } }
}

// MARK: - history, redeem, referral

struct BillingHistoryItem: Equatable, Identifiable {
    var id: String; var title: String; var status: String; var totalPaise: Int64; var refundedPaise: Int64
    var method: String?; var paidAt: String?; var createdAt: String; var invoiceId: String?; var invoiceNumber: String?
}

struct BillingReferral: Equatable { var code: String; var joined: Int; var rewarded: Int; var rewardDays: Int; var referredBy: String? }
struct BillingRedeemResult: Equatable { var type: String; var title: String; var endsAt: String? }

/// HTTP 402 PLAN_REQUIRED (or the app's own PLAN_NEEDED from Add property).
/// reason: FEATURE | UNIT_LIMIT | TYPE_NOT_COVERED | FREE_USED_UP | EXPIRED | PLAN_NEEDED
struct PlanRequiredInfo: Equatable, Identifiable {
    var message: String
    var feature: String?
    var suggestedPlan: String?
    var reason: String
    var group: String? = nil
    var groupLabel: String? = nil
    var typeLabel: String? = nil
    var id: String { reason + (suggestedPlan ?? "") + (group ?? "") + message }

    static func from(message: String, details: JSON?) -> PlanRequiredInfo {
        PlanRequiredInfo(message: message.hasPrefix("Server error (") ? "" : message, feature: details?.textOrNil("feature"),
                         suggestedPlan: details?.textOrNil("suggestedPlan")?.uppercased(), reason: details?.textOrNil("reason")?.uppercased() ?? "FEATURE")
    }
}

// MARK: - helpers

/// Plan groups. Only the tab order is fixed here; codes and prices come from the API.
enum BillingGroups {
    static let residential = "RESIDENTIAL", pg = "PG", commercial = "COMMERCIAL", land = "LAND", all = "ALL"
    static let order = [residential, pg, commercial, land, all]

    static func sorted(_ groups: [String]) -> [String] {
        Array(Set(groups)).sorted { a, b in
            let ia = order.firstIndex(of: a) ?? order.count, ib = order.firstIndex(of: b) ?? order.count
            return ia == ib ? a < b : ia < ib
        }
    }

    /// A plan that lists the type wins; else PG / hostel → PG, category COMMERCIAL / LAND → that group, else RESIDENTIAL.
    static func groupOf(typeKey: String, category: String?, plans: [BillingPlan]) -> String {
        if let p = plans.first(where: { $0.family != all && ($0.propertyTypes?.contains { $0.key.caseInsensitiveCompare(typeKey) == .orderedSame } ?? false) }) { return p.family }
        let key = typeKey.uppercased(), cat = (category ?? "").uppercased()
        if key == "PG" || key.hasPrefix("PG_") || key.contains("HOSTEL") || cat.contains("PG") || cat.contains("HOSTEL") { return pg }
        if cat.contains("COMMERCIAL") { return commercial }
        if cat.contains("LAND") || cat.contains("PLOT") || cat.contains("AGRI") || key.contains("PLOT") || key.contains("LAND") { return land }
        return residential
    }
}

enum BillingText {
    /// 99900 → "₹999"; 212294 → "₹2,122.94".
    static func rupees(_ paise: Int64) -> String {
        let whole = Money.rupees(String(abs(paise) / 100))
        let rest = abs(paise) % 100
        let t = rest == 0 ? whole : whole + "." + String(format: "%02d", rest)
        return paise < 0 ? "-" + t : t
    }

    /// ISO instant → "4 Dec 2027" in IST.
    static func date(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        guard let d = ISODate.parse(iso) else { return DateText.pretty(iso) }
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        f.timeZone = TimeZone(identifier: "Asia/Kolkata")
        return f.string(from: d)
    }

    static func gstinOk(_ t: String) -> Bool {
        t.trimmingCharacters(in: .whitespaces).uppercased().range(of: "^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$", options: .regularExpression) != nil
    }
}

enum BillingMapper {
    static func types(_ o: JSON) -> [BillingTypeRef]? {
        guard let arr = o["propertyTypes"]?.array else { return nil }
        return arr.compactMap { t in t.textOrNil("key").map { BillingTypeRef(key: $0.uppercased(), label: t.textOrNil("label") ?? $0) } }
    }

    static func me(_ o: JSON) -> BillingMe {
        let plansJSON = o.arrayAt("plans").isEmpty ? o.arrayAt("families") : o.arrayAt("plans")
        var me = BillingMe()
        me.enforcement = o.bool("enforcement")
        me.plans = plansJSON.compactMap { BillingOwnedPlan.from($0) }
        me.uncovered = o.arrayAt("uncovered").compactMap { u in
            u.textOrNil("typeKey").map { BillingUncovered(typeKey: $0.uppercased(), label: u.text("label"), group: u.text("group").uppercased(), count: u.int("count", 0)) }
        }
        me.free = o.obj("free").map { f in
            BillingFree(status: f.textOrNil("status")?.uppercased() ?? "AVAILABLE", kind: f.textOrNil("kind")?.uppercased(), listingLive: f.bool("listingLive"),
                        listingEndsAt: f.textOrNil("listingEndsAt"), listingRenewalsLeft: f.int("listingRenewalsLeft", 0), pgFreeUntil: f.textOrNil("pgFreeUntil"),
                        pgBedsLimit: f.int("pgBedsLimit", 10), firstTenancyUsed: f.bool("firstTenancyUsed"))
        }
        if case .object(let feats)? = o["features"] { for (k, v) in feats { if let b = v.bool { me.features[k] = b } } }
        me.balances = o.arrayAt("balances").compactMap { b in b.textOrNil("addonCode").map { ($0.uppercased(), b.int("quantity", 0)) } }
        me.billingGstin = o.textOrNil("billingGstin")
        me.banner = o.obj("banner").flatMap { b in b.textOrNil("message").map { BillingBanner(type: b.text("type").uppercased(), family: b.textOrNil("family")?.uppercased(), message: $0) } }
        return me
    }

    static func plans(_ o: JSON) -> [BillingPlan] {
        o.arrayAt("plans").compactMap { p -> BillingPlan? in
            guard let code = p.textOrNil("code")?.uppercased() else { return nil }
            return BillingPlan(
                code: code, name: p.text("name"), family: p.textOrNil("family")?.uppercased() ?? BillingGroups.residential, groupLabel: p.text("groupLabel"),
                propertyTypes: types(p), description: p.text("description"), sortOrder: p.int("sortOrder", 0), unitLimit: p.int("unitLimit"), unitLabel: p.text("unitLabel"),
                periods: p.arrayAt("periods").compactMap { x in x.int("months").flatMap { $0 > 0 ? BillingPeriod(months: $0, pricePaise: Int64(x.double("pricePaise") ?? 0), savePercent: x.int("savePercent", 0)) : nil } }
                    .sorted { $0.months < $1.months },
                features: p.arrayAt("features").compactMap { f in f.textOrNil("key").map { BillingFeature(key: $0, label: f.textOrNil("label") ?? $0, included: f.boolOrNil("included"), value: f.int("value")) } })
        }
        .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }
}

/// Billing calls. Names start with "billing" (nothing here logs ids, codes or amounts).
final class BillingRepository {
    static let shared = BillingRepository()
    private let api = APIClient.shared

    func me() async -> Result<BillingMe, AppError> { Repo.call(await api.send("billing GET me", "GET", "api/v1/billing/me", noCache: true)) { BillingMapper.me($0.data) } }
    func plans() async -> Result<[BillingPlan], AppError> { Repo.call(await api.send("billing GET plans", "GET", "api/v1/billing/plans", noCache: true)) { BillingMapper.plans($0.data) } }

    func history(page: Int) async -> Result<(items: [BillingHistoryItem], totalPages: Int), AppError> {
        Repo.call(await api.send("billing GET history", "GET", "api/v1/billing/history", query: ["page": String(page), "pageSize": "20"], noCache: true)) { r in
            let list = r.data.array ?? r.data.arrayAt("items")
            let items = list.compactMap { o -> BillingHistoryItem? in
                guard let id = o.textOrNil("id") else { return nil }
                return BillingHistoryItem(id: id, title: o.text("title"), status: o.text("status").uppercased(), totalPaise: Int64(o.double("totalPaise") ?? 0),
                                          refundedPaise: Int64(o.double("refundedPaise") ?? 0), method: o.textOrNil("method"), paidAt: o.textOrNil("paidAt"),
                                          createdAt: o.text("createdAt"), invoiceId: o.obj("invoice")?.textOrNil("id"), invoiceNumber: o.obj("invoice")?.textOrNil("number"))
            }
            return (items, r.meta.int("totalPages", page))
        }
    }

    func invoicePdf(_ id: String) async -> Data? { await api.fileData("api/v1/billing/invoices/\(id)/pdf") }

    func redeem(_ code: String) async -> Result<BillingRedeemResult, AppError> {
        Repo.call(await api.send("billing POST redeem", "POST", "api/v1/billing/redeem", body: JSON(any: ["code": code.trimmed.uppercased()]))) { r in
            BillingRedeemResult(type: r.data.text("type").uppercased(), title: r.data.text("title"), endsAt: r.data.textOrNil("endsAt"))
        }
    }

    func referral() async -> Result<BillingReferral, AppError> {
        Repo.call(await api.send("billing GET referral", "GET", "api/v1/billing/referral", noCache: true)) { r in
            BillingReferral(code: r.data.text("code"), joined: r.data.int("joined", 0), rewarded: r.data.int("rewarded", 0), rewardDays: r.data.int("rewardDays", 0), referredBy: r.data.textOrNil("referredBy"))
        }
    }

    func applyReferral(_ code: String) async -> Result<Int, AppError> {
        Repo.call(await api.send("billing POST referral apply", "POST", "api/v1/billing/referral/apply", body: JSON(any: ["code": code.trimmed.uppercased()]))) { $0.data.int("rewardDays", 0) }
    }

    private func meAction(_ name: String, _ method: String, _ path: String, body: JSON? = nil) async -> Result<BillingMe, AppError> {
        Repo.call(await api.send(name, method, path, body: body)) { BillingMapper.me($0.data) }
    }
    func cancel(_ family: String) async -> Result<BillingMe, AppError> { await meAction("billing POST cancel", "POST", "api/v1/billing/subscriptions/\(family)/cancel") }
    func resume(_ family: String) async -> Result<BillingMe, AppError> { await meAction("billing POST resume", "POST", "api/v1/billing/subscriptions/\(family)/resume") }
    func keepPlan(_ family: String) async -> Result<BillingMe, AppError> {
        await meAction("billing PUT scheduled change", "PUT", "api/v1/billing/subscriptions/\(family)/scheduled-change", body: JSON.body(["planCode": nil]))
    }
    func renewFreeListing() async -> Result<BillingMe, AppError> { await meAction("billing POST free listing renew", "POST", "api/v1/billing/free-listing/renew") }
    func saveGstin(_ gstin: String?) async -> Result<BillingMe, AppError> {
        await meAction("billing PUT gstin", "PUT", "api/v1/billing/gstin", body: JSON.body(["gstin": gstin?.trimmed.uppercased().nilIfEmpty]))
    }
}
