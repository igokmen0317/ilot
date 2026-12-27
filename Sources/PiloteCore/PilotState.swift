import Foundation

/// Demande de Claude, tant que personne n'y a répondu.
public struct Request: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case permission
        /// Question à choix ou plan : signalés, mais la réponse se donne dans Claude.
        case question, plan
    }

    public var id: Int
    public var session: String
    public var agent: String?
    public var tool: String
    public var input: JSONValue
    /// Dossier où la commande sera lancée.
    public var directory: String
    public var since: Date
    /// La session a continué après cette demande : elle est peut-être déjà réglée.
    /// Claude ne prévient ni d'un accord donné là-bas, ni d'un refus avec commentaire.
    public var doubtful = false
    /// Réponse envoyée depuis l'îlot. Ce n'est pas la preuve qu'elle a été appliquée.
    public var answer: Answer?

    public init(id: Int, session: String, agent: String? = nil, tool: String, input: JSONValue, directory: String, since: Date) {
        (self.id, self.session, self.agent, self.tool) = (id, session, agent, tool)
        (self.input, self.directory, self.since) = (input, directory, since)
    }

    /// Attend encore quelqu'un, d'après ce qu'on sait.
    public var isOpen: Bool { answer == nil && !doubtful }

    public var kind: Kind {
        switch tool {
        case "AskUserQuestion": return .question
        case "ExitPlanMode": return .plan
        default: return .permission
        }
    }
}

/// Demande retirée, avec ce qu'on sait vraiment de sa fin.
public struct ClosedRequest: Equatable, Sendable {
    public enum Outcome: String, Sendable {
        /// L'outil a été exécuté : quelqu'un a accepté.
        case ran
        case refusedElsewhere
        /// La session est passée à autre chose, sans dire quelle réponse a été donnée.
        case answeredElsewhere
        case interrupted
        case sessionClosed
    }

    public var request: Request
    public var outcome: Outcome
    public var date: Date
    /// Approximatif quand la réponse a été donnée ailleurs : Claude prévient avec retard.
    public var waited: TimeInterval { date.timeIntervalSince(request.since) }
}

public struct Session: Equatable, Identifiable, Sendable {
    public enum Activity: Equatable, Sendable { case idle, working, waiting, done, failed }

    public var id: String
    public var source: Source
    /// Dossier de départ : `cwd` peut changer en cours de session.
    public var directory: String
    public var activity: Activity
    /// Outil en cours.
    public var tool: String?
    /// Début de l'activité actuelle.
    public var since: Date
    /// Faux tant que rien d'autre que son ouverture n'a été vu.
    public var used = false

    public var project: String { URL(fileURLWithPath: directory).lastPathComponent }
}

/// État de toutes les sessions. Ne lit ni l'heure ni le disque : tout vient des événements.
public struct PilotState: Equatable, Sendable {
    public private(set) var sessions: [String: Session] = [:]
    /// La plus ancienne d'abord.
    public private(set) var requests: [Request] = []
    private var lastID = 0

    public init() {}

    public func isWaiting(_ session: Session) -> Bool {
        session.activity == .waiting || requests.contains { $0.session == session.id && $0.isOpen }
    }
    public var waitingCount: Int { sessions.values.filter(isWaiting).count }
    public var workingCount: Int { sessions.values.filter { $0.activity == .working && !isWaiting($0) }.count }

    /// Applique un événement et renvoie les demandes qu'il termine.
    @discardableResult
    public mutating func receive(_ e: HookEvent) -> [ClosedRequest] {
        if e.kind == .sessionEnd {
            sessions[e.session] = nil
            return close(e, as: .sessionClosed) { _ in true }
        }
        updateSession(e)

        switch e.kind {
        case .permissionRequest:
            // Déjà douteuse, et Claude en pose une autre : l'ancienne est réglée.
            let closed = close(e, as: .answeredElsewhere) { $0.agent == e.agent && $0.doubtful }
            lastID += 1
            requests.append(Request(id: lastID, session: e.session, agent: e.agent, tool: e.tool ?? "?",
                                    input: e.input ?? .null, directory: e.directory, since: e.date))
            return closed
        case .preToolUse:
            // Peut-être un second outil lancé en parallèle : un doute, pas une preuve.
            for i in requests.indices where requests[i].session == e.session && requests[i].agent == e.agent {
                requests[i].doubtful = true
            }
            return []
        case .postToolUse, .postToolUseFailure:
            // `PermissionRequest` n'a pas de `tool_use_id` : on compare l'outil et son contenu.
            guard let id = requests.first(where: { isSame($0, e) })?.id else { return [] }
            return close(e, as: .ran) { $0.id == id }
        case .permissionDenied:
            guard let id = requests.first(where: { isSame($0, e) })?.id else { return [] }
            return close(e, as: .refusedElsewhere) { $0.id == id }
        case .interrupt:
            return close(e, as: e.reason == "permission_denied" ? .refusedElsewhere : .interrupted) { _ in true }
        case .stop, .stopFailure, .userPromptSubmit:
            // La fin d'un sous-agent ne dit rien des demandes des autres.
            return close(e, as: .answeredElsewhere) { e.agent == nil || $0.agent == e.agent }
        case .sessionStart, .sessionEnd, .notification:
            return []
        }
    }

