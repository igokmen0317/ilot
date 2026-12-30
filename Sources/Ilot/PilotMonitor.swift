import Foundation
import PiloteCore

/// Reçoit les événements de `pilote-hook` et tient l'état des sessions. Aucun minuteur :
/// tout part d'un message reçu, ou de macOS qui signale la fin d'un processus.
/// Rien n'est écrit sur le disque.
@MainActor
final class PilotMonitor {
    private(set) var state = PilotState()
    /// Demandes réglées, en mémoire seulement.
    private(set) var journal = Journal()
    private(set) var problem: String?
    var onChange: (() -> Void)?

    /// Une demande vient d'arriver.
    var onRequest: (() -> Void)?

    private struct Origin { var process: Int32?, host: String?, hostSession: String? }
    private var hooks: [Request.ID: PendingHook] = [:]
    private var reviews: [Request.ID: Review] = [:]
    /// Demandes que la personne a choisi de régler dans Claude.
    private var left: Set<Request.ID> = []
    private var origins: [String: Origin] = [:]
    private var exits: [Int32: DispatchSourceProcess] = [:]
    private var launches: [Request.ID: DispatchSourceProcess] = [:]
    private var server: SocketServer?
    /// Sans interface, personne ne peut répondre : le hook n'attend pas.
    private var holds = true
    private let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()

    static var installer: HookInstaller {
        let program = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        return HookInstaller(home: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory(),
                             hook: program.deletingLastPathComponent().appendingPathComponent("pilote-hook").path)
    }

    /// États de session écrits sur le disque par les versions d'Îlot d'avant Pilote.
    static func removeOldFiles() {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        try? FileManager.default.removeItem(atPath: home + "/Library/Application Support/Ilot/claude")
    }

    /// Sans interface, pour les tests : une ligne à chaque changement.
    static func runAlone() -> Never {
        let monitor = PilotMonitor()
        monitor.holds = false
        var last = "?"
        monitor.onChange = {
            let lines = monitor.sessions.sorted { $0.id < $1.id }.map { "\($0.id) | \($0.project) | \($0.source) | \($0.status.rawValue) | \($0.label)" }
            let text = monitor.problem ?? (lines.isEmpty ? "aucune session" : lines.joined(separator: " ; "))
            if text != last { print(text) }
            last = text
        }
        monitor.start()
        withExtendedLifetime(monitor) { RunLoop.main.run() }
        exit(0)
    }

