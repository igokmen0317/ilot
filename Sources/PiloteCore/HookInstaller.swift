import Darwin
import Foundation

/// Ajoute ou retire les hooks de Pilote dans `~/.claude/settings.json`.
/// Rien n'est écrit sans un `Plan`, que l'app montre d'abord.
public struct HookInstaller: Sendable {
    public enum Status: Equatable, Sendable { case absent, outdated, installed, unreadable }

    public enum Failure: LocalizedError {
        case unreadable, changed
        public var errorDescription: String? {
            switch self {
            case .unreadable: return "~/.claude/settings.json n'a pas la forme attendue. Il n'a pas été modifié."
            case .changed: return "~/.claude/settings.json a changé entre-temps. Il n'a pas été modifié : recommence."
            }
        }
    }

    public struct Plan: Sendable {
        /// nil : le fichier n'existe pas.
        public var before: Data?
        /// nil : le fichier, créé par Pilote et redevenu vide, sera supprimé.
        public var after: Data?
        public var added: Int, removed: Int

        public var isEmpty: Bool { before == after }

        /// Lignes ajoutées (`+`), retirées (`-`) et gardées, pour relire avant d'écrire.
        public var diff: String {
            func lines(_ d: Data?) -> [String] {
                d.map { String(decoding: $0, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init) } ?? []
            }
            let old = lines(before), new = lines(after)
            var gone = Set<Int>(), come = Set<Int>()
            for change in new.difference(from: old) {
                switch change {
                case .remove(let i, _, _): gone.insert(i)
                case .insert(let i, _, _): come.insert(i)
                }
            }
            var result: [String] = [], i = 0, k = 0
            while i < old.count || k < new.count {
                if gone.contains(i) { result.append("- " + old[i]); i += 1 }
                else if come.contains(k) { result.append("+ " + new[k]); k += 1 }
                else { result.append("  " + old[i]); i += 1; k += 1 }
            }
            return result.joined(separator: "\n")
        }
    }