    /// Session disparue sans prévenir : terminal fermé, processus tué.
    @discardableResult
    public mutating func end(_ session: String, at date: Date) -> [ClosedRequest] {
        sessions[session] = nil
        return close(session, as: .sessionClosed, at: date) { _ in true }
    }

    /// Une réponse est partie vers Claude. La demande n'est close qu'à l'événement suivant.
    public mutating func answered(_ request: Request.ID, _ answer: Answer) {
        guard let i = requests.firstIndex(where: { $0.id == request }) else { return }
        requests[i].answer = answer
    }

    /// La commande vient d'être lancée : quelqu'un a accepté, sans attendre qu'elle finisse.
    @discardableResult
    public mutating func started(_ request: Request.ID, at date: Date) -> ClosedRequest? {
        guard let session = requests.first(where: { $0.id == request })?.session else { return nil }
        return close(session, as: .ran, at: date) { $0.id == request }.first
    }

    private func isSame(_ r: Request, _ e: HookEvent) -> Bool {
        guard r.session == e.session, r.agent == e.agent, r.tool == e.tool else { return false }
        // La réponse est ajoutée à l'entrée d'une question ou d'un plan : le contenu ne correspond plus.
        return r.kind != .permission || r.input == e.input ?? .null
    }

    private mutating func close(_ e: HookEvent, as outcome: ClosedRequest.Outcome,
                                where matches: (Request) -> Bool) -> [ClosedRequest] {
        close(e.session, as: outcome, at: e.date, where: matches)
    }

    private mutating func close(_ session: String, as outcome: ClosedRequest.Outcome, at date: Date,
                                where matches: (Request) -> Bool) -> [ClosedRequest] {
        let closed = requests.filter { $0.session == session && matches($0) }
        requests.removeAll { r in closed.contains { $0.id == r.id } }
        return closed.map { ClosedRequest(request: $0, outcome: outcome, date: date) }
    }

    private mutating func updateSession(_ e: HookEvent) {
        var s = sessions[e.session] ?? Session(id: e.session, source: e.source, directory: e.directory,
                                               activity: .idle, tool: nil, since: e.date)
        if s.source == .unknown { s.source = e.source }
        if e.kind != .sessionStart { s.used = true }
        if let activity = activity(after: e) {
            if s.activity != activity { s.since = e.date }
            s.activity = activity
            // Après un outil, Claude réfléchit : le nom de l'outil ne vaut plus.
            s.tool = e.kind == .preToolUse || e.kind == .permissionRequest ? e.tool : nil
        }
        sessions[e.session] = s
    }

    /// nil : l'événement ne change pas l'activité.
    private func activity(after e: HookEvent) -> Session.Activity? {
        // Un sous-agent ne dit rien de l'état de la session.
        guard e.agent == nil else { return nil }
        switch e.kind {
        // Une compaction relance SessionStart au milieu du travail.
        case .sessionStart: return e.startedBy == "compact" ? nil : .idle
        case .userPromptSubmit, .preToolUse, .postToolUse, .postToolUseFailure, .permissionRequest, .permissionDenied:
            return .working
        // Les demandes d'autorisation arrivent déjà par `PermissionRequest`.
        case .notification: return e.notification == "elicitation_dialog" ? .waiting : nil
        case .stop: return .done
        case .stopFailure: return .failed
        case .interrupt: return .idle
        case .sessionEnd: return nil
        }
    }
}
