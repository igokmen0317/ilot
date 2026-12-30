import AppKit
import PiloteCore
import SQLite3

/// Lit l'état des fils dans la base locale de T3 Code, ouverte en lecture seule.
/// Titres, états, dates et identifiants seulement : jamais les messages.
enum T3Reader {
    struct Thread {
        var id: String
        var title: String
        var status: ClaudeSession.Status
        var since: Date
    }

    struct Snapshot {
        var threads: [Thread] = []
        /// Session Claude Code → fil T3 Code qui la fait tourner.
        var natives: [String: String] = [:]
    }

    enum Failure: Error {
        /// Base occupée ou absente : on réessaiera.
        case busy
        /// Tables inconnues : T3 Code a changé de format.
        case format
    }

    /// Un fil terminé reste affiché ce temps-là.
    static let memory: TimeInterval = 1800

    // Une demande `dynamic_tool_call` ou `auth_refresh` se règle sans l'utilisateur.
    private static let threads = """
        WITH runs AS (
            SELECT thread_id, status, requested_at, completed_at, json_extract(payload_json, '$.startedAt') AS started_at,
                   row_number() OVER (PARTITION BY thread_id ORDER BY
                       CASE WHEN status IN ('preparing', 'starting', 'running', 'waiting') THEN 0
                            WHEN status = 'queued' THEN 1 ELSE 2 END, ordinal DESC) AS place
            FROM orchestration_v2_projection_runs
            WHERE status IN ('preparing', 'starting', 'running', 'waiting', 'queued') OR completed_at > ?1)
        SELECT t.thread_id, t.title, r.status, coalesce(r.completed_at, r.started_at, r.requested_at),
               EXISTS (SELECT 1 FROM orchestration_v2_projection_runtime_requests q
                       WHERE q.thread_id = t.thread_id AND q.status = 'pending'
                         AND q.kind NOT IN ('dynamic_tool_call', 'auth_refresh'))
        FROM runs r JOIN orchestration_v2_projection_threads t USING (thread_id)
        WHERE r.place = 1 AND r.status <> 'rolled_back' AND t.archived_at IS NULL AND t.deleted_at IS NULL
          AND coalesce(json_extract(t.payload_json, '$.lineage.relationshipToParent'), '') <> 'subagent'
        """
    private static let natives = """
        SELECT json_extract(payload_json, '$.nativeThreadRef.nativeId'), thread_id
        FROM orchestration_v2_projection_provider_threads WHERE thread_id IS NOT NULL
        """

    static func read(_ path: String) throws -> Snapshot {
        var base: OpaquePointer?
        defer { sqlite3_close(base) }
        guard sqlite3_open_v2(path, &base, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else { throw Failure.busy }
        sqlite3_busy_timeout(base, 200)

        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var result = Snapshot()
        try query(base, threads, format.string(from: Date() - memory)) { row in
            guard let id = text(row, 0), let title = text(row, 1), let state = text(row, 2) else { return }
            let status: ClaudeSession.Status
            switch state {
            case "completed": status = .done
            case "failed": status = .failed
            case "interrupted", "cancelled": status = .idle
            default: status = sqlite3_column_int(row, 4) != 0 ? .waiting : .working
            }
            result.threads.append(Thread(id: id, title: title, status: status,
                                         since: text(row, 3).flatMap(format.date(from:)) ?? Date()))
        }
        try query(base, natives) { row in
            if let native = text(row, 0), let thread = text(row, 1) { result.natives[native] = thread }
        }
        return result
    }

    private static func query(_ base: OpaquePointer?, _ sql: String, _ value: String? = nil,
                              _ row: (OpaquePointer?) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let ready = sqlite3_prepare_v2(base, sql, -1, &statement, nil)
        guard ready == SQLITE_OK else { throw ready == SQLITE_ERROR ? Failure.format : Failure.busy }
        // SQLITE_TRANSIENT : SQLite garde sa propre copie du texte.
        if let value { sqlite3_bind_text(statement, 1, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw Failure.busy
            }
        }
    }

    private static func text(_ row: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }
}

/// Suit les fils de T3 Code, quel que soit l'agent utilisé.
@MainActor
final class T3Monitor: ObservableObject {
    static let bundle = "com.t3tools.t3code"
    private static let prefix = "t3-"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "suivreT3")
    /// Le format de la base a changé : le suivi ne marche plus avec cette version de T3 Code.
    @Published private(set) var unreadable = false
    private var snapshot = T3Reader.Snapshot()
    /// La liste a changé.
    var onUpdate: (() -> Void)?
    private var shown: [ClaudeSession] = []

