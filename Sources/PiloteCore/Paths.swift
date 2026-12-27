import Foundation

/// Situe un chemin par rapport au projet, sans l'ouvrir : seuls les liens symboliques sont lus.
struct PathResolver {
    enum Place { case project, outside, unknown }

    let project: String

    init(project: String) { self.project = Self.resolve(project, from: "/") }

    /// Suit les liens et les `..` dans l'ordre, comme le système. La fin du chemin peut ne pas exister.
    static func resolve(_ path: String, from directory: String) -> String {
        var pending = path.split(separator: "/").map(String.init)[...]
        var done: [String] = path.hasPrefix("/") ? [] : resolve(directory, from: "/").split(separator: "/").map(String.init)
        var links = 0
        while let part = pending.popFirst() {
            if part == "." { continue }
            if part == ".." { _ = done.popLast(); continue }
            let here = "/" + (done + [part]).joined(separator: "/")
            if links < 40, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: here) {
                links += 1
                if target.hasPrefix("/") { done = [] }
                pending = (target.split(separator: "/").map(String.init) + pending)[...]
            } else {
                done.append(part)
            }
        }
        return "/" + done.joined(separator: "/")
    }

    /// `directory` nil : on ne sait plus dans quel dossier on est.
    func place(_ path: String, from directory: String?) -> Place {
        guard path.hasPrefix("/") || directory != nil else { return .unknown }
        guard project != "/" else { return .unknown }
        let full = Self.resolve(path, from: directory ?? "/")
        return full == project || full.hasPrefix(project + "/") ? .project : .outside
    }

    // MARK: Fichiers sensibles

    private static let folders: Set = [".ssh", ".aws", ".gnupg", ".kube", "keychains", "gcloud"]
    private static let names: Set = [".envrc", ".netrc", ".npmrc", ".pypirc", ".git-credentials", ".pgpass", ".htpasswd",
                                     "credentials", "credentials.json", "secrets.json", "secrets.yml", "secrets.yaml",
                                     "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519"]
    private static let extensions: Set = ["pem", "key", "p12", "pfx", "p8", "keystore", "jks", "kdbx", "mobileprovision"]
    private static let examples = [".example", ".sample", ".template", ".dist", ".exemple"]

    /// Peut contenir une clé ou un mot de passe, d'après son nom. macOS ne distingue pas les majuscules.
    static func isSensitive(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        if parts.contains(where: folders.contains) || names.contains(name) { return true }
        if name == ".env" || name.hasPrefix(".env.") { return !examples.contains { name.hasSuffix($0) } }
        if name.hasSuffix(".env") { return true }
        return parts.count > 0 && extensions.contains((name as NSString).pathExtension)
    }

    /// Ces fichiers font exécuter du code plus tard : hooks de Git, réglages de Claude ou de VS Code.
    static func runsCodeLater(_ path: String) -> Bool {
        let p = "/" + path.lowercased()
        return p.contains("/.git/") || p.hasSuffix("/.git") || p.contains("/.claude/") || p.contains("/.vscode/")
    }
}
