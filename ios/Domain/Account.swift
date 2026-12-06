//
//  Account.swift
//  SafeRent
//
//  Signed-in account, login consent and the user profile form (Android domain/model Account, Auth, Consent, UserProfile).
//

import Foundation

enum UserRole: String, CaseIterable, Identifiable {
    case tenant = "TENANT", landlord = "LANDLORD"
    var id: String { rawValue }

    /// Server role string ("LANDLORD" / "tenant") → role, unknown → nil.
    static func of(_ value: String?) -> UserRole? {
        guard let v = value?.trimmingCharacters(in: .whitespaces).uppercased(), !v.isEmpty else { return nil }
        return UserRole(rawValue: v)
    }
}

enum Gender: String, CaseIterable, Identifiable {
    case male = "MALE", female = "FEMALE", other = "OTHER", preferNotToSay = "PREFER_NOT_TO_SAY"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .male: return "Male"
        case .female: return "Female"
        case .other: return "Other"
        case .preferNotToSay: return "Prefer not to say"
        }
    }
    static func of(_ value: String?) -> Gender? { value.flatMap { Gender(rawValue: $0.trimmingCharacters(in: .whitespaces).uppercased()) } }
}

/// The signed-in SafeRent account (GET auth/me → user).
struct AccountUser: Equatable {
    var id = ""
    var phone: String?
    var fullName = ""
    var role: UserRole?
    var roles: [UserRole] = []
    var gender: Gender?
    /// "YYYY-MM-DD"
    var dateOfBirth = ""
    var city = ""
    var state = ""
    var email = ""
    var occupation = ""
    var isProfileCompleted = false
    var termsAccepted = false
    /// Identity verified → full name can't be changed.
    var nameLocked = false

    /// All roles; falls back to [role] when the server sends no list.
    var allRoles: [UserRole] { roles.isEmpty ? [role].compactMap { $0 } : roles }

    static func from(_ j: JSON) -> AccountUser {
        var roles: [UserRole] = []
        for r in j.strings("roles") { if let x = UserRole.of(r), !roles.contains(x) { roles.append(x) } }
        return AccountUser(
            id: j.text("id"),
            phone: j.textOrNil("phone"),
            fullName: j.text("fullName"),
            role: UserRole.of(j.textOrNil("role")),
            roles: roles,
            gender: Gender.of(j.textOrNil("gender")),
            dateOfBirth: String(j.text("dateOfBirth").prefix(10)),
            city: j.text("city"),
            state: j.text("state"),
            email: j.text("email"),
            occupation: j.text("occupation"),
            isProfileCompleted: j.bool("isProfileCompleted"),
            nameLocked: j.bool("nameLocked")
        )
    }

    /// auth/me data: `{ "user": {...}, "termsAccepted": true }` or the user object itself.
    static func fromMe(_ data: JSON) -> AccountUser? {
        guard data.object != nil else { return nil }
        if let u = data.obj("user") {
            var user = from(u)
            user.termsAccepted = data.bool("termsAccepted")
            return user
        }
        return from(data)
    }
}

/// POST auth/phone/complete (right after Firebase OTP).
struct PhoneCompletion {
    var ok = true
    var accountStatus: AccountStatus = .active
    var registrationRequired = false
    var isProfileCompleted = false
    var missingFields: [String] = []
    var termsAccepted = false
    var fcmTokenSaved = false

    static func from(_ j: JSON) -> PhoneCompletion {
        PhoneCompletion(
            ok: j.boolOrNil("ok") ?? true,
            accountStatus: AccountStatus.fromServer(j.textOrNil("accountStatus")),
            registrationRequired: j.bool("registrationRequired"),
            isProfileCompleted: j.bool("isProfileCompleted"),
            missingFields: j.strings("missingFields"),
            termsAccepted: j.bool("termsAccepted"),
            fcmTokenSaved: j.bool("fcmTokenSaved")
        )
    }
}

/// What the user ticked on the login screen. Sent later with the user profile.
struct LoginConsent: Equatable {
    var termsAccepted: Bool
    var whatsappOptIn: Bool
    /// When Terms was ticked (milliseconds since 1970).
    var consentTimeMillis: Int64
}

/// Which dashboard to open: saved choice if the account still has it, else user.role.
enum ActiveRole {
    static func resolve(saved: UserRole?, user: AccountUser) -> UserRole? {
        if let saved, user.allRoles.contains(saved) { return saved }
        return user.role ?? user.allRoles.first
    }
}

/// Where to go after sign-in (or app start while signed in).
enum PostLoginDestination: Equatable {
    case dashboard(user: AccountUser, activeRole: UserRole?)
    case userProfile(user: AccountUser?, registrationRequired: Bool, skippable: Bool)
}

enum IndianPhone {
    static let countryCode = "+91"
    static let length = 10

