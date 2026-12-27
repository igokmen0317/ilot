import Foundation

/// JSON qui garde l'ordre des clés et l'écriture exacte des valeurs.
/// `JSONSerialization` mélangerait les réglages de la personne en les réécrivant.
indirect enum OrderedJSON: Equatable {
    /// Texte, nombre, `true`, `false` ou `null`, tel qu'écrit.
    case raw(String)
    case array([OrderedJSON])
    case object([Member])

    struct Member: Equatable {
        /// Avec ses guillemets.
        var key: String
        var value: OrderedJSON
    }

    struct Failure: Error {}

    init(_ data: Data) throws {
        // La validité est vérifiée par le système ; il ne reste ici qu'à découper.
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { throw Failure() }
        var reader = Reader(bytes: Array(data))
        self = try reader.value()
    }

    static func text(_ s: String) -> OrderedJSON {
        let data = try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return .raw(String(decoding: data ?? Data("\"\"".utf8), as: UTF8.self))
    }

    static func decode(_ raw: String) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)) as? String
    }

    var string: String? { if case .raw(let r) = self { return Self.decode(r) } else { return nil } }
    var items: [OrderedJSON]? { if case .array(let a) = self { return a } else { return nil } }
    var members: [Member]? { if case .object(let o) = self { return o } else { return nil } }

    subscript(key: String) -> OrderedJSON? {
        get { members?.last { Self.decode($0.key) == key }?.value }
        set {
            guard case .object(var list) = self else { return }
            if let i = list.lastIndex(where: { Self.decode($0.key) == key }) {
                if let newValue { list[i].value = newValue } else { list.remove(at: i) }
            } else if let newValue, case .raw(let k) = Self.text(key) { list.append(Member(key: k, value: newValue)) }
            self = .object(list)
        }
    }

    /// Même présentation que Claude Code : une clé par ligne.
    func write(indent: String, level: Int = 0) -> String {
        let inner = "\n" + String(repeating: indent, count: level + 1), end = "\n" + String(repeating: indent, count: level)
        switch self {
        case .raw(let r): return r
        case .array(let a):
            return a.isEmpty ? "[]" : "[" + a.map { inner + $0.write(indent: indent, level: level + 1) }.joined(separator: ",") + end + "]"
        case .object(let o):
            return o.isEmpty ? "{}" : "{" + o.map { inner + $0.key + ": " + $0.value.write(indent: indent, level: level + 1) }.joined(separator: ",") + end + "}"
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var i = 0

        mutating func skip() { while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 } }

        mutating func take(_ c: Character) throws {
            skip()
            guard i < bytes.count, bytes[i] == c.asciiValue else { throw Failure() }
            i += 1
        }

        mutating func next(is c: Character) -> Bool { skip(); return i < bytes.count && bytes[i] == c.asciiValue }

        mutating func raw() throws -> String {
            skip()
            let start = i
            if next(is: "\"") {
                i += 1
                while i < bytes.count, bytes[i] != UInt8(ascii: "\"") { i += bytes[i] == UInt8(ascii: "\\") ? 2 : 1 }
                i += 1
            } else {
                while i < bytes.count, !",]} \t\n\r".utf8.contains(bytes[i]) { i += 1 }
            }
            guard i > start, i <= bytes.count else { throw Failure() }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        mutating func value() throws -> OrderedJSON {
            if next(is: "[") {
                i += 1
                var list: [OrderedJSON] = []
                while !next(is: "]") {
                    if !list.isEmpty { try take(",") }
                    list.append(try value())
                }
                i += 1
                return .array(list)
            }
            if next(is: "{") {
                i += 1
                var list: [Member] = []
                while !next(is: "}") {
                    if !list.isEmpty { try take(",") }
                    let key = try raw()
                    try take(":")
                    list.append(Member(key: key, value: try value()))
                }
                i += 1
                return .object(list)
            }
            return .raw(try raw())
        }
    }
}
