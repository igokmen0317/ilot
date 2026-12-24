import Darwin
import Foundation

/// État d'une session Claude Code, partagé entre le hook (qui écrit) et l'app (qui lit).
/// Ni les prompts, ni les commandes, ni les réponses n'y sont enregistrés.
struct ClaudeSession: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case idle, working, waiting, done }

    var id: String
    var project: String
    var status: Status
    var tool: String?
    /// Début de l'état courant.
    var since: Date
    var updated: Date
    /// Processus `claude`, pour oublier les sessions fermées brutalement.
    var pid: Int32?
    /// Application qui héberge le terminal, pour y revenir d'un clic.
    var hostApp: String?
    /// Journal de la session, consulté seulement pour repérer une interruption.
    var transcript: String?
}

enum ClaudeFiles {
    static var home: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory())
    }
    static var sessions: URL { home.appendingPathComponent("Library/Application Support/Ilot/claude") }
    static var settings: URL { home.appendingPathComponent(".claude/settings.json") }
}

/// Exécuté par Claude Code à chaque événement : lit le JSON sur l'entrée standard et met l'état à jour.
/// N'écrit rien sur la sortie standard et n'échoue jamais, pour ne pas perturber Claude.
enum ClaudeHook {
    static func run() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let event = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let name = event["hook_event_name"] as? String,
              let id = event["session_id"] as? String,
              !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return }

        let folder = ClaudeFiles.sessions
        let file = folder.appendingPathComponent(id + ".json")
        if name == "SessionEnd" {
            try? FileManager.default.removeItem(at: file)
            return
        }

        let previous = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ClaudeSession.self, from: $0) }
        guard let status = status(for: name, event: event, previous: previous?.status) else { return }

        let now = Date()
        let cwd = event["cwd"] as? String ?? ""
        let session = ClaudeSession(
            id: id,
            // Le dossier de départ : `cwd` peut changer en cours de session.
            project: previous?.project ?? URL(fileURLWithPath: cwd).lastPathComponent,
            status: status,
            // Après un outil, Claude réfléchit : le nom de l'outil ne vaut plus.
            tool: name == "PreToolUse" || name == "PermissionRequest" ? event["tool_name"] as? String : nil,
            since: previous?.status == status ? previous?.since ?? now : now,
            updated: now,
            pid: claudeProcess(),
            hostApp: ProcessInfo.processInfo.environment["__CFBundleIdentifier"] ?? previous?.hostApp,
            transcript: event["transcript_path"] as? String ?? previous?.transcript)

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(session).write(to: file, options: .atomic)
    }

    /// nil : l'événement ne change rien.
    static func status(for name: String, event: [String: Any],
                       previous: ClaudeSession.Status?) -> ClaudeSession.Status? {
        // Un sous-agent peut demander une autorisation, mais ne dit rien de l'état de la session.
        if event["agent_id"] is String {
            if name == "PermissionRequest" { return .waiting }
            return name == "PostToolUse" && previous == .waiting ? .working : nil
        }
        switch name {
        case "SessionStart":
            // Une compaction relance SessionStart au milieu du travail.
            return event["source"] as? String == "compact" ? nil : .idle
        case "UserPromptSubmit", "PostToolUse":
            return .working
        case "PreToolUse":
            let asks = ["AskUserQuestion", "ExitPlanMode"].contains(event["tool_name"] as? String ?? "")
            return asks ? .waiting : .working
        case "PermissionRequest":
            return .waiting
        case "Notification":
            let type = event["notification_type"] as? String
            return type == "permission_prompt" || type == "elicitation_dialog" ? .waiting : nil
        case "Stop":
            return .done
        default:
            return nil
        }
    }

    /// Remonte au-delà du shell qui lance le hook.
    private static func claudeProcess() -> Int32? {
        var pid = getppid()
        for _ in 0..<8 {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard pid > 1, sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            let name = withUnsafeBytes(of: &info.kp_proc.p_comm) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard ["sh", "bash", "zsh", "dash"].contains(name) else { return pid }
            pid = info.kp_eproc.e_ppid
        }
        return nil
    }
}

/// Ajoute ou retire les hooks d'Îlot dans ~/.claude/settings.json, sans toucher aux autres réglages.
enum ClaudeInstaller {
    static let flag = "--claude-hook"
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                         "PostToolUse", "Notification", "Stop", "SessionEnd"]

    enum Failure: LocalizedError {
        case unreadable
        var errorDescription: String? {
            "~/.claude/settings.json n'est pas un fichier JSON valide. Îlot ne l'a pas modifié."
        }
    }

    /// Le test `-x` rend le hook muet si l'app a été supprimée.
    private static var command: String {
        let path = "'" + (Bundle.main.executablePath ?? "").replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "[ -x \(path) ] && \(path) \(flag) || true"
    }

    static var isInstalled: Bool {
        guard let hooks = (try? read())?["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command }
            }
        }
    }

    static func install() throws { try update(adding: true) }

    static func uninstall() throws {
        try update(adding: false)
        try? FileManager.default.removeItem(at: ClaudeFiles.sessions)
    }

    private static func read() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: ClaudeFiles.settings.path) else { return [:] }
        let data = try Data(contentsOf: ClaudeFiles.settings)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadable }
        return root
    }

    private static func update(adding: Bool) throws {
        var root = try read()
        // Une forme inattendue ne doit pas être écrasée.
        guard root["hooks"] == nil || root["hooks"] is [String: Any] else { throw Failure.unreadable }
        var hooks = root["hooks"] as? [String: Any] ?? [:]

        for event in Set(events).union(hooks.keys) {
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else { throw Failure.unreadable }
            var groups = (hooks[event] as? [[String: Any]] ?? []).compactMap { group -> [String: Any]? in
                guard let list = group["hooks"] as? [[String: Any]] else { return group }
                let others = list.filter { !(($0["command"] as? String)?.contains(flag) ?? false) }
                if others.count == list.count { return group }
                if others.isEmpty { return nil }
                var group = group
                group["hooks"] = others
                return group
            }
            if adding, events.contains(event) {
                groups.append(["hooks": [["type": "command", "command": command, "timeout": 5]]])
            }
            hooks[event] = groups.isEmpty ? nil : groups
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks

        let files = FileManager.default
        // Suit un éventuel lien symbolique (dotfiles) au lieu de le remplacer.
        let target = ClaudeFiles.settings.resolvingSymlinksInPath()
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let backup = ClaudeFiles.settings.appendingPathExtension("avant-ilot")
        if adding, files.fileExists(atPath: target.path), !files.fileExists(atPath: backup.path) {
            try files.copyItem(at: target, to: backup)
        }
        let data = try JSONSerialization.data(withJSONObject: root,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: target, options: .atomic)
    }
}
