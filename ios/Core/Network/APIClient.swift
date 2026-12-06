//
//  APIClient.swift
//  SafeRent
//
//  Every SafeRent API call (Android Retrofit + SafeApiCall + AuthInterceptor + ApiCache):
//  - envelope { success, message, data, meta } / error { message, errorCode, reason, details },
//  - Firebase ID token on our host only; a 401 is retried once with a fresh token, and only if that is
//    rejected too with an auth error the session is expired,
//  - blocked accounts (4xx ACCOUNT_*) → SessionEvents.accountBlocked,
//  - small in-memory cache of GETs (cleared by any change, pull to refresh, sign out),
//  - never throws; never logs query strings, bodies or tokens.
//

import Foundation

enum APIConfig {
    /// Same server as the Android app (local.properties SAFERENT_API_URL).
    static let baseURL = URL(string: "https://dev.saferenttechnologies.com/")!
    static var host: String { baseURL.host ?? "" }
}

/// Firebase ID token source (FirebasePhoneAuth sets this up; nil when signed out).
protocol IDTokenProvider: AnyObject {
    func idToken(forceRefresh: Bool) async -> String?
}

struct APIResponse {
    let data: JSON
    let message: String
    let code: Int
    let meta: JSON
    let etag: String?
}

final class APIClient {
    static let shared = APIClient()
    weak var tokens: IDTokenProvider?

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private let tag = "SafeRent-Api"

    /// [path] like "api/v1/auth/me". [noCache] = always ask the server (Android "Cache-Control: no-cache").
    func send(
        _ name: String,
        _ method: String,
        _ path: String,
        query: [String: String?] = [:],
        body: JSON? = nil,
        headers: [String: String] = [:],
        noCache: Bool = false,
        timeout: TimeInterval = 30
    ) async -> Result<APIResponse, AppError> {
        guard var comps = URLComponents(url: APIConfig.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            return .failure(.unknown(nil))
        }
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }.sorted { $0.name < $1.name }
        if !items.isEmpty { comps.queryItems = items }
        guard let url = comps.url else { return .failure(.unknown(nil)) }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body.data()
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }

        // Something is being changed → whatever we kept may be out of date.
        if method != "GET" { ApiCache.clear() }
        let cacheKey = url.absoluteString
        if method == "GET", !noCache, ApiCache.cacheable(path), let hit = ApiCache.get(cacheKey) {
            return finish(name, path, hit.code, hit.data, hit.etag)
        }
        return await perform(name, path, req, cacheKey: method == "GET" && ApiCache.cacheable(path) ? cacheKey : nil)
    }

    /// Multipart upload (files + text fields). [files] = (field, filename, mime, data).
    func upload(
        _ name: String,
        _ path: String,
        fields: [String: String] = [:],
        files: [(field: String, filename: String, mime: String, data: Data)],
        repeated: [(String, String)] = [],
        method: String = "POST",
        timeout: TimeInterval = 120
    ) async -> Result<APIResponse, AppError> {
        let boundary = "SafeRent-\(UUID().uuidString)"
        var body = Data()
        func add(_ s: String) { body.append(s.data(using: .utf8)!) }
        for (k, v) in fields.sorted(by: { $0.key < $1.key }) {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        for (k, v) in repeated {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        for f in files {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(f.field)\"; filename=\"\(f.filename)\"\r\nContent-Type: \(f.mime)\r\n\r\n")
            body.append(f.data)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        var req = URLRequest(url: APIConfig.baseURL.appendingPathComponent(path), timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body
        ApiCache.clear()
        return await perform(name, path, req, cacheKey: nil)
    }

    /// Raw bytes of a signed-in file (photos, PDFs) on our host.
    func fileData(_ urlOrPath: String) async -> Data? {
        guard let url = absoluteURL(urlOrPath) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 60)
        if url.host == APIConfig.host, let t = await tokens?.idToken(forceRefresh: false) {
            req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse)?.statusCode ?? 0 < 300 else { return nil }
        return data
    }

    func absoluteURL(_ s: String) -> URL? {
        if s.hasPrefix("http") { return URL(string: s) }
        let trimmed = s.hasPrefix("/") ? String(s.dropFirst()) : s
        return URL(string: trimmed, relativeTo: APIConfig.baseURL)?.absoluteURL
    }

    // MARK: -

    private func perform(_ name: String, _ path: String, _ request: URLRequest, cacheKey: String?) async -> Result<APIResponse, AppError> {
        let ours = request.url?.host == APIConfig.host
        let token = ours ? await tokens?.idToken(forceRefresh: false) : nil
        var (data, http, error) = await run(request, token: token)
        if let error { Log.w(tag, "✗ \(name) → \(error)"); return .failure(error) }

        var blocked = token != nil ? blockedInfo(http!.statusCode, data) : nil
        var refreshed = false
        // 401 with a cached token may be stale → fresh token, try once more.
        if token != nil, http!.statusCode == 401, blocked == nil, let fresh = await tokens?.idToken(forceRefresh: true) {
            refreshed = true
            (data, http, error) = await run(request, token: fresh)
            if let error { return .failure(error) }
            blocked = blockedInfo(http!.statusCode, data)
        }
        if token != nil {
            if let blocked {
                SessionEvents.shared.emit(.accountBlocked(blocked))
            } else if http!.statusCode == 401, refreshed, SessionRules.isAuthFailure(JSON.parse(data)?.textOrNil("errorCode")) {
                SessionEvents.shared.emit(.expired)
            }
        }
        let code = http!.statusCode
        let etag = http!.value(forHTTPHeaderField: "ETag")
        if let cacheKey, (200..<300).contains(code), let data, data.count <= ApiCache.maxBytes,
           (http!.value(forHTTPHeaderField: "Content-Type") ?? "").contains("json") {
            ApiCache.put(cacheKey, ApiCache.Entry(code: code, data: data, etag: etag))
        }
        return finish(name, path, code, data, etag)
    }

    private func run(_ request: URLRequest, token: String?) async -> (Data?, HTTPURLResponse?, AppError?) {
        var r = request
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, resp) = try await session.data(for: r)
            guard let http = resp as? HTTPURLResponse else { return (nil, nil, .unknown(nil)) }
            return (data, http, nil)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: return (nil, nil, .timeout)
            case .cancelled: return (nil, nil, .unknown(nil))
            default: return (nil, nil, .network)
            }
        } catch {
            return (nil, nil, .network)
        }
    }

    private func blockedInfo(_ code: Int, _ data: Data?) -> AccountBlockedInfo? {
        guard (400...499).contains(code), let j = JSON.parse(data) else { return nil }
        let details = j["details"]
        guard BlockedRules.isBlocked(httpCode: code, errorCode: j.textOrNil("errorCode"), reason: j.textOrNil("reason"), details: details) else { return nil }
        return BlockedRules.info(errorCode: j.textOrNil("errorCode"), message: j.text("message"), details: details)
    }

    private func finish(_ name: String, _ path: String, _ code: Int, _ data: Data?, _ etag: String?) -> Result<APIResponse, AppError> {
        if code == 304 {
            Log.d(tag, "✓ \(name) → 304")
            return .success(APIResponse(data: .null, message: "", code: 304, meta: .null, etag: etag))
        }
        let json = JSON.parse(data)
        guard (200..<300).contains(code) else {
            let errorCode = json?.textOrNil("errorCode")
            let reason = json?.textOrNil("reason")
            let message = json?.textOrNil("message") ?? "Server error (\(code)). Please try again."
            let details = json?["details"].flatMap { $0.isNull ? nil : $0 }
            Log.w(tag, "✗ \(name) → HTTP \(code) errorCode=\(errorCode ?? "-")")
            if BlockedRules.isBlocked(httpCode: code, errorCode: errorCode, reason: reason, details: details) {
                return .failure(.accountBlocked(BlockedRules.info(errorCode: errorCode, message: message, details: details)))
            }
            // 402 PLAN_REQUIRED from any API → one plan sheet (never a sign out).
            if code == 402 { BillingRouter.shared.show(PlanRequiredInfo.from(message: message, details: details)) }
            return .failure(.server(httpCode: code, errorCode: errorCode, reason: reason, message: message, details: details))
        }
        guard let json else { Log.w(tag, "✗ \(name) → HTTP \(code) empty body"); return .failure(.parse) }
        if json["success"]?.bool == false {
            let m = json.textOrNil("message") ?? "Something went wrong. Please try again."
            return .failure(.server(httpCode: code, errorCode: nil, reason: nil, message: m, details: nil))
        }
        Log.d(tag, "✓ \(name) → HTTP \(code)")
        return .success(APIResponse(data: json["data"] ?? .null, message: json.text("message"), code: code, meta: json["meta"] ?? .null, etag: etag))
    }
}