    public static let events = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                                "PermissionRequest", "PermissionDenied", "Notification", "Stop", "StopFailure", "Interrupt"]
    /// Temps laissé pour répondre depuis l'îlot, en secondes. Ensuite, la demande reste ouverte dans Claude.
    public static let patience = 3600
    static func timeout(_ event: String) -> Int { event == "PermissionRequest" ? patience : 5 }

    public let settings: URL
    let command: String

    public init(home: String, hook: String) {
        settings = URL(fileURLWithPath: home + "/.claude/settings.json")
        let path = "'" + hook.replacingOccurrences(of: "'", with: "'\\''") + "'"
        // Muet si l'app a été supprimée. `exec` : un signal de Claude arrive au bon processus.
        command = "[ -x \(path) ] || exit 0; exec \(path)"
    }

    /// Hook de Pilote, ou de l'ancien suivi d'Îlot qu'il remplace.
    private static func isOurs(_ command: String) -> Bool {
        command.hasPrefix("[ -x '") && (command.hasSuffix("/pilote-hook'") || command.contains("/Ilot' --claude-hook"))
    }

    public var status: Status {
        guard let root = try? read() else { return .unreadable }
        guard let hooks = root["hooks"]?.members else { return .absent }
        var found = 0, exact = Set<String>()
        for event in hooks {
            for group in event.value.items ?? [] {
                for hook in group["hooks"]?.items ?? [] where Self.isOurs(hook["command"]?.string ?? "") {
                    found += 1
                    if let name = OrderedJSON.decode(event.key), group == entry(name) { exact.insert(name) }
                }
            }
        }
        if found == 0 { return .absent }
        return found == Self.events.count && exact == Set(Self.events) ? .installed : .outdated
    }

    private func entry(_ event: String) -> OrderedJSON {
        var hook = OrderedJSON.object([]), group = OrderedJSON.object([])
        hook["type"] = .text("command")
        hook["command"] = .text(command)
        hook["timeout"] = .raw(String(Self.timeout(event)))
        group["hooks"] = .array([hook])
        return group
    }

    public func plan(adding: Bool) throws -> Plan {
        let before = try content()
        var root = try before.map(parse) ?? .object([])
        guard root["hooks"] == nil || root["hooks"]?.members != nil else { throw Failure.unreadable }
        var removed = 0
        var events = root["hooks"]?.members ?? []
        for i in events.indices.reversed() {
            guard let groups = events[i].value.items else { throw Failure.unreadable }
            let kept = groups.compactMap { group -> OrderedJSON? in
                guard let list = group["hooks"]?.items else { return group }
                let others = list.filter { !Self.isOurs($0["command"]?.string ?? "") }
                if others.count == list.count { return group }
                removed += list.count - others.count
                var group = group
                group["hooks"] = .array(others)
                return others.isEmpty ? nil : group
            }
            guard kept.count != groups.count || kept != groups else { continue }
            if kept.isEmpty, !adding { events.remove(at: i) } else { events[i].value = .array(kept) }
        }
        var hooks = OrderedJSON.object(events)
        if adding {
            for event in Self.events { hooks[event] = .array((hooks[event]?.items ?? []) + [entry(event)]) }
        }
        if adding || removed > 0 { root["hooks"] = hooks.members?.isEmpty == true ? nil : hooks }

        var after = before
        if adding || removed > 0 {
            after = write(root, like: before)
            if !adding { after = original(of: root) ?? (root.members?.isEmpty == true && backups.isEmpty ? nil : after) }
        }
        return Plan(before: before, after: after, added: adding ? Self.events.count : 0, removed: removed)
    }

    /// Écrit le plan montré. Renvoie la copie datée de l'original.
    @discardableResult
    public func apply(_ plan: Plan, date: Date = Date()) throws -> URL? {
        guard try content() == plan.before else { throw Failure.changed }
        guard !plan.isEmpty else { return nil }
        let files = FileManager.default
        // Suit un éventuel lien symbolique (dotfiles) au lieu de le remplacer.
        let target = settings.resolvingSymlinksInPath()
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        var backup: URL?
        if plan.before != nil {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd-HHmmss"
            let base = settings.path + Self.suffix + format.string(from: date)
            var path = base, n = 2
            while files.fileExists(atPath: path) { path = "\(base)-\(n)"; n += 1 }
            backup = URL(fileURLWithPath: path)
            try files.copyItem(at: target, to: backup!)
        }
        guard let after = plan.after else { try files.removeItem(at: target); return backup }

        // Fichier complet à côté, puis échange : jamais de réglages à moitié écrits.
        let mode = (try? files.attributesOfItem(atPath: target.path))?[.posixPermissions] ?? 0o600
        let draft = target.deletingLastPathComponent().appendingPathComponent(".settings.json.pilote-\(getpid())")
        defer { try? files.removeItem(at: draft) }
        guard files.createFile(atPath: draft.path, contents: after, attributes: [.posixPermissions: mode]),
              rename(draft.path, target.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return backup
    }

    // MARK: Fichier

    private static let suffix = ".avant-pilote-"

    /// Copies datées, la plus récente d'abord.
    private var backups: [URL] {
        let folder = settings.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(settings.lastPathComponent + Self.suffix) }.sorted(by: >).map(folder.appendingPathComponent)
    }

    /// Une copie qui dit la même chose que `root` : on la rend telle quelle, à l'octet près.
    private func original(of root: OrderedJSON) -> Data? {
        for url in backups {
            guard let data = try? Data(contentsOf: url), let saved = try? parse(data) else { continue }
            if Self.withoutEmptyHooks(saved) == Self.withoutEmptyHooks(root) { return data }
        }
        return nil
    }

    private static func withoutEmptyHooks(_ root: OrderedJSON) -> OrderedJSON {
        var root = root
        guard let hooks = root["hooks"]?.members else { return root }
        let kept = hooks.filter { $0.value.items?.isEmpty != true }
        root["hooks"] = kept.isEmpty ? nil : .object(kept)
        return root
    }

    private func content() throws -> Data? {
        FileManager.default.fileExists(atPath: settings.path) ? try Data(contentsOf: settings) : nil
    }

    private func read() throws -> OrderedJSON { try content().map(parse) ?? .object([]) }

    private func parse(_ data: Data) throws -> OrderedJSON {
        guard let root = try? OrderedJSON(data), root.members != nil else { throw Failure.unreadable }
        return root
    }

    /// Reprend la présentation du fichier d'origine si elle est régulière.
    private func write(_ root: OrderedJSON, like before: Data?) -> Data {
        let text = before.map { String(decoding: $0, as: UTF8.self) } ?? "\n"
        let end = text.hasSuffix("\n") ? "\n" : ""
        let old = before.flatMap { try? parse($0) }
        let indent = ["  ", "    ", "\t"].first { old?.write(indent: $0) == text.trimmingCharacters(in: .newlines) } ?? "  "
        return Data((root.write(indent: indent) + end).utf8)
    }
}
