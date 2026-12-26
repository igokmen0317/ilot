import AppKit
import Combine

@MainActor
final class ClaudeMonitor: ObservableObject {
    @Published var sessions: [ClaudeSession] = []
    @Published var requests: [ClaudeRequest] = []
    @Published private(set) var installed = false
    let app = ClaudeAppMonitor()
    private var relay: AnyCancellable?
    var onChange: ((ClaudeSession) -> Void)?
    private var poller: Timer?
    private var isDemo = false
    private var answered: Set<String> = []
    private var checked: [String: (at: Date, stopped: Bool)] = [:]

    var waiting: [ClaudeSession] { sessions.filter { $0.status == .waiting } }
    var working: [ClaudeSession] { sessions.filter { $0.status == .working } }

    init() {
        ClaudeInstaller.upgrade()
        installed = ClaudeInstaller.isInstalled
        announce()
        relay = app.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        let poller = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(poller, forMode: .common)
        self.poller = poller
    }

    private func poll() {
        guard !isDemo else { return }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: ClaudeFiles.sessions, includingPropertiesForKeys: nil)) ?? []
        var found: [ClaudeSession] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  var session = try? JSONDecoder().decode(ClaudeSession.self, from: data) else { continue }
            let age = -session.updated.timeIntervalSinceNow
            let closed = session.pid.map { kill($0, 0) != 0 && errno == ESRCH } ?? (age > 3600)
            if closed {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            if session.status == .working || session.status == .waiting, stopped(session) { session.status = .idle }
            found.append(session)
        }
        if let session = app.session { found.append(session) }
        readRequests(for: found)
        let order: [ClaudeSession.Status] = [.waiting, .working, .done, .idle]
        found.sort {
            let (a, b) = (order.firstIndex(of: $0.status)!, order.firstIndex(of: $1.status)!)
            return a != b ? a < b : $0.since > $1.since
        }
        guard found != sessions else { return }
        let before = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.status) })
        sessions = found
        for session in found {
            // Une session inconnue au lancement d'Îlot n'est pas une nouveauté.
            if let old = before[session.id], old != session.status { onChange?(session) }
        }
    }

    /// Signale aux hooks que l'îlot est là pour répondre.
    private func announce() {
        ClaudeFiles.makeFolder(ClaudeFiles.sessions)
        try? "\(getpid())".write(to: ClaudeFiles.app, atomically: true, encoding: .utf8)
    }

    private func readRequests(for sessions: [ClaudeSession]) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: ClaudeFiles.requests, includingPropertiesForKeys: nil)) ?? []
        let waiting = Set(sessions.filter { $0.status == .waiting }.map(\.id))
        var found: [ClaudeRequest] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let request = try? JSONDecoder().decode(ClaudeRequest.self, from: data) else { continue }
            if let pid = request.pid, kill(pid, 0) != 0, errno == ESRCH {
                try? FileManager.default.removeItem(at: file)
            } else if waiting.contains(request.session), !answered.contains(request.id) {
                found.append(request)
            }
        }
        // Une session Claude Code ouverte dans l'app Claude est déjà suivie par son hook.
        if found.isEmpty, let request = app.request { found.append(request) }
        found.sort { $0.created < $1.created }
        if found != requests { requests = found }
    }

    func answer(_ request: ClaudeRequest, allow: Bool) {
        requests.removeAll { $0.id == request.id }
        guard !isDemo else { return }
        if request.session == ClaudeAppMonitor.sessionID {
            app.answer(allow: allow)
        } else {
            answered.insert(request.id)
            try? (allow ? "oui" : "non").write(to: ClaudeFiles.answer(request.id), atomically: true, encoding: .utf8)
        }
    }

    /// Une interruption ou un refus n'émet aucun événement de hook : on la cherche dans le journal.
    private func stopped(_ session: ClaudeSession) -> Bool {
        var lastSign = session.updated
        if let path = session.transcript,
           let changed = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date {
            if changed > session.updated {
                if checked[session.id]?.at != changed {
                    checked[session.id] = (changed, Self.interrupted(path, after: session.updated))
                }
                if checked[session.id]?.stopped == true { return true }
            }
            lastSign = max(lastSign, changed)
        }
        // Échap avant le premier mot ne laisse aucune trace : délai de secours, plus long pendant un outil.
        guard session.status == .working else { return false }
        return -lastSign.timeIntervalSinceNow > (session.tool == nil ? 180 : 900)
    }

    private static func interrupted(_ path: String, after date: Date) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? file.close() }
        let end = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: end > 65_536 ? end - 65_536 : 0)
        let text = String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return text.split(separator: "\n").contains { line in
            guard line.contains("[Request interrupted by user"),
                  let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  entry["type"] as? String == "user", entry["isSidechain"] as? Bool != true,
                  let stamp = (entry["timestamp"] as? String).flatMap(format.date(from:)), stamp > date,
                  let parts = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]]
            else { return false }
            return parts.contains { ($0["text"] as? String)?.hasPrefix("[Request interrupted by user") == true }
        }
    }

    /// Le réglage a pu changer en dehors d'Îlot.
    func refreshInstalled() {
        guard !isDemo else { return }
        let now = ClaudeInstaller.isInstalled
        if now != installed { installed = now }
    }

    func toggle() {
        do {
            // On relit le fichier : il a pu changer depuis le lancement.
            if ClaudeInstaller.isInstalled { try ClaudeInstaller.uninstall() } else { try ClaudeInstaller.install() }
            announce()
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
        installed = ClaudeInstaller.isInstalled
    }

    func reveal(_ session: ClaudeSession) {
        guard let id = session.hostApp,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func loadDemo() {
        isDemo = true
        installed = true
        let now = Date()
        func demo(_ id: String, _ status: ClaudeSession.Status, _ tool: String?, _ ago: Double) -> ClaudeSession {
            ClaudeSession(id: id, project: id, status: status, tool: tool, since: now - ago, updated: now)
        }
        requests = [ClaudeRequest(id: "1", session: "site-vitrine", project: "site-vitrine", tool: "Bash",
                                  detail: "npm run build && rsync -a dist/ serveur:/var/www/", created: now)]
        sessions = [demo("site-vitrine", .waiting, "Bash", 12), demo("mon-app", .working, "Edit", 95),
                    demo("scripts", .done, nil, 240)]
    }
}