    /// Digits only, max 10 (also drops a pasted +91 / leading 0).
    static func sanitize(_ input: String) -> String {
        var digits = input.filter(\.isNumber)
        if digits.count > length, digits.hasPrefix("91") { digits.removeFirst(2) }
        if digits.count > length, digits.hasPrefix("0") { digits.removeFirst() }
        return String(digits.prefix(length))
    }

    /// 10 digits, starting 6–9 (all Indian mobile numbers).
    static func isValid(_ digits: String) -> Bool {
        guard digits.count == length, let f = digits.first else { return false }
        return "6789".contains(f)
    }

    static func e164(_ digits: String) -> String { countryCode + digits }

    /// "98490 12345"
    static func format(_ digits: String) -> String {
        digits.count <= 5 ? digits : String(digits.prefix(5)) + " " + String(digits.dropFirst(5))
    }
}

// MARK: - User profile form

enum UserProfileField: String, CaseIterable {
    case fullName, role, gender, dateOfBirth, city, state, email, occupation, referralCode
    /// Terms + Privacy missing (ticked on the login screen, not here).
    case consents

    static func fromServer(_ key: String) -> UserProfileField? {
        allCases.first { $0.rawValue.lowercased() == key.trimmingCharacters(in: .whitespaces).lowercased() }
    }
}

struct UserProfileForm: Equatable {
    var fullName = ""
    var role: UserRole?
    var gender: Gender?
    /// "YYYY-MM-DD"
    var dateOfBirth = ""
    var city = ""
    var state = ""
    var email = ""
    var occupation = ""
    var referralCode = ""

    static func from(_ user: AccountUser?) -> UserProfileForm {
        UserProfileForm(
            fullName: user?.fullName ?? "",
            role: user?.role,
            gender: user?.gender,
            dateOfBirth: user?.dateOfBirth ?? "",
            city: user?.city ?? "",
            state: user?.state ?? "",
            email: user?.email ?? "",
            occupation: user?.occupation ?? ""
        )
    }
}

/// Simple calendar date ("YYYY-MM-DD"), no time zone.
/// Plain value type: usable from any context (default arguments, background work).
nonisolated struct SimpleDate: Comparable, Hashable {
    var year: Int
    var month: Int
    var day: Int

    static func < (a: SimpleDate, b: SimpleDate) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }

    static func today() -> SimpleDate {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return SimpleDate(year: c.year!, month: c.month!, day: c.day!)
    }

    /// Parses "YYYY-MM-DD"; nil when malformed or not a real date.
    static func parse(_ value: String) -> SimpleDate? {
        let parts = value.trimmingCharacters(in: .whitespaces).prefix(10).split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m) else { return nil }
        guard d >= 1, d <= daysIn(y, m) else { return nil }
        return SimpleDate(year: y, month: m, day: d)
    }

    static func daysIn(_ y: Int, _ m: Int) -> Int {
        switch m {
        case 2: return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Midnight of this date in the phone's calendar (for DatePicker).
    var date: Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }

    static func from(_ date: Date) -> SimpleDate {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return SimpleDate(year: c.year!, month: c.month!, day: c.day!)
    }

    /// "12 Apr 1998"
    var pretty: String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(day) \(months[month - 1]) \(year)"
    }
}

enum UserProfileValidator {
    static let minAge = 18
    private static let emailRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$"#)

    static func age(_ dob: SimpleDate, today: SimpleDate) -> Int {
        let beforeBirthday = today.month < dob.month || (today.month == dob.month && today.day < dob.day)
        return today.year - dob.year - (beforeBirthday ? 1 : 0)
    }

    static func emailOK(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return emailRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// Field → message. Empty = valid. Every detail is required except email and the referral code.
    static func validate(_ f: UserProfileForm, today: SimpleDate) -> [UserProfileField: String] {
        var e: [UserProfileField: String] = [:]
        if f.fullName.trimmingCharacters(in: .whitespaces).isEmpty { e[.fullName] = "Enter your full name" }
        if f.role == nil { e[.role] = "Choose landlord or tenant" }
        if f.gender == nil { e[.gender] = "Select your gender" }
        let dob = SimpleDate.parse(f.dateOfBirth)
        if f.dateOfBirth.trimmingCharacters(in: .whitespaces).isEmpty {
            e[.dateOfBirth] = "Select your date of birth"
        } else if dob == nil || dob! > today {
            e[.dateOfBirth] = "Enter a valid date of birth"
        } else if age(dob!, today: today) < minAge {
            e[.dateOfBirth] = "You must be at least \(minAge) years old"
        }
        if f.city.trimmingCharacters(in: .whitespaces).isEmpty { e[.city] = "Enter your city" }
        if f.state.trimmingCharacters(in: .whitespaces).isEmpty { e[.state] = "Enter your state" }
        let email = f.email.trimmingCharacters(in: .whitespaces)
        if !email.isEmpty, !emailOK(email) { e[.email] = "Enter a valid email" }
        // Occupation is asked of tenants only.
        if f.role == .tenant, f.occupation.trimmingCharacters(in: .whitespaces).isEmpty { e[.occupation] = "Enter your occupation" }
        return e
    }
}
