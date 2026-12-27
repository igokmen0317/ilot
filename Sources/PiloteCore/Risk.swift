import Foundation

public enum RiskLevel: Int, Comparable, Codable, Sendable {
    case reading, toCheck, risky

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var name: String {
        switch self {
        case .reading: return "Lecture"
        case .toCheck: return "À vérifier"
        case .risky: return "Risqué"
        }
    }
}

public struct Risk: Equatable, Sendable {
    public var level: RiskLevel
    /// Ce que la demande va faire, en une phrase.
    public var summary: String
    /// Pourquoi ce niveau. Vide pour une simple lecture.
    public var reasons: [String]
    /// Fichiers supprimés, à mesurer à part : ce calcul lit le disque.
    public var deletion: Deletion?
}

public struct Deletion: Equatable, Sendable {
    /// Motifs absolus pour `glob`. Vide si une cible ne peut pas être connue à l'avance.
    public var patterns: [String]
    public var isComplete: Bool
}

/// Niveau de risque par règles écrites, sans IA et sans rien exécuter.
/// Ce qui n'est pas reconnu est « à vérifier », jamais « lecture ».
public struct RiskAnalyzer {
    private let paths: PathResolver
    private let projectPath: String

    /// `project` : dossier de départ de la session.
    public init(project: String) {
        paths = PathResolver(project: project)
        projectPath = project
    }

    public func assess(_ r: Request) -> Risk { assess(tool: r.tool, input: r.input, directory: r.directory) }

    public func assess(tool: String, input: JSONValue, directory: String) -> Risk {
        switch tool {
        case "Bash":
            guard let command = input["command"]?.string else { return unreadable }
            var risk = assess(command: command, directory: directory)
            if input["dangerouslyDisableSandbox"] == .bool(true) {
                risk.level = max(risk.level, .toCheck)
                risk.reasons.append("Demande à sortir du bac à sable")
            }
            return risk
        case "Read", "Glob", "Grep", "LS", "NotebookRead":
            let path = input["file_path"]?.string ?? input["notebook_path"]?.string ?? input["path"]?.string ?? directory
            var f = Finding(.reading, tool == "Read" ? "Lit \(short(path))" : "Cherche dans \(short(path))")
            check(path, writes: false, directory, &f)
            if tool == "Glob", let pattern = input["pattern"]?.string, pattern.hasPrefix("/") || pattern.contains("..") {
                f.raise(.toCheck, "Cherche peut-être hors du projet")
            }
            return f.risk
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            guard let path = input["file_path"]?.string ?? input["notebook_path"]?.string else { return unreadable }
            let verb = tool == "Write" ? "Écrit" : "Modifie"
            var f = Finding(.toCheck, "\(verb) \(short(path))", "\(verb) un fichier")
            check(path, writes: true, directory, &f)
            return f.risk
        case "WebFetch":
            return Risk(level: .toCheck, summary: "Lit la page \(input["url"]?.string ?? "demandée")", reasons: ["Envoie une requête sur Internet"])
        case "WebSearch":
            return Risk(level: .toCheck, summary: "Cherche « \(input["query"]?.string ?? "?") » sur Internet",
                        reasons: ["Envoie une requête sur Internet"])
        case "AskUserQuestion":
            return Risk(level: .toCheck, summary: "Claude te pose une question", reasons: ["Réponds dans Claude"])
        case "ExitPlanMode":
            return Risk(level: .toCheck, summary: "Claude te propose un plan", reasons: ["Réponds dans Claude"])
        default:
            return Risk(level: .toCheck, summary: "Utilise l'outil \(tool)", reasons: ["Outil que Pilote ne connaît pas"])
        }
    }

    private var unreadable: Risk {
        Risk(level: .toCheck, summary: "Demande que Pilote n'arrive pas à lire", reasons: ["Demande illisible"])
    }

    // MARK: Commandes