    func start() {
        guard server == nil else { return }
        problem = nil
        do {
            server = try SocketServer(path: LocalSocket.path(home: home)) { [weak self] data, hook in
                guard let message = HookMessage(data: data) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(message, hook) } }
            }
        } catch {
            problem = error.localizedDescription
        }
        onChange?()
    }

    func stop() {
        server?.stop()
        server = nil
        state = PilotState()
        journal = Journal()
        origins = [:]
        (Array(exits.values) + Array(launches.values)).forEach { $0.cancel() }
        exits = [:]
        launches = [:]
        hooks = [:]
        reviews = [:]
        left = []
        problem = nil
        onChange?()
    }

    var sessions: [ClaudeSession] {
        // L'app Claude démarre Claude Code dès qu'on ouvre une ancienne conversation, sans rien lui demander.
        state.sessions.values.filter { $0.used || $0.source != .claudeApp }.map { s in
            let request = state.requests.first { $0.session == s.id && $0.isOpen }
            let sent = state.requests.last { $0.session == s.id && $0.answer != nil && !$0.doubtful }?.answer
            var status: ClaudeSession.Status, label: String
            switch s.activity {
            case .idle: (status, label) = (.idle, "au repos")
            case .working: (status, label) = (.working, s.tool.map { "travaille · \($0)" } ?? "réfléchit")
            case .waiting: (status, label) = (.waiting, "attend ta réponse")
            case .done: (status, label) = (.done, "a fini")
            case .failed: (status, label) = (.failed, "arrêté par une erreur")
            }
            if let request {
                status = .waiting
                switch request.kind {
                case .permission: label = "demande ton accord · \(request.tool)"
                case .question: label = "te pose une question"
                case .plan: label = "propose un plan"
                }
            } else if let sent, s.activity == .working {
                label = sent == .allow ? "accord envoyé" : "refus envoyé"
            }
            return ClaudeSession(id: s.id, project: s.project.isEmpty ? "Sans dossier" : s.project, source: s.source.name,
                                 status: status, label: label, since: request?.since ?? s.since, hostApp: origins[s.id]?.host, link: link(s))
        }
    }

    /// Une session de l'onglet Code de l'app Claude est en cours.
    var isCodeActive: Bool {
        state.sessions.values.contains { $0.source == .claudeApp && ($0.activity == .working || state.isWaiting($0)) }
    }

    private func link(_ s: Session) -> SessionLink {
        let origin = origins[s.id]
        return SessionLink(source: s.source, session: s.id, directory: s.directory, host: origin?.host,
                           hostSession: origin?.hostSession, terminal: origin?.process.flatMap(Processes.terminal))
    }

    /// Demandes à montrer : la plus ancienne d'abord, les douteuses à la fin.
    var cards: [PilotCard] {
        let open = state.requests.filter { $0.kind == .permission && $0.answer == nil && !left.contains($0.id) }
        return (open.filter { !$0.doubtful } + open.filter(\.doubtful)).map { r in
            let s = state.sessions[r.session], source = s?.source ?? .unknown
            let place = switch source {
            case .terminal: "Voir le terminal"
            case .vsCode: "Voir VS Code"
            case .claudeApp: "Voir l'app Claude"
            case .unknown: "Voir Claude"
            }
            return PilotCard(id: r.id, project: s?.project ?? "", source: source.name, place: place, tool: r.tool, since: r.since,
                             review: reviews[r.id], canAnswer: hooks[r.id] != nil, doubtful: r.doubtful, session: r.session)
        }
    }

    /// Transmet la réponse d'une personne. Faux si le hook n'attend plus : rien n'a été envoyé.
    func answer(_ id: Request.ID, _ answer: Answer) -> Bool {
        guard let hook = hooks.removeValue(forKey: id), reviews[id] != nil || answer == .deny else { return false }
        let sent = hook.send(answer)
        if sent {
            state.answered(id, answer)
            journal.answered(id, answer)
        }
        onChange?()
        return sent
    }

    func clearJournal() {
        journal.clear()
        onChange?()
    }

    /// Laisse la demande à Claude, sans décision.
    func leave(_ id: Request.ID) {
        left.insert(id)
        hooks.removeValue(forKey: id)?.close()
        onChange?()
    }

    private func hold(_ hook: PendingHook, for id: Request.ID) {
        hooks[id] = hook
        hook.hold { [weak self] in
            MainActor.assumeIsolated {
                self?.hooks[id] = nil
                self?.onChange?()
            }
        }
    }

    /// Lit le disque à part, pour ne pas figer l'îlot.
    private func review(_ request: Request) {
        let project = state.sessions[request.session]?.directory ?? request.directory
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let review = Review(request, project: project), text = JournalText(request, review)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Demande déjà réglée : le journal attend quand même son texte.
                    self.journal.describe(request.id, text)
                    if self.state.requests.contains(where: { $0.id == request.id }) { self.reviews[request.id] = review }
                    self.onChange?()
                }
            }
        }
    }

    private func receive(_ message: HookMessage, _ hook: PendingHook) {
        guard server != nil else { return }
        let e = message.event
        // Message arrivé après la mort de Claude : la session n'existe plus.
        if let pid = message.process, !Processes.isAlive(pid) {
            journal.close(state.end(e.session, at: Date()))
        } else {
            journal.close(state.receive(e))
            origins[e.session] = Origin(process: message.process ?? origins[e.session]?.process,
                                        host: message.host ?? origins[e.session]?.host,
                                        hostSession: message.hostSession ?? origins[e.session]?.hostSession)
            if let pid = message.process { watchExit(pid) }
            if e.kind == .permissionRequest, let request = state.requests.last {
                if message.waits, holds { hold(hook, for: request.id) }
                if request.kind == .permission {
                    if let s = state.sessions[e.session] {
                        journal.open(JournalEntry(request, project: s.project, source: s.source.name, link: link(s), host: origins[s.id]?.host))
                    }
                    review(request)
                }
                DispatchQueue.main.async { [weak self] in self?.onRequest?() }
            }
            if e.kind == .permissionRequest, e.tool == "Bash", let pid = message.process,
               let command = e.input?["command"]?.string, let id = state.requests.last?.id {
                watchLaunch(of: command, request: id, under: pid)
            }
        }
        clean()
        onChange?()
    }

    /// Oublie ce qui ne sert plus.
    private func clean() {
        origins = origins.filter { state.sessions[$0.key] != nil }
        let open = Set(state.requests.map(\.id)), used = Set(origins.values.compactMap(\.process))
        // Demande réglée ailleurs : son hook n'a plus rien à attendre.
        for (id, hook) in hooks where !open.contains(id) { hook.close(); hooks[id] = nil }
        reviews = reviews.filter { open.contains($0.key) }
        left.formIntersection(open)
        for (id, source) in launches where !open.contains(id) { source.cancel(); launches[id] = nil }
        for (pid, source) in exits where !used.contains(pid) { source.cancel(); exits[pid] = nil }
    }

    /// Terminal fermé ou Claude tué : aucun hook ne le dit.
    private func watchExit(_ pid: Int32) {
        guard exits[pid] == nil else { return }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                for (id, origin) in self.origins where origin.process == pid { self.journal.close(self.state.end(id, at: Date())) }
                self.clean()
                self.onChange?()
            }
        }
        exits[pid] = source
        source.resume()
    }

    /// Un accord donné dans Claude n'envoie rien avant la fin de la commande.
    /// macOS prévient quand Claude lance un processus : on regarde si c'est celui-là.
    private func watchLaunch(of command: String, request: Request.ID, under pid: Int32) {
        guard let since = state.requests.first(where: { $0.id == request })?.since else { return }
        let check: @MainActor () -> Void = { [weak self] in
            guard let self, self.launches[request] != nil,
                  Processes.isRunning(command, under: pid, since: since) else { return }
            if let closed = self.state.started(request, at: Date()) { self.journal.close([closed]) }
            self.clean()
            self.onChange?()
        }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .fork, queue: .main)
        source.setEventHandler {
            // Le nouveau processus met un instant à prendre son vrai nom.
            for delay in [0.05, 0.4] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { check() } }
            }
        }
        launches[request] = source
        source.resume()
        // Accepté pendant que le message arrivait.
        check()
    }
}
