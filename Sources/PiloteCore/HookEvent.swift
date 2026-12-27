import Foundation

/// Valeur JSON quelconque : l'entrée d'un outil n'a pas de forme fixe.
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

/// D'où vient la session. `CLAUDE_CODE_ENTRYPOINT` n'est pas documentée pour cet usage :
/// une valeur inconnue ou absente donne « Claude Code », sans deviner.
public enum Source: String, Codable, Sendable {
    case terminal = "cli", vsCode = "claude-vscode", claudeApp = "claude-desktop", unknown = ""

    public init(entrypoint: String?) { self = Source(rawValue: entrypoint ?? "") ?? .unknown }

    public var name: String {
        switch self {
        case .terminal: return "Terminal"
        case .vsCode: return "VS Code"
        case .claudeApp: return "App Claude"
        case .unknown: return "Claude Code"
        }
    }
}

/// Un événement reçu par un hook de Claude Code. Seuls les champs utiles sont gardés :
/// ni les messages, ni les réponses, ni les résultats des outils.
public struct HookEvent: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case sessionStart = "SessionStart", sessionEnd = "SessionEnd"
        case userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse", postToolUse = "PostToolUse", postToolUseFailure = "PostToolUseFailure"
        case permissionRequest = "PermissionRequest", permissionDenied = "PermissionDenied"
        case notification = "Notification"
        case stop = "Stop", stopFailure = "StopFailure", interrupt = "Interrupt"
    }

    public var kind: Kind
    public var session: String
    public var directory: String
    public var source: Source
    public var date: Date
    public var tool: String?
    public var input: JSONValue?
    /// Présent quand l'événement vient d'un sous-agent.
    public var agent: String?
    public var reason: String?
    public var notification: String?
    /// Origine d'un `SessionStart` : `startup`, `resume`, `compact`…
    public var startedBy: String?

    /// nil : JSON illisible, événement inconnu ou sans session. L'appelant l'ignore, il ne plante pas.
    public init?(json: Data, entrypoint: String?, date: Date) {
        struct Raw: Decodable {
            var hook_event_name: String, session_id: String
            var cwd, tool_name, agent_id, reason, notification_type, source: String?
            var tool_input: JSONValue?
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: json),
              let kind = Kind(rawValue: raw.hook_event_name), !raw.session_id.isEmpty else { return nil }
        self.kind = kind
        self.date = date
        session = raw.session_id
        directory = raw.cwd ?? ""
        source = Source(entrypoint: entrypoint)
        tool = raw.tool_name
        input = raw.tool_input
        agent = raw.agent_id
        reason = raw.reason
        notification = raw.notification_type
        startedBy = kind == .sessionStart ? raw.source : nil
    }
}
