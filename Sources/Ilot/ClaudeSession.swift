import Foundation
import PiloteCore

/// Session telle qu'affichée dans l'îlot, qu'elle vienne de Claude Code ou de l'app Claude.
struct ClaudeSession: Equatable, Identifiable {
    enum Status: String { case waiting, working, failed, done, idle }

    var id: String
    var project: String
    /// Terminal, VS Code, App Claude, ou « Claude Code » si c'est incertain.
    var source: String
    var status: Status
    /// Ce qu'elle fait ou attend, en quelques mots.
    var label: String
    /// Début de l'état courant.
    var since: Date
    /// Application qui héberge la session, pour y revenir d'un clic.
    var hostApp: String?
    /// Chemin vers cette conversation précise.
    var link = SessionLink.app
}

/// Demande de Claude Code à laquelle on peut répondre dans l'îlot.
struct PilotCard: Equatable, Identifiable {
    var id: Request.ID
    var project: String
    var source: String
    /// Libellé du bouton qui mène à la conversation.
    var place: String
    var tool: String
    var since: Date
    /// nil : analyse en cours. On ne peut pas encore accepter.
    var review: Review?
    /// Faux si le hook n'attend plus : la réponse se donne dans Claude.
    var canAnswer: Bool
    /// Claude est passé à autre chose : elle est peut-être déjà réglée.
    var doubtful: Bool
    var session: String
}

/// Autorisation demandée dans l'app Claude (conversation), lue à l'écran.
struct ClaudeRequest: Equatable, Identifiable {
    var id: String
    var session: String
    var project: String
    var detail: String
    var created: Date
    /// Faux quand il faut répondre dans Claude, faute d'avoir pu lire la demande.
    var answerable = true
}
