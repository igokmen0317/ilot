import Foundation

/// Ce qu'une suppression emporterait : nombre, taille, et ce que Git peut rendre.
public struct DeletionReport: Equatable, Sendable {
    public enum Recovery: Equatable, Sendable {
        case all, none
        /// Nombre de fichiers que Git ne peut pas restaurer.
        case partial(lost: Int)
        case unknown
    }

    public var files: Int
    public var bytes: Int64
    /// Faux : cible inconnue ou délai dépassé. Les nombres sont alors un minimum.
    public var isComplete: Bool
    public var recovery: Recovery

    /// Parcourt les fichiers sans les ouvrir ni lancer Git, pendant `budget` secondes au plus.
    public static func measure(_ deletion: Deletion, budget: TimeInterval = 0.3) -> DeletionReport {
        let deadline = DispatchTime.now() + budget
        var files = 0, bytes: Int64 = 0, lost = 0, complete = deletion.isComplete, known = true
        var repositories: [String: GitIndex?] = [:]
        var seen: Set<String> = []

        func repository(for folder: String) -> GitIndex? {
            if let r = repositories[folder] { return r }
            var r: GitIndex?
            if FileManager.default.fileExists(atPath: folder + "/.git") { r = GitIndex(root: folder) ?? .unreadable(root: folder) }
            else if folder != "/" { r = repository(for: (folder as NSString).deletingLastPathComponent) }
            repositories[folder] = r
            return r
        }

        func add(_ path: String, _ s: stat, deletesRepositoryAt target: String) {
            guard seen.insert(path).inserted else { return }
            files += 1
            bytes += Int64(s.st_size)
            guard let git = repository(for: (path as NSString).deletingLastPathComponent) else { lost += 1; return }
            // Supprimer aussi `.git` : plus rien à restaurer.
            if git.root == target || git.root.hasPrefix(target + "/") || path.contains("/.git/") { lost += 1; return }
            guard git.isReadable else { known = false; return }
            if !git.isCommittedLike(path, s) { lost += 1 }
        }

        outer: for pattern in deletion.patterns {
            var g = glob_t()
            defer { globfree(&g) }
            guard glob(pattern, GLOB_NOSORT, nil, &g) == 0 else { continue }
            for k in 0..<Int(g.gl_pathc) {
                guard let c = g.gl_pathv[k] else { continue }
                // Seul le dossier parent est résolu : supprimer un lien ne touche pas sa cible.
                let raw = String(cString: c) as NSString
                let last = raw.lastPathComponent
                let target = last == ".." || last == "." ? PathResolver.resolve(raw as String, from: "/")
                    : (PathResolver.resolve(raw.deletingLastPathComponent, from: "/") as NSString).appendingPathComponent(last)
                var root = [strdup(target), nil]
                defer { free(root[0]) }
                guard let walk = fts_open(&root, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { complete = false; continue }
                defer { fts_close(walk) }
                while let e = fts_read(walk) {
                    if DispatchTime.now() > deadline { complete = false; break outer }
                    switch Int32(e.pointee.fts_info) {
                    case FTS_D, FTS_DP: break
                    case FTS_DNR, FTS_ERR, FTS_NS: complete = false
                    default: add(String(cString: e.pointee.fts_path), e.pointee.fts_statp.pointee, deletesRepositoryAt: target)
                    }
                }
            }
        }
        let recovery: Recovery = !complete || !known ? .unknown : lost == 0 ? .all : lost == files ? .none : .partial(lost: lost)
        return DeletionReport(files: files, bytes: bytes, isComplete: complete, recovery: recovery)
    }

    /// Phrase prête à afficher.
    public var summary: String {
        guard isComplete else { return files == 0 ? "Taille inconnue" : "Au moins \(files) fichier\(files > 1 ? "s" : ""), taille inconnue" }
        guard files > 0 else { return "Aucun fichier trouvé" }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let git: String
        switch recovery {
        case .all: git = "Git peut tout restaurer"
        case .none: git = "Git ne peut rien restaurer"
        case .partial(let lost): git = "Git ne peut pas en restaurer \(lost)"
        case .unknown: git = "restauration par Git inconnue"
        }
        return "\(files) fichier\(files > 1 ? "s" : ""), \(size), \(git)"
    }
}

/// Lit `.git/index` directement : lancer `git` pourrait exécuter un programme choisi par le dépôt.
struct GitIndex {
    private struct Entry { var size: UInt32, seconds: UInt32, nanoseconds: UInt32 }

    let root: String
    let isReadable: Bool
    private var entries: [String: Entry] = [:]

    static func unreadable(root: String) -> GitIndex { GitIndex(root: root, isReadable: false) }

    private init(root: String, isReadable: Bool) {
        self.root = root
        self.isReadable = isReadable
    }

    /// Contenu enregistré par Git et inchangé depuis, d'après la taille et la date.
    func isCommittedLike(_ path: String, _ s: stat) -> Bool {
        guard path.hasPrefix(root + "/"), let e = entries[String(path.dropFirst(root.count + 1))] else { return false }
        return e.size == UInt32(truncatingIfNeeded: s.st_size) && e.seconds == UInt32(truncatingIfNeeded: s.st_mtimespec.tv_sec)
            && (e.nanoseconds == 0 || e.nanoseconds == UInt32(truncatingIfNeeded: s.st_mtimespec.tv_nsec))
    }

    init?(root: String) {
        self.init(root: root, isReadable: true)
        var folder = root + "/.git"
        // Dans un « worktree » ou un sous-module, `.git` est un fichier qui donne le vrai dossier.
        if let text = try? String(contentsOfFile: folder, encoding: .utf8), text.hasPrefix("gitdir: ") {
            folder = PathResolver.resolve(text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines), from: root)
        }
        // Dépôt neuf : aucun fichier suivi.
        guard FileManager.default.fileExists(atPath: folder + "/index") else { return }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: folder + "/index"), options: .mappedIfSafe) else { return nil }
        let ok = data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
            func number(_ at: Int) -> UInt32 { b.loadUnaligned(fromByteOffset: at, as: UInt32.self).bigEndian }
            guard b.count >= 12, number(0) == 0x4449_5243, (2...3).contains(number(4)) else { return false }
            var at = 12
            for _ in 0..<number(8) {
                guard at + 62 < b.count else { return false }
                let flags = UInt16(b[at + 60]) << 8 | UInt16(b[at + 61])
                let start = at + (flags & 0x4000 != 0 ? 64 : 62)
                guard start < b.count, let end = b[start...].firstIndex(of: 0) else { return false }
                // Étape non nulle : fichier en conflit, on ne promet rien.
                if flags & 0x3000 == 0 {
                    entries[String(decoding: b[start..<end], as: UTF8.self)] = Entry(size: number(at + 36), seconds: number(at + 8), nanoseconds: number(at + 12))
                }
                at += (end - at + 8) / 8 * 8
            }
            return true
        }
        guard ok else { return nil }
    }
}
