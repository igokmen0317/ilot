import Foundation

/// Ce que le journal garde d'une demande : jamais le contenu d'un fichier, et les secrets reconnus sont masqués.
public struct JournalText: Equatable, Sendable {
    public var level: RiskLevel
    /// Ce qu'elle devait faire, en une phrase.
    public var summary: String
    /// Début de la commande. nil pour un fichier : la phrase le nomme déjà.
    public var command: String?

    static let kept = 600

    /// Assez long sur un gros texte : à préparer hors du fil principal.
    public init(_ request: Request, _ review: Review) {
        level = review.level
        let command = request.tool == "Bash" ? request.input["command"]?.string : nil
        let masked = Secrets.mask([review.summary, command ?? ""])
        summary = masked[0]
        if command != nil {
            let text = Review.visible(masked[1])
            self.command = text.count > Self.kept ? text.prefix(Self.kept) + "…" : text
        }
    }

    public init(level: RiskLevel, summary: String, command: String?) {
        (self.level, self.summary, self.command) = (level, summary, command)
    }
}

public struct JournalEntry: Equatable, Identifiable, Sendable {
    public enum Verdict: Sendable { case accepted, refused, unknown }

    public var id: Request.ID
    public var session: String
    public var project: String
    public var source: String
    public var tool: String
    public var since: Date
    public var link: SessionLink
    public var host: String?
    /// nil : pas encore analysée.
    public var text: JournalText?
    /// Réponse envoyée depuis l'îlot.
    public var answer: Answer?
    /// nil : aucun événement n'a encore dit comment elle finit.
    public var outcome: ClosedRequest.Outcome?
    public var closed: Date?

    public init(_ request: Request, project: String, source: String, link: SessionLink, host: String?) {
        (id, session, tool, since) = (request.id, request.session, request.tool, request.since)
        (self.project, self.source, self.link, self.host) = (project, source, link, host)
    }

    public var isSettled: Bool { answer != nil || outcome != nil }

    /// Ce qu'on sait vraiment : une réponse envoyée n'est « appliquée » que si un événement le montre.
    public var result: (verdict: Verdict, label: String) {
        switch (outcome, answer) {
        case (.ran, .allow): return (.accepted, "Accepté")
        // Refusé ici, mais lancé quand même : l'accord donné là-bas est arrivé le premier.
        case (.ran, _): return (.accepted, "Accepté dans Claude")
        case (.refusedElsewhere, .deny): return (.refused, "Refusé")
        case (.refusedElsewhere, _): return (.refused, "Refusé dans Claude")
        case (_, .allow): return (.unknown, "Accord envoyé")
        case (_, .deny): return (.refused, "Refus envoyé")
        case (.interrupted, nil): return (.unknown, "Interrompu")
        case (.sessionClosed, nil): return (.unknown, "Session fermée")
        case (.answeredElsewhere, nil): return (.unknown, "Répondu ailleurs")
        case (nil, nil): return (.unknown, "En attente")
        }
    }
}

/// Dernières demandes d'autorisation, en mémoire seulement.
public struct Journal: Equatable, Sendable {
    public static let limit = 100
    /// La plus ancienne d'abord, avec celles qui attendent encore.
    private var all: [JournalEntry] = []

    public init() {}

    /// Demandes réglées, la plus récente d'abord.
    public var entries: [JournalEntry] { all.reversed().filter(\.isSettled) }

    public mutating func open(_ entry: JournalEntry) {
        all.append(entry)
        if all.count > Self.limit { all.removeFirst(all.count - Self.limit) }
    }

    /// L'analyse peut arriver après la fin de la demande.
    public mutating func describe(_ id: Request.ID, _ text: JournalText) { update(id) { $0.text = text } }
    public mutating func answered(_ id: Request.ID, _ answer: Answer) { update(id) { $0.answer = answer } }
    public mutating func close(_ closed: [ClosedRequest]) {
        for c in closed { update(c.request.id) { ($0.outcome, $0.closed) = (c.outcome, c.date) } }
    }

    /// Oublie ce qui est réglé.
    public mutating func clear() { all.removeAll(where: \.isSettled) }

    private mutating func update(_ id: Request.ID, _ change: (inout JournalEntry) -> Void) {
        if let i = all.lastIndex(where: { $0.id == id }) { change(&all[i]) }
    }
}