/// When a 401 really means "signed out".
enum SessionRules {
    static let authCodes: Set<String> = [
        "UNAUTHORIZED", "UNAUTHENTICATED", "AUTH_REQUIRED", "TOKEN_EXPIRED", "TOKEN_INVALID",
        "INVALID_TOKEN", "TOKEN_REVOKED", "SESSION_EXPIRED", "ID_TOKEN_EXPIRED", "ID_TOKEN_REVOKED",
    ]
    /// No code (plain 401) or an auth code → session gone; any other code → that screen's error only.
    static func isAuthFailure(_ code: String?) -> Bool {
        guard let c = code, !c.isEmpty else { return true }
        return authCodes.contains(c.uppercased())
    }
}

/// In-memory cache of our GETs, so data loaded once isn't fetched again on every screen open.
/// Cleared by any POST / PUT / PATCH / DELETE, pull to refresh, a push, and sign-out.
enum ApiCache {
    struct Entry { let code: Int; let data: Data; let etag: String? }
    static let maxBytes = 1024 * 1024
    private static let maxEntries = 150
    private static let skip = ["/config", "/splash", "/files/", "/pdf", "/auth", "/phone/", "/devices", "/fcm", "/documents", "/users/lookup", "/tenants/report", "/kyc", "/billing"]
    private static var entries: [String: Entry] = [:]
    private static var order: [String] = []

    static func cacheable(_ path: String) -> Bool {
        let p = "/" + path
        return p.contains("/api/") && !skip.contains { p.lowercased().contains($0) }
    }

    static func get(_ key: String) -> Entry? {
        guard let e = entries[key] else { return nil }
        order.removeAll { $0 == key }; order.append(key)
        return e
    }

    static func put(_ key: String, _ e: Entry) {
        entries[key] = e
        order.removeAll { $0 == key }; order.append(key)
        while order.count > maxEntries { entries.removeValue(forKey: order.removeFirst()) }
    }

    static func clear() { entries.removeAll(); order.removeAll() }
}
