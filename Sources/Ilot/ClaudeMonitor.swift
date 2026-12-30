import AppKit
import Combine
import PiloteCore

@MainActor
final class ClaudeMonitor: ObservableObject {
    @Published var sessions: [ClaudeSession] = []
    /// Demandes de Claude Code.
    @Published private(set) var cards: [PilotCard] = []
    /// Demandes réglées, la plus récente d'abord.
    @Published private(set) var journal: [JournalEntry] = []
    /// Le journal remplace la liste des sessions.
    @Published var showsJournal = false
    /// Demande douteuse que la personne veut revoir.
    @Published var reopened: PilotCard.ID?
    /// Demandes de l'app Claude (conversation), lues à l'écran.
    @Published var requests: [ClaudeRequest] = []
    @Published private(set) var status = PilotMonitor.installer.status
    let app = ClaudeAppMonitor()
    let t3 = T3Monitor()
    private let pilot = PilotMonitor()
    private var relays: [AnyCancellable] = []
    var onChange: ((ClaudeSession) -> Void)?
    var onRequest: (() -> Void)?
    /// La demande à montrer maintenant.
    var card: PilotCard? { cards.first { !$0.doubtful } ?? cards.first { $0.id == reopened } }
    private var isDemo = false

    var installed: Bool { status == .installed }
    /// Pourquoi Pilote ne peut pas suivre Claude Code.
    var problem: String? { pilot.problem }
    var waiting: [ClaudeSession] { sessions.filter { $0.status == .waiting } }
    var working: [ClaudeSession] { sessions.filter { $0.status == .working } }
    /// D'où vient la session qui attend, pour l'îlot replié.
    var waitingName: String { waiting.first.map(T3Monitor.owns) == true ? "T3 Code" : "Claude" }

    init() {
        relays = [app.objectWillChange, t3.objectWillChange].map { change in
            change.sink { [weak self] _ in self?.objectWillChange.send() }
        }
        t3.onUpdate = { [weak self] in self?.refresh() }
        app.onUpdate = { [weak self] in self?.refresh() }
        app.isCode = { [weak self] address in
            // Sans hooks, lire l'écran reste le seul moyen de suivre l'onglet Code.
            guard let self, self.status == .installed || self.status == .outdated else { return false }
            return ClaudePage.isCode(address, hooked: self.pilot.isCodeActive)
        }
        pilot.onChange = { [weak self] in self?.refresh() }
        pilot.onRequest = { [weak self] in self?.onRequest?() }
        if !CommandLine.arguments.contains("--demo") { follow() }
    }

    /// N'écoute que si des hooks sont posés.
    private func follow() {
        switch status {
        case .installed, .outdated: pilot.start()
        case .absent: pilot.stop()
        // Fichier peut-être en cours d'écriture : on garde ce qu'on sait.
        case .unreadable: break
        }
    }

    func retry() { pilot.start() }

