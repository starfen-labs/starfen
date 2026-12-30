import Foundation

/// A value of JSON that is read without a fixed shape: what is missing reads as nothing, not as an error.
public enum JSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(data: Data) throws {
        self = JSON(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    public init(text: String) throws {
        try self.init(data: Data(text.utf8))
    }

    private init(any: Any) {
        switch any {
        case let value as NSNumber:
            // A true or false comes as a number of its own kind.
            self = CFGetTypeID(value) == CFBooleanGetTypeID() ? .bool(value.boolValue) : .number(value.doubleValue)
        case var value as String:
            // The system's own strings are read and compared through it, which takes many times as long, above all for
            // what isn't plain English. So each becomes one of Swift's here, where nobody waits for it.
            value.makeContiguousUTF8()
            self = .string(String(decoding: value.utf8, as: UTF8.self))
        case let value as [Any]: self = .array(value.map(JSON.init(any:)))
        case let value as [String: Any]: self = .object(value.mapValues(JSON.init(any:)))
        default: self = .null
        }
    }

    public subscript(key: String) -> JSON {
        if case .object(let pairs) = self { return pairs[key] ?? .null }
        return .null
    }

    public subscript(index: Int) -> JSON {
        if case .array(let values) = self, values.indices.contains(index) { return values[index] }
        return .null
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The text, or nothing at all if there is none.
    public var text: String { string ?? "" }

    public var double: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var int: Int? {
        guard let double, double.isFinite, abs(double) < 9e15 else { return nil }
        return Int(double)
    }

    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var array: [JSON] {
        if case .array(let values) = self { return values }
        return []
    }

    public var object: [String: JSON] {
        if case .object(let pairs) = self { return pairs }
        return [:]
    }

    public var isNull: Bool { self == .null }

    /// A time that is told in seconds since 1970.
    /// A time, if the number can be one. A number beyond any calendar is none: counting on from it would run over.
    public var date: Date? {
        guard let double, double.isFinite, abs(double) < 9e15 else { return nil }
        return Date(timeIntervalSince1970: double)
    }

    private var any: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value): value.rounded() == value && abs(value) < 9e15 ? Int(value) as Any : value
        case .string(let value): value
        case .array(let values): values.map(\.any)
        case .object(let pairs): pairs.mapValues(\.any)
        }
    }

    /// The value as bytes. The keys are in order, so the same value always gives the same bytes.
    public var data: Data {
        (try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])) ?? Data("null".utf8)
    }

    public var written: String { String(decoding: data, as: UTF8.self) }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral, ExpressibleByStringInterpolation {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(elements, uniquingKeysWith: { $1 })) }
    public init(nilLiteral: ()) { self = .null }
}