    public func assess(command: String, directory: String) -> Risk {
        guard let commands = try? ShellParser.parse(command) else {
            var f = Finding(.toCheck, "Commande que Pilote n'arrive pas à lire en entier", "Syntaxe trop complexe pour être analysée")
            scan(command, &f)
            return f.risk
        }
        var all = findings(commands, directory: directory)
        // `X="rm x"; eval $X` : ce qui sera lancé est ailleurs dans le texte.
        if let k = all.firstIndex(where: \.runsUnknown) { scan(command + " ", &all[k]) }
        guard let worst = all.max(by: { $0.level < $1.level }) else {
            return Risk(level: .toCheck, summary: "Commande vide", reasons: ["Commande vide"])
        }
        var risk = all.first { $0.level == worst.level }!.risk
        risk.reasons = []
        for f in all.sorted(by: { $0.level > $1.level }) {
            for r in f.reasons where !risk.reasons.contains(r) { risk.reasons.append(r) }
        }
        let others = all.count - 1
        if others > 0 { risk.summary += others == 1 ? ", et une autre action" : ", et \(others) autres actions" }
        let deletions = all.compactMap(\.deletion)
        risk.deletion = deletions.isEmpty ? nil : Deletion(patterns: deletions.flatMap(\.patterns),
                                                           isComplete: deletions.allSatisfy(\.isComplete))
        return risk
    }

    struct Finding {
        var level: RiskLevel
        var summary: String
        var reasons: [String] = []
        var deletion: Deletion?
        /// Lance un texte dont la valeur n'est connue qu'à l'exécution.
        var runsUnknown = false

        init(_ level: RiskLevel, _ summary: String, _ reason: String? = nil) {
            self.level = level
            self.summary = summary
            if let reason { reasons = [reason] }
        }

        mutating func raise(_ to: RiskLevel, _ reason: String) {
            // Une raison plus grave passe devant.
            if !reasons.contains(reason) { reasons.insert(reason, at: to > level ? 0 : reasons.count) }
            level = max(level, to)
        }

        var risk: Risk { Risk(level: level, summary: summary, reasons: reasons, deletion: deletion) }
    }

    /// Un constat par commande, y compris celles cachées dans `$(…)` ou `sh -c`.
    private func findings(_ commands: [ShellCommand], directory: String?) -> [Finding] {
        var result: [Finding] = []
        // Un dossier par niveau de parenthèses : `(cd x)` ne change pas la suite.
        var folders: [String?] = [directory]
        for c in commands {
            while folders.count > c.depth + 1 { folders.removeLast() }
            while folders.count < c.depth + 1 { folders.append(folders.last!) }
            let here = folders[c.depth]
            result += findings(c.nested, directory: here)

            var context = Context(directory: here)
            var f = classify(c.words, c, &context)
            if c.definesFunction { f = Finding(.toCheck, "Définit la fonction \(c.words[0].text)", "Peut remplacer une commande connue") }
            for r in c.redirects {
                if r.writes, ["/dev/null", "/dev/stdout", "/dev/stderr"].contains(r.target.text) { continue }
                if r.writes {
                    if f.level == .reading { f.summary = "Écrit dans \(short(r.target.text))" }
                    let path = r.target.text
                    let exists = !r.target.isDynamic && here.map { FileManager.default.fileExists(atPath: path.hasPrefix("/") ? path : $0 + "/" + path) } ?? false
                    f.raise(.toCheck, r.replaces && exists ? "Remplace le contenu de \(short(path))" : "Écrit dans un fichier")
                }
                check(r.target, writes: r.writes, here, &f)
            }
            // `LC_ALL=C sort` est anodin ; `PATH=. ls` change le programme lancé.
            if let name = c.assignments.first(where: { !$0.hasPrefix("LC_") && !["LANG", "TZ", "NO_COLOR"].contains($0) }) {
                f.raise(.toCheck, "Change la variable \(name)")
            }
            result.append(f)
            result += context.inner
            folders[c.depth] = context.directory
        }
        return result
    }

    struct Context {
        var directory: String?
        /// Commandes lancées par celle-ci.
        var inner: [Finding] = []
    }

    // MARK: Chemins

    func check(_ w: ShellWord, writes: Bool, _ directory: String?, _ f: inout Finding) {
        if w.isDynamic { return f.raise(.toCheck, "Un chemin dépend d'une valeur inconnue") }
        // `cat .e*` peut lire `.env`.
        if w.isGlob, let last = w.text.split(separator: "/").last, last.hasPrefix(".") || last.hasPrefix("[") || last.hasPrefix("?") {
            f.raise(.toCheck, "Peut toucher un fichier caché, comme .env")
        }
        if w.isGlob, let found = matches(w, directory).first(where: PathResolver.isSensitive) {
            f.raise(.risky, "Touche à un fichier qui peut contenir des secrets : \(short(found))")
        }
        check(w.text, writes: writes, directory, &f)
    }

