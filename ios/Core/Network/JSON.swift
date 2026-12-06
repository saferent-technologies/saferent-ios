//
//  JSON.swift
//  SafeRent
//
//  Lenient JSON value (like kotlinx JsonElement + the Android mappers' text() / int() helpers):
//  a missing or wrong-typed field never crashes, it just reads as empty / nil.
//

import Foundation

nonisolated enum JSON: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    // MARK: parse / encode

    /// Gives dictionary literals an explicit [String: Any] type, so mixed values (text, numbers, NSNull) are fine.
    init(any dict: [String: Any]) { self.init(any: dict as Any?) }

    init(any value: Any?) {
        switch value {
        case nil, is NSNull: self = .null
        case let n as NSNumber:
            // JSONSerialization gives booleans as NSNumber too.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) } else { self = .number(n.doubleValue) }
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map { JSON(any: $0) })
        case let d as [String: Any]: self = .object(d.mapValues { JSON(any: $0) })
        case let b as Bool: self = .bool(b)
        case let i as Int: self = .number(Double(i))
        case let d as Double: self = .number(d)
        case let j as JSON: self = j
        default: self = .null
        }
    }

    static func parse(_ data: Data?) -> JSON? {
        guard let data, !data.isEmpty,
              let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return JSON(any: any)
    }

    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n.rounded() == n && abs(n) < 1e15 ? Int(n) as Any : n
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }

    func data() -> Data {
        (try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])) ?? Data()
    }

    var rawString: String { String(data: data(), encoding: .utf8) ?? "" }

    // MARK: read

    subscript(key: String) -> JSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var object: [String: JSON]? { if case .object(let o) = self { return o }; return nil }
    var array: [JSON]? { if case .array(let a) = self { return a }; return nil }
    var isNull: Bool { if case .null = self { return true }; return false }

    /// String form of a primitive ("12", "true", "abc"); "" for null / objects.
    var string: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return n.rounded() == n && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return ""
        }
    }

    var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    var int: Int? { double.map { Int($0) } }

    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .string(let s): return s.lowercased() == "true" ? true : (s.lowercased() == "false" ? false : nil)
        case .number(let n): return n != 0
        default: return nil
        }
    }

    // Android-style helpers on objects.
    func text(_ key: String) -> String { self[key]?.string ?? "" }
    func textOrNil(_ key: String) -> String? { let t = text(key).trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
    func int(_ key: String) -> Int? { self[key]?.int }
    func int(_ key: String, _ fallback: Int) -> Int { self[key]?.int ?? fallback }
    func double(_ key: String) -> Double? { self[key]?.double }
    func bool(_ key: String) -> Bool { self[key]?.bool ?? false }
    func boolOrNil(_ key: String) -> Bool? { self[key]?.bool }
    func obj(_ key: String) -> JSON? { if let v = self[key], case .object = v { return v }; return nil }
    /// First array found under any of [keys] (or self when self is an array).
    func arrayAt(_ keys: String...) -> [JSON] {
        if case .array(let a) = self { return a }
        for k in keys { if let a = self[k]?.array { return a } }
        return []
    }
    func strings(_ key: String) -> [String] { self[key]?.array?.compactMap { $0.isNull ? nil : $0.string } ?? [] }
}

/// Body builder: `[ "a": 1, "b": nil ]` → JSON object (nil → JSON null).
nonisolated extension JSON {
    static func body(_ dict: [String: Any?]) -> JSON {
        .object(dict.mapValues { JSON(any: $0 ?? NSNull()) })
    }
}
