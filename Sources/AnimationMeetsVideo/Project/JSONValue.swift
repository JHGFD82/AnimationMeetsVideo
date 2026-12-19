import Foundation

/// A part of a file kept as it was read, without being understood, and
/// written back the same: a missing effect (see docs/effect-packages.md,
/// "Missing effects").
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    /// The value `data` holds as JSON, for data that can be large: the
    /// decoder tries each kind of value in turn, and an error for each kind
    /// a number isn't took 16 MB of them 15 s (code-review-notes.md, F125).
    init(parsing data: Data) throws {
        self = try Self(parsed: JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    private init(parsed value: Any) throws {
        switch value {
        case let number as NSNumber:
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        case let string as String: self = .string(string)
        case let array as [Any]: self = .array(try array.map(Self.init(parsed:)))
        case let object as [String: Any]: self = .object(try object.mapValues(Self.init(parsed:)))
        case is NSNull: self = .null
        default: throw CocoaError(.fileReadCorruptFile)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// The value at `key` of an object.
    subscript(key: String) -> JSONValue? {
        get {
            guard case .object(let object) = self else { return nil }
            return object[key]
        }
        set {
            guard case .object(var object) = self else { return }
            object[key] = newValue
            self = .object(object)
        }
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
