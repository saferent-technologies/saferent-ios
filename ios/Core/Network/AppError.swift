//
//  AppError.swift
//  SafeRent
//
//  App-wide error model (Android AppError). `message` is always safe to show.
//

import Foundation

nonisolated enum AccountStatus: String {
    case active = "ACTIVE", suspended = "SUSPENDED", deactivated = "DEACTIVATED", deleted = "DELETED"

    /// Missing → ACTIVE; unknown → DEACTIVATED.
    static func fromServer(_ value: String?) -> AccountStatus {
        let v = (value ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        if v.isEmpty { return .active }
        return AccountStatus(rawValue: v) ?? .deactivated
    }
}

nonisolated struct SupportContact: Equatable {
    var email: String?
    var phone: String?
    var whatsapp: String?
    var helpCenterUrl: String?
    var isEmpty: Bool { email == nil && phone == nil && whatsapp == nil && helpCenterUrl == nil }
}

nonisolated struct AccountBlockedInfo: Equatable {
    var status: AccountStatus
    var title: String = ""
    var message: String = ""
    var reason: String?
    var changedAt: Date?
    var support: SupportContact?
}

nonisolated enum AppError: Error, Equatable {
    case network
    case timeout
    /// Non-2xx. `details` = raw "details" of the error envelope (each feature reads what it needs).
    case server(httpCode: Int, errorCode: String?, reason: String?, message: String, details: JSON?)
    /// 400 VALIDATION_ERROR (profile): missing fields.
    case validation(message: String, missingFields: [String])
    case accountBlocked(AccountBlockedInfo)
    /// 400 with details.issues[] → message per field path.
    case fieldIssues(message: String, issues: [String: String])
    case conflict(message: String, versionConflict: Bool)
    /// 412 INVALID_STATE.
    case invalidState(message: String, problems: [String], errorCode: String?)
    case emailInUse(message: String)
    case loginMethodDisabled
    case parse
    case unknown(String?)

    var message: String {
        switch self {
        case .network: return "No internet connection. Please check your network."
        case .timeout: return "The server took too long to respond. Please try again."
        case .server(_, _, _, let m, _): return m
        case .validation(let m, _): return m
        case .accountBlocked(let info): return info.message.isEmpty ? "This account can no longer be used." : info.message
        case .fieldIssues(let m, _): return m
        case .conflict(let m, _): return m
        case .invalidState(let m, _, _): return m
        case .emailInUse(let m): return m
        case .loginMethodDisabled: return "Phone sign-in is turned off right now"
        case .parse: return "Unexpected response from the server."
        case .unknown(let m): return m ?? "Something went wrong. Please try again."
        }
    }

    var httpCode: Int? { if case .server(let c, _, _, _, _) = self { return c }; return nil }
    var isAccountBlocked: Bool { if case .accountBlocked = self { return true }; return false }

    /// Messages shown to users skip blocked accounts (the app shows the blocked screen instead).
    var shown: String? { isAccountBlocked ? nil : message }
}

/// Blocked-account rules (Android AccountBlockedMapper): any 4xx with an ACCOUNT_* code or a non-active details.accountStatus.
enum BlockedRules {
    static let codes: Set<String> = ["ACCOUNT_DELETED", "ACCOUNT_DISABLED", "ACCOUNT_DEACTIVATED", "ACCOUNT_SUSPENDED", "ACCOUNT_BLOCKED"]
    static let statuses: Set<String> = ["DELETED", "DEACTIVATED", "SUSPENDED", "DISABLED", "BLOCKED"]

    static func isBlocked(httpCode: Int, errorCode: String?, reason: String?, details: JSON?) -> Bool {
        guard (400...499).contains(httpCode) else { return false }
        if let c = errorCode?.uppercased(), codes.contains(c) { return true }
        if let r = reason?.uppercased(), codes.contains(r) { return true }
        if let s = details?.textOrNil("accountStatus")?.uppercased(), statuses.contains(s) { return true }
        return false
    }

    static func info(errorCode: String?, message: String, details: JSON?) -> AccountBlockedInfo {
        let code = errorCode?.uppercased()
        var status = AccountStatus.fromServer(details?.textOrNil("accountStatus"))
        if details?.textOrNil("accountStatus") == nil || status == .active {
            switch code {
            case "ACCOUNT_DELETED": status = .deleted
            case "ACCOUNT_SUSPENDED": status = .suspended
            default: status = .deactivated
            }
        }
        let s = details?.obj("support")
        let support = s.map {
            SupportContact(email: $0.textOrNil("email"), phone: $0.textOrNil("phone"), whatsapp: $0.textOrNil("whatsapp"), helpCenterUrl: $0.textOrNil("helpCenterUrl"))
        }
        return AccountBlockedInfo(
            status: status,
            title: details?.textOrNil("title") ?? "",
            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            reason: details?.textOrNil("reason"),
            changedAt: details?.textOrNil("at").flatMap(ISODate.parse),
            support: support?.isEmpty == true ? nil : support
        )
    }
}

/// ISO-8601 with or without fractional seconds.
nonisolated enum ISODate {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()

    static func parse(_ s: String) -> Date? { withFraction.date(from: s) ?? plain.date(from: s) }
}

/// Field issues of a 400 (details.issues[] = { path, message }); path may be an array → joined with ".".
nonisolated extension AppError {
    /// 400 → fieldIssues, else unchanged (Android OwnerMapper.error).
    func withFieldIssues() -> AppError {
        guard case .server(let code, let errorCode, _, let message, let details) = self else { return self }
        if code == 400 {
            var issues: [String: String] = [:]
            for i in details?.arrayAt("issues") ?? [] {
                let path: String
                if let parts = i["path"]?.array { path = parts.map(\.string).joined(separator: ".") } else { path = i.text("path") }
                guard !path.isEmpty else { continue }
                issues[path] = i.textOrNil("message") ?? message
            }
            return .fieldIssues(message: message, issues: issues)
        }
        if code == 409 {
            let version = (errorCode ?? "").uppercased().contains("VERSION")
            return .conflict(message: message, versionConflict: version)
        }
        if code == 412 {
            let problems = details?.strings("problems") ?? []
            return .invalidState(message: message, problems: problems, errorCode: errorCode)
        }
        return self
    }
}