    // La variable d'environnement sert aux tests, avec une fausse base.
    private let sample = ProcessInfo.processInfo.environment["ILOT_T3"]
    private lazy var path = sample ?? (ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) + "/.t3/userdata/statev2.sqlite"
    private let queue = DispatchQueue(label: "ilot.t3", qos: .utility)
    private var ticker: Timer?
    private var busy = false
    private var lastSeen: [Date?] = []

    init() { if enabled { start() } }

    var available: Bool {
        sample != nil || NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) != nil
    }

    static func owns(_ session: ClaudeSession) -> Bool { session.id.hasPrefix(prefix) }

    var sessions: [ClaudeSession] {
        snapshot.threads.compactMap { thread in
            let over = thread.status != .working && thread.status != .waiting
            guard !over || -thread.since.timeIntervalSinceNow < T3Reader.memory else { return nil }
            return ClaudeSession(id: Self.prefix + thread.id, project: thread.title, source: "T3 Code", status: thread.status,
                                 label: Self.words(thread.status), since: thread.since, hostApp: Self.bundle)
        }
    }

    private static func words(_ status: ClaudeSession.Status) -> String {
        switch status {
        case .waiting: return "attend ta réponse"
        case .working: return "travaille"
        case .failed: return "arrêté par une erreur"
        case .done: return "a fini"
        case .idle: return "au repos"
        }
    }

    /// Une session Claude lancée par T3 Code est aussi suivie par Pilote : une seule ligne, sous le titre du fil.
    func merge(_ piloted: [ClaudeSession]) -> [ClaudeSession] {
        let threads = sessions, listed = Set(threads.map(\.id))
        var rest: [ClaudeSession] = [], details: [String: ClaudeSession] = [:]
        for session in piloted {
            guard let owner = owner(of: session.id) else { rest.append(session); continue }
            guard listed.contains(owner) else {
                // Fil masqué, d'un sous-agent par exemple : il ne doit pas attendre en silence.
                if session.status == .waiting || session.status == .working { rest.append(session) }
                continue
            }
            // Plusieurs sessions pour un fil : celle qui attend, sinon la plus récente.
            if let known = details[owner], session.status != .waiting,
               known.status == .waiting || known.since > session.since { continue }
            details[owner] = session
        }
        return rest + threads.map { thread in
            // Pilote sait plus vite et en dit plus, mais ignore les tâches de fond d'un fil.
            guard let detail = details[thread.id], detail.status != .idle,
                  detail.status != .done || thread.status != .working else { return thread }
            var thread = thread
            (thread.status, thread.label, thread.since) = (detail.status, detail.label, detail.since)
            return thread
        }
    }

    /// Demande suivie par Pilote : dit qu'elle vient de T3 Code.
    func label(_ card: PilotCard) -> PilotCard {
        guard owner(of: card.session) != nil else { return card }
        var card = card
        (card.source, card.place) = ("T3 Code", "Voir T3 Code")
        return card
    }

    func label(_ entry: JournalEntry) -> JournalEntry {
        guard owner(of: entry.session) != nil else { return entry }
        var entry = entry
        (entry.source, entry.link) = ("T3 Code", .app)
        return entry
    }

    /// Fil qui fait tourner cette session Claude Code.
    func owner(of session: String) -> String? { snapshot.natives[session].map { Self.prefix + $0 } }

    func toggle() {
        enabled.toggle()
        UserDefaults.standard.set(enabled, forKey: "suivreT3")
        if enabled {
            start()
        } else {
            ticker?.invalidate()
            ticker = nil
            clear()
            announce()
        }
    }

    private func announce() {
        let now = sessions
        guard now != shown else { return }
        shown = now
        onUpdate?()
    }

    private func start() {
        let ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
        tick()
    }

    private func clear() {
        snapshot = .init()
        lastSeen = []
        if unreadable { unreadable = false }
    }

    private func tick() {
        // Un fil fini depuis longtemps quitte la liste sans que la base change.
        defer { announce() }
        // App fermée : un état « en cours » resté dans la base ne vaut plus rien.
        guard sample != nil || !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).isEmpty
        else { return clear() }
        guard !busy else { return }
        // Rien d'écrit depuis la dernière lecture : on n'ouvre pas la base.
        let seen = [path, path + "-wal"].map {
            (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
        }
        guard seen != lastSeen else { return }
        busy = true
        queue.async { [path, weak self] in
            let result = Result { try T3Reader.read(path) }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(result, seen) } }
        }
    }

    private func receive(_ result: Result<T3Reader.Snapshot, Error>, _ seen: [Date?]) {
        busy = false
        guard enabled else { return }
        var broken = false
        switch result {
        case .success(let new):
            snapshot = new
            lastSeen = seen
        case .failure(T3Reader.Failure.format):
            snapshot = .init()
            lastSeen = seen
            broken = true
        case .failure:
            return
        }
        if unreadable != broken { unreadable = broken }
        announce()
    }
}
