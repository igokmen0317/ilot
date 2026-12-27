import Foundation

/// Réponse donnée dans l'îlot.
public enum Answer: String, Equatable, Sendable {
    case allow, deny

    /// Ce que Claude Code attend sur la sortie standard du hook.
    public var decision: Data {
        var decision = ["behavior": rawValue]
        if self == .deny { decision["message"] = "Refusé par l'utilisateur depuis Îlot." }
        let output = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision] as [String: Any]]
        return (try? JSONSerialization.data(withJSONObject: output, options: .sortedKeys)) ?? Data()
    }
}

/// Ce que `pilote-hook` envoie à l'app : l'événement et le processus d'où il vient.
public struct HookMessage: Sendable {
    public var event: HookEvent
    /// Processus `claude`, pour oublier une session fermée brutalement.
    public var process: Int32?
    /// App qui héberge la session, pour y revenir.
    public var host: String?
    /// Identifiant de la conversation dans l'app Claude, pour l'ouvrir directement.
    public var hostSession: String?
    /// Le hook attend une réponse à cette demande.
    public var waits: Bool

    /// Au-delà, le contenu de l'outil n'est pas transmis : l'événement compte plus que son détail.
    static let largestInput = 1_000_000
    public static let largest = 4_000_000

    /// Réduit le JSON de Claude aux champs utiles : ni message, ni réponse, ni résultat d'outil.
    public static func encode(hook json: Data, entrypoint: String?, host: String?, hostSession: String? = nil,
                              process: Int32?, date: Date) -> Data? {
        guard let raw = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let name = raw["hook_event_name"] as? String, HookEvent.Kind(rawValue: name) != nil else { return nil }
        var event: [String: Any] = [:]
        for key in ["hook_event_name", "session_id", "cwd", "tool_name", "agent_id", "reason", "notification_type", "source"] {
            if let value = raw[key] as? String { event[key] = value }
        }
        // Le contenu sert à rapprocher une demande de son exécution, à rien d'autre.
        if name.hasPrefix("Permission") || name.hasPrefix("PostToolUse"), let input = raw["tool_input"],
           let size = try? JSONSerialization.data(withJSONObject: input, options: .fragmentsAllowed).count, size <= largestInput {
            event["tool_input"] = input
        }
        var message: [String: Any] = ["v": 1, "date": date.timeIntervalSince1970, "event": event]
        message["entrypoint"] = entrypoint
        message["host"] = host
        message["hostSession"] = hostSession
        // On ne propose pas d'accepter ce qu'on n'a pas pu lire. Questions et plans se règlent dans Claude.
        if name == "PermissionRequest", event["tool_input"] != nil, let tool = event["tool_name"] as? String,
           !["AskUserQuestion", "ExitPlanMode"].contains(tool) { message["waits"] = true }
        message["process"] = process.map { Int($0) }
        // Une ligne : la fin de ligne marque la fin du message, la prise reste ouverte pour la réponse.
        return (try? JSONSerialization.data(withJSONObject: message)).map { $0 + Data("\n".utf8) }
    }

    public init?(data: Data) {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any], raw["v"] as? Int == 1,
              let date = raw["date"] as? Double,
              let content = raw["event"] as? [String: Any], let json = try? JSONSerialization.data(withJSONObject: content),
              let event = HookEvent(json: json, entrypoint: raw["entrypoint"] as? String, date: Date(timeIntervalSince1970: date))
        else { return nil }
        self.event = event
        process = (raw["process"] as? Int).flatMap { $0 > 1 ? Int32(exactly: $0) : nil }
        host = raw["host"] as? String
        hostSession = raw["hostSession"] as? String
        waits = raw["waits"] as? Bool ?? false
    }
}