    /// Motif absolu pour `glob`, nil si le dossier de travail est inconnu.
    func absolutePattern(_ w: ShellWord, _ directory: String?) -> String? {
        if w.text.hasPrefix("/") { return w.pattern }
        return directory.map { $0.map { "*?[]\\".contains($0) ? "\\\($0)" : String($0) }.joined() + "/" + w.pattern }
    }

    private func matches(_ w: ShellWord, _ directory: String?) -> [String] {
        guard let pattern = absolutePattern(w, directory) else { return [] }
        var g = glob_t()
        defer { globfree(&g) }
        guard glob(pattern, GLOB_NOSORT, nil, &g) == 0 else { return [] }
        return (0..<min(Int(g.gl_pathc), 5_000)).compactMap { g.gl_pathv[$0].map { String(cString: $0) } }
    }

    func check(_ path: String, writes: Bool, _ directory: String?, _ f: inout Finding) {
        guard !path.isEmpty else { return }
        let path = path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst() : path
        let real = PathResolver.resolve(path, from: directory ?? "/")
        if PathResolver.isSensitive(path) || PathResolver.isSensitive(real) {
            f.raise(.risky, "Touche à un fichier qui peut contenir des secrets : \(short(path))")
        }
        switch paths.place(path, from: directory) {
        case .project: break
        case .outside: f.raise(writes ? .risky : .toCheck, writes ? "Écrit hors du projet : \(short(path))" : "Lit hors du projet : \(short(path))")
        case .unknown: f.raise(.toCheck, "Dossier de travail inconnu")
        }
        if writes, PathResolver.runsCodeLater(real) || PathResolver.runsCodeLater(path) {
            f.raise(.risky, "Modifie des réglages qui peuvent lancer du code : \(short(path))")
        }
    }

    func short(_ path: String) -> String {
        for (prefix, replacement) in [(projectPath + "/", ""), (NSHomeDirectory() + "/", "~/")] where path.hasPrefix(prefix) && prefix != "/" {
            return replacement + path.dropFirst(prefix.count)
        }
        return path
    }

    // MARK: Texte non analysé

    private static let alarms: [(String, String)] = [
        (#"(^|[^\w.-])(rm|rmdir|unlink|shred|srm)\s"#, "Contient une commande de suppression"),
        (#"(^|[^\w.-])(sudo|doas)\s"#, "Contient sudo"),
        (#"\|\s*(sudo\s+)?(\S*/)?(ba|z|da|k)?sh\b"#, "Exécute un texte reçu d'ailleurs"),
        (#"push\b[^\n;|&]*\s(-f|--force)"#, "Contient un envoi Git forcé"),
        (#"(^|[^\w.-])(dd|mkfs\S*|diskutil)\s"#, "Contient une commande sur les disques"),
        (#"(^|[^\w])\.env(?!\w|\.(example|sample|template|dist))"#, "Parle d'un fichier .env"),
        (#"rmtree|os\.(remove|unlink|rmdir)|\bunlink(Sync)?\(|\brm(Sync|dirSync)?\(|removeItem|FileUtils\.rm|File\.delete|find\b.*-delete"#,
         "Contient un appel qui supprime des fichiers"),
    ]

    /// Cherche des mots dangereux dans un texte qu'on ne sait pas analyser. Peut alarmer à tort, jamais rassurer.
    func scan(_ text: String, _ f: inout Finding) {
        for (pattern, reason) in Self.alarms where text.range(of: pattern, options: .regularExpression) != nil {
            f.raise(.risky, reason)
        }
    }

    func runNested(_ text: String, _ context: inout Context, level: Int) {
        if let parsed = try? ShellParser.parse(text, level: level) {
            context.inner += findings(parsed, directory: context.directory)
        } else {
            var f = Finding(.toCheck, "Commande que Pilote n'arrive pas à lire en entier", "Syntaxe trop complexe pour être analysée")
            scan(text, &f)
            context.inner.append(f)
        }
    }
}