    private func refresh() {
        guard !isDemo else { return }
        let current = pilot.cards.map(t3.label)
        if current != cards { cards = current }
        let past = pilot.journal.entries.map(t3.label)
        if past != journal { journal = past }
        if past.isEmpty, showsJournal { showsJournal = false }
        var found = t3.merge(pilot.sessions)
        if let session = app.session { found.append(session) }
        let order: [ClaudeSession.Status] = [.waiting, .working, .failed, .done, .idle]
        found.sort {
            let (a, b) = (order.firstIndex(of: $0.status)!, order.firstIndex(of: $1.status)!)
            if a != b { return a < b }
            // La demande la plus ancienne d'abord ; sinon, le changement le plus récent.
            return $0.status == .waiting ? $0.since < $1.since : $0.since > $1.since
        }
        // Une session Claude Code ouverte dans l'app Claude est déjà suivie par son hook.
        let asked = pilot.state.requests.isEmpty ? app.request.map { [$0] } ?? [] : []
        if asked != requests { requests = asked }
        guard found != sessions else { return objectWillChange.send() }
        let before = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.status) })
        sessions = found
        for session in found {
            // Une session tout juste découverte n'est pas une nouveauté.
            if let old = before[session.id], old != session.status { onChange?(session) }
        }
    }

    func answer(_ card: PilotCard, _ answer: Answer) -> Bool { pilot.answer(card.id, answer) }

    /// Répondre là-bas : aucune décision envoyée, et la conversation passe devant.
    func leave(_ card: PilotCard) {
        pilot.leave(card.id)
        if let session = live(card.session) { reveal(session) }
    }

    /// Session encore affichée, ou fil T3 Code qui la fait tourner.
    private func live(_ id: String) -> ClaudeSession? {
        sessions.first { $0.id == id || $0.id == t3.owner(of: id) }
    }

    func reveal(_ entry: JournalEntry) {
        if let session = live(entry.session) { return reveal(session) }
        reveal(entry.link, host: t3.owner(of: entry.session) == nil ? entry.host : T3Monitor.bundle)
    }

    func clearJournal() { isDemo ? journal = [] : pilot.clearJournal() }

    func answer(_ request: ClaudeRequest, allow: Bool) {
        requests.removeAll { $0.id == request.id }
        if !isDemo { app.answer(allow: allow) }
    }

    /// Le réglage a pu changer en dehors d'Îlot.
    func refreshInstalled() {
        guard !isDemo else { return }
        let now = PilotMonitor.installer.status
        if now != status {
            status = now
            follow()
        }
    }

    /// Montre les changements, puis n'écrit qu'avec l'accord de la personne.
    func toggle() {
        let installer = PilotMonitor.installer
        do {
            let adding = installer.status != .installed
            let plan = try installer.plan(adding: adding)
            if plan.isEmpty || confirm(plan, adding: adding) {
                try installer.apply(plan)
                PilotMonitor.removeOldFiles()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
        status = installer.status
        follow()
    }

    private func confirm(_ plan: HookInstaller.Plan, adding: Bool) -> Bool {
        let alert = NSAlert()
        alert.messageText = adding ? "Suivre Claude Code ?" : "Ne plus suivre Claude Code ?"
        alert.informativeText = "Voici ce qui change dans ~/.claude/settings.json : \(plan.summary) "
            + "Tes autres réglages restent identiques. Une copie datée est gardée à côté."
        alert.addButton(withTitle: adding ? "Écrire ces changements" : "Retirer les hooks")
        alert.addButton(withTitle: "Annuler")

        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 260))
        text.isEditable = false
        text.isHorizontallyResizable = true
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = plan.diff
        text.setAccessibilityLabel("Changements, ligne par ligne")
        let scroll = NSScrollView(frame: text.frame)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        alert.accessoryView = scroll

        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func reveal(_ session: ClaudeSession) { reveal(session.link, host: session.hostApp) }

    private func reveal(_ link: SessionLink, host: String?) {
        if let test = Rehearsal.shared { return test.say("ouvre \(link)") }
        SessionOpener.open(link, host: host)
    }

    /// Fausse demande, pour les captures.
    func loadDemoRequest(_ command: String) {
        let request = PiloteCore.Request(id: 1, session: "site-vitrine", tool: "Bash", input: .object(["command": .string(command)]),
                                         directory: "/tmp/site-vitrine", since: Date())
        cards = [PilotCard(id: 1, project: "site-vitrine", source: "VS Code", place: "Voir VS Code", tool: "Bash", since: Date() - 12,
                           review: Review(request, project: "/tmp/site-vitrine"), canAnswer: true, doubtful: false, session: "site-vitrine")]
    }

    func loadDemo() {
        isDemo = true
        status = .installed
        let now = Date()
        func demo(_ project: String, _ source: String, _ status: ClaudeSession.Status, _ label: String, _ ago: Double) -> ClaudeSession {
            ClaudeSession(id: project, project: project, source: source, status: status, label: label, since: now - ago)
        }
        sessions = [demo("site-vitrine", "VS Code", .waiting, "demande ton accord · Bash", 12),
                    demo("mon-app", "Terminal", .working, "travaille · Edit", 95),
                    demo("api", "App Claude", .failed, "arrêté par une erreur", 180),
                    demo("scripts", "Terminal", .done, "a fini", 240)]
    }
}

extension HookInstaller.Plan {
    var summary: String {
        var parts: [String] = []
        if removed > 0 { parts.append("\(removed) hook\(removed > 1 ? "s" : "") d'Îlot retiré\(removed > 1 ? "s" : "")") }
        if added > 0 { parts.append("\(added) hooks ajoutés") }
        return (parts.isEmpty ? "rien" : parts.joined(separator: ", ")) + "."
    }
}
