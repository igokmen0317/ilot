import Foundation

/// Les règles, commande par commande.
extension RiskAnalyzer {
    private static let systemFolders: Set = ["/bin", "/usr/bin", "/usr/sbin", "/sbin", "/usr/local/bin", "/opt/homebrew/bin"]

    /// Lisent sans rien changer, quelles que soient leurs options sauf celles listées.
    private static let readers: [String: Set<String>] = [
        "ls": [], "cat": [], "head": [], "tail": [], "wc": [], "stat": [], "du": [], "df": [], "nl": [], "tac": [], "rev": [],
        "grep": [], "egrep": [], "fgrep": [], "rg": ["--pre", "--hostname-bin"], "cut": [], "tr": [], "diff": [], "cmp": [], "comm": [],
        "sort": ["-o", "--output", "--compress-program"], "tree": ["-o"], "column": [], "od": [], "strings": [], "jq": [],
        "md5": [], "shasum": [], "sha256sum": [], "cksum": [], "file": ["-C", "--compile"],
        "basename": [], "dirname": [], "realpath": [], "readlink": [],
    ]
    /// Leurs mots ne sont pas des chemins.
    private static let talkers: Set = ["echo", "printf", "true", "false", ":", "sleep", "seq", "whoami", "id", "uname", "which", "type",
                                       "pwd", "test", "[", "[[", "uptime", "sw_vers", "arch", "groups", "tty"]
    private static let interpreters: Set = ["python", "python3", "node", "ruby", "perl", "php", "osascript", "deno", "bun", "swift", "lua"]
    private static let shells: Set = ["sh", "bash", "zsh", "dash", "ksh", "fish"]

    func classify(_ words: [ShellWord], _ c: ShellCommand, _ context: inout Context, level: Int = 1) -> Finding {
        guard let first = words.first else {
            return c.assignments.isEmpty && c.redirects.isEmpty
                ? Finding(.toCheck, "Lance le résultat d'une autre commande", "Commande inconnue à l'avance")
                : Finding(.reading, c.assignments.isEmpty ? "Ouvre un fichier" : "Prépare une variable")
        }
        guard !first.isDynamic, !first.isGlob, level < 8 else {
            var f = Finding(.toCheck, "Lance une commande que Pilote ne peut pas connaître à l'avance", "Commande inconnue à l'avance")
            f.runsUnknown = true
            return f
        }
        let args = Array(words.dropFirst()), here = context.directory
        let name = (first.text as NSString).lastPathComponent.lowercased()
        // `./ls` est un fichier du projet, pas le vrai `ls`.
        let isSystem = !first.text.contains("/") || Self.systemFolders.contains((first.text as NSString).deletingLastPathComponent)
        let flags = args.map(\.text).filter { $0.hasPrefix("-") }
        let plain = args.filter { !$0.text.hasPrefix("-") || $0.isDynamic }
        func has(_ options: String...) -> Bool { flags.contains { f in options.contains { f == $0 || f.hasPrefix($0 + "=") } } }
        /// Option courte, même groupée : `-rf` contient `f`.
        func short(_ letter: Character) -> Bool { flags.contains { !$0.hasPrefix("--") && $0.contains(letter) } }
        let shown = plain.isEmpty ? "" : " " + plain.prefix(3).map { $0.isDynamic && $0.text.isEmpty ? "…" : self.short($0.text) }.joined(separator: ", ")
            + (plain.count > 3 ? "…" : "")

        // MARK: Lecture
        if isSystem {
            if Self.talkers.contains(name) {
                var f = Finding(.reading, name == "echo" || name == "printf" ? "Affiche un texte" : "Lance \(name), sans rien modifier")
                if name == "printf", has("-v") { f.raise(.toCheck, "Change une variable") }
                if args.contains(where: { w in w.variables.contains { $0.range(of: "KEY|TOKEN|SECRET|PASS|AUTH|CRED", options: [.regularExpression, .caseInsensitive]) != nil } }) {
                    f.raise(.toCheck, "Affiche peut-être un secret")
                }
                return f
            }
            if name == "date" || name == "hostname" {
                let changes = plain.contains { !$0.text.hasPrefix("+") } || short("s")
                return changes ? Finding(.toCheck, "Change peut-être la date ou le nom du Mac", "Réglage du système")
                    : Finding(.reading, "Affiche \(name == "date" ? "la date" : "le nom du Mac")")
            }
            if let forbidden = Self.readers[name] {
                var f = Finding(.reading, "Lit\(shown.isEmpty ? " des données" : shown)")
                if flags.contains(where: { flag in forbidden.contains { flag.hasPrefix($0) } }) {
                    f.raise(.toCheck, "Option de \(name) qui peut écrire ou lancer un programme")
                }
                // Pour une recherche, le premier mot est le texte cherché, pas un chemin.
                let searches = ["grep", "egrep", "fgrep", "rg", "jq", "tr"].contains(name) && !has("--file", "--regexp", "--files", "--from-file") && !short("e") && !short("f")
                if name == "jq", args.contains(where: { $0.text.range(of: #"\benv\b|\$ENV"#, options: .regularExpression) != nil }) {
                    f.raise(.toCheck, "Peut lire les variables d'environnement")
                }
                var skip = searches
                for w in args {
                    if skip, !w.text.hasPrefix("-") { skip = false; continue }
                    checkArgument(w, here, &f)
                }
                // Une recherche dans tout un dossier lit aussi son `.env`.
                if name.hasSuffix("grep") && (short("r") || short("R") || has("--recursive")) || name == "rg" && (has("--hidden", "--no-ignore") || short("u") || short(".")) {
                    let folders = plain.dropFirst().map(\.text) + (plain.count < 2 ? ["."] : [])
                    if folders.contains(where: { holdsSecrets($0, here) }) { f.raise(.toCheck, "Cherche aussi dans un fichier qui peut contenir des secrets") }
                }
                return f
            }
            if name == "sed", !flags.isEmpty, flags.allSatisfy({ $0 == "-n" }), let script = plain.first, !script.isDynamic,
               script.text.range(of: #"^[0-9$]+(,[0-9$]+)?p$"#, options: .regularExpression) != nil {
                var f = Finding(.reading, "Lit \(plain.dropFirst().map { self.short($0.text) }.joined(separator: ", "))")
                plain.dropFirst().forEach { check($0, writes: false, here, &f) }
                return f
            }
            if name == "cd" || name == "pushd" { return changeFolder(plain, &context) }
            if name == "git" { return git(args, here) }
            if name == "find" { return find(args, c, &context, level) }
            if args.count == 1, ["--version", "-version", "-v", "-V"].contains(args[0].text),
               Self.interpreters.contains(name) && args[0].text.lowercased().hasSuffix("version")
                || ["npm", "git", "cargo", "go", "brew", "make", "clang", "gh"].contains(name) && args[0].text == "--version" {
                return Finding(.reading, "Affiche la version de \(name)")
            }
        }

        // MARK: Suppression
        switch name {
        case "rm", "rmdir", "unlink", "shred", "srm", "trash":
            // Après `--`, un nom peut commencer par un tiret.
            let dash = args.firstIndex { $0.text == "--" }
            let targets = args.indices.filter { !args[$0].text.hasPrefix("-") || args[$0].isDynamic || $0 > dash ?? args.count }.map { args[$0] }
            var f = Finding(.risky, "Supprime\(shown.isEmpty ? " des fichiers" : shown)", short("r") || short("R") || has("--recursive")
                            ? "Supprime un dossier et tout son contenu" : "Supprime des fichiers")
            targets.forEach { check($0, writes: true, here, &f) }
            f.deletion = deletion(targets, here)
            return f
        case "sudo", "doas", "su":
            var f = Finding(.risky, "Lance une commande en administrateur", "Droits administrateur")
            let rest = dropOptions(args, withValue: ["-u", "-g", "-h", "-p", "-C", "-r", "-t", "-U"])
            if name != "su", !rest.isEmpty {
                let inner = classify(rest, c, &context, level: level + 1)
                f.summary = inner.summary + ", en administrateur"
                inner.reasons.forEach { f.raise(.risky, $0) }
                f.deletion = inner.deletion
            }
            return f

        // MARK: Commandes qui en lancent une autre
        case "env" where isSystem, "command" where isSystem, "builtin", "exec", "nohup", "nice", "timeout", "gtimeout", "stdbuf",
             "caffeinate", "noglob", "xargs", "watch", "time":
            return wrapper(name, args, c, &context, level)
        case "eval":
            var f = Finding(.toCheck, "Lance un texte comme une commande", "Exécute un texte comme du code")
            if args.contains(where: \.isDynamic) {
                f.runsUnknown = true
                if downloads(c.nested) { f.raise(.risky, "Exécute du code téléchargé") }
            } else { runNested(args.map(\.text).joined(separator: " "), &context, level: level + 1) }
            return f
        case "source", ".":
            var f = Finding(.toCheck, "Lance le script\(shown)", "Exécute un script")
            if downloads(c.nested) { f.raise(.risky, "Exécute du code téléchargé") }
            plain.prefix(1).forEach { check($0, writes: false, here, &f) }
            return f
        case _ where Self.shells.contains(name):
            var f = shell(name, args, c, &context, level)
            f.runsUnknown = args.contains(where: \.isDynamic)
            return f
        case _ where Self.interpreters.contains(name):
            return interpreter(name, args, c, here)

        // MARK: Écriture
        case "mv", "cp", "ln", "install", "ditto", "rsync", "touch", "mkdir", "tee", "chmod", "chown", "chgrp", "truncate", "patch", "chflags":
            return writer(name, args, plain, shown, has: { has($0) }, short: short, here)
        case "sed", "awk", "gawk", "ex", "ed", "vim", "uniq", "xxd":
            var f = Finding(.toCheck, "Traite du texte avec \(name)\(shown)", "\(name) peut modifier des fichiers")
            args.forEach { checkArgument($0, here, &f, writes: name == "sed" && (short("i") || has("--in-place"))) }
            if let script = plain.first { scan(script.text, &f) }
            return f
        case "tar", "unzip", "zip", "gzip", "gunzip":
            var f = Finding(.toCheck, "Crée ou ouvre une archive\(shown)", "Peut écrire des fichiers")
            args.forEach { checkArgument($0, here, &f, writes: true) }
            scan(args.map(\.text).joined(separator: " ") + " ", &f)
            return f

        // MARK: Réseau et système
        case "curl", "wget":
            var f = Finding(.toCheck, "Contacte \(plain.first { $0.text.contains(".") }?.text ?? "un serveur")", "Envoie une requête sur Internet")
            for (k, w) in args.enumerated() {
                let next = k + 1 < args.count ? args[k + 1] : nil
                if ["-o", "--output", "-O", "--output-document", "--output-dir", "-P"].contains(w.text), let next, !(name == "curl" && w.text == "-O") {
                    f.raise(.toCheck, "Enregistre un fichier"); check(next, writes: true, here, &f)
                }
                if ["-d", "--data", "--data-binary", "--data-raw", "-F", "--form", "-T", "--upload-file"].contains(w.text), let next {
                    f.raise(.toCheck, "Envoie des données")
                    if let at = next.text.firstIndex(of: "@") { check(String(next.text[next.text.index(after: at)...]), writes: false, here, &f) }
                    if w.text == "-T" || w.text == "--upload-file" { check(next, writes: false, here, &f) }
                }
                if w.text.contains("@"), !w.text.contains("://"), let at = w.text.firstIndex(of: "@"),
                   PathResolver.isSensitive(String(w.text[w.text.index(after: at)...])) {
                    f.raise(.risky, "Envoie un fichier qui peut contenir des secrets")
                }
            }
            return f
        case "ssh", "scp", "sftp":
            var f = Finding(.toCheck, "Se connecte à un autre ordinateur\(shown)", "Agit sur un autre ordinateur")
            if name == "ssh", plain.count > 1 { scan(plain.dropFirst().map(\.text).joined(separator: " ") + " ", &f) }
            args.forEach { checkSensitive($0, &f) }
            return f
        case "dd", "newfs", "fdisk", "gpt", "asr", "shutdown", "reboot", "halt", "csrutil", "nvram", "spctl", "tccutil", "security", "launchctl", "crontab", "pfctl":
            return Finding(.risky, "Lance \(name), qui agit sur le système", "Touche au système, aux disques ou aux secrets")
        case "diskutil":
            return ["list", "info"].contains(plain.first?.text ?? "") ? Finding(.reading, "Liste les disques")
                : Finding(.risky, "Agit sur un disque", "Touche au système, aux disques ou aux secrets")
        case _ where name.hasPrefix("mkfs"):
            return Finding(.risky, "Formate un disque", "Touche au système, aux disques ou aux secrets")
        case "defaults":
            return Finding(.toCheck, "Lit ou change des réglages de macOS", "Réglages de macOS")
        case "kill", "pkill", "killall":
            return Finding(.toCheck, "Arrête un programme :\(shown)", "Arrête un programme en cours")
        case "export", "unset", "set", "shopt", "setopt", "alias", "read", "local", "declare", "typeset", "readonly", "trap":
            var f = Finding(.toCheck, "Change l'environnement de la commande", "Peut changer le sens de la suite")
            scan(args.map(\.text).joined(separator: " "), &f)
            return f
        case "exit", "return", "wait", "break", "continue", "shift":
            return Finding(.reading, "Termine ou attend une commande")

        // MARK: Outils de développement
        case "npm", "pnpm", "yarn", "npx", "pip", "pip3", "uv", "brew", "cargo", "gem", "go", "make", "xcodebuild", "swiftc", "docker", "podman",
             "kubectl", "terraform", "gh", "glab", "heroku", "vercel", "aws", "gcloud", "psql", "mysql", "sqlite3", "redis-cli", "mongosh":
            return tool(name, args, plain, here)
        default:
            var f = Finding(.toCheck, isSystem ? "Lance \(first.text), que Pilote ne connaît pas" : "Lance le programme \(self.short(first.text))",
                            isSystem ? "Commande inconnue" : "Exécute un programme qui n'est pas du système")
            checkSensitive(first, &f)
            args.forEach { checkSensitive($0, &f) }
            // `docker exec x rm -rf /` : la commande dangereuse est plus loin.
            scan(args.map(\.text).joined(separator: " ") + " ", &f)
            return f
        }
    }

    private func holdsSecrets(_ folder: String, _ directory: String?) -> Bool {
        let path = PathResolver.resolve(folder, from: directory ?? "/")
        return (try? FileManager.default.contentsOfDirectory(atPath: path))?.contains(where: PathResolver.isSensitive) ?? false
    }

    // MARK: Arguments

    /// Un mot qui peut être un chemin, seul ou collé à une option (`--file=chemin`).
    private func checkArgument(_ w: ShellWord, _ directory: String?, _ f: inout Finding, writes: Bool = false) {
        guard w.text.hasPrefix("-"), !w.isDynamic else { return check(w, writes: writes, directory, &f) }
        if let equal = w.text.firstIndex(of: "=") {
            check(String(w.text[w.text.index(after: equal)...]), writes: writes, directory, &f)
        } else if w.text.count > 2, PathResolver.isSensitive(String(w.text.dropFirst(2))) {
            f.raise(.risky, "Touche à un fichier qui peut contenir des secrets")
        }
    }

    private func checkSensitive(_ w: ShellWord, _ f: inout Finding) {
        let value = w.text.split(separator: "=", maxSplits: 1).last.map(String.init) ?? w.text
        if PathResolver.isSensitive(w.text) || PathResolver.isSensitive(value) {
            f.raise(.risky, "Touche à un fichier qui peut contenir des secrets : \(short(value))")
        }
    }

    private func deletion(_ targets: [ShellWord], _ directory: String?) -> Deletion {
        var patterns: [String] = []
        for t in targets where !t.isDynamic {
            if let p = absolutePattern(t, directory) { patterns.append(p) }
        }
        return Deletion(patterns: patterns, isComplete: !targets.isEmpty && patterns.count == targets.count)
    }

    private func dropOptions(_ args: [ShellWord], withValue: Set<String>) -> [ShellWord] {
        var rest = args[...]
        while let a = rest.first, a.text.hasPrefix("-") || a.text.range(of: #"^\w+="#, options: .regularExpression) != nil {
            rest.removeFirst()
            if a.text == "--" { break }
            if withValue.contains(a.text) { rest = rest.dropFirst() }
        }
        return Array(rest)
    }

    private func downloads(_ commands: [ShellCommand]) -> Bool {
        commands.contains { c in
            c.words.contains { ["curl", "wget"].contains(($0.text as NSString).lastPathComponent) } || downloads(c.nested)
        }
    }

    // MARK: Règles longues

    private func changeFolder(_ plain: [ShellWord], _ context: inout Context) -> Finding {
        guard let target = plain.first else {
            context.directory = NSHomeDirectory()
            return Finding(.reading, "Va dans le dossier personnel")
        }
        var isFolder: ObjCBool = false
        let path = target.text.hasPrefix("/") ? target.text : context.directory.map { $0 + "/" + target.text }
        // Dossier absent ou inconnu : le `cd` peut échouer, la suite se passerait ailleurs.
        if !target.isDynamic, !target.isGlob, target.text != "-", let path,
           FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
            context.directory = PathResolver.resolve(path, from: "/")
        } else {
            context.directory = nil
        }
        return Finding(.reading, "Va dans \(short(target.text))")
    }

    private func wrapper(_ name: String, _ args: [ShellWord], _ c: ShellCommand, _ context: inout Context, _ level: Int) -> Finding {
        if name == "command", let a = args.first, a.text == "-v" || a.text == "-V" { return Finding(.reading, "Cherche où est un programme") }
        let values: [String: Set<String>] = [
            "env": ["-u", "-P"], "nice": ["-n"], "timeout": ["-s", "-k", "--signal", "--kill-after"], "gtimeout": ["-s", "-k"],
            "stdbuf": ["-i", "-o", "-e"], "caffeinate": ["-t", "-w"], "watch": ["-n", "-d"], "exec": ["-a"],
            "xargs": ["-n", "-P", "-I", "-L", "-J", "-R", "-S", "-d", "-E", "-s", "-a"]]
        if name == "env", args.contains(where: { $0.text.hasPrefix("-S") || $0.text.hasPrefix("--split") }) {
            var f = Finding(.toCheck, "Lance un texte comme une commande", "Exécute un texte comme du code")
            scan(args.map(\.text).joined(separator: " "), &f)
            return f
        }
        var rest = dropOptions(args, withValue: values[name] ?? [])
        if name.hasSuffix("timeout"), !rest.isEmpty { rest.removeFirst() }
        guard !rest.isEmpty else {
            return name == "env" ? Finding(.toCheck, "Affiche les variables d'environnement", "Elles peuvent contenir des secrets")
                : Finding(name == "xargs" ? .reading : .toCheck, "Lance \(name)", name == "xargs" ? nil : "Commande incomplète")
        }
        if name == "watch" { runNested(rest.map(\.text).joined(separator: " "), &context, level: level + 1) }
        var f = classify(rest, c, &context, level: level + 1)
        if name == "xargs" {
            f.raise(.toCheck, "Agit sur une liste de fichiers inconnue à l'avance")
            if f.deletion != nil { f.deletion = Deletion(patterns: [], isComplete: false) }
        }
        if name == "env", args.contains(where: { $0.text.contains("=") }) { f.raise(.toCheck, "Change des variables d'environnement") }
        return f
    }

    private func shell(_ name: String, _ args: [ShellWord], _ c: ShellCommand, _ context: inout Context, _ level: Int) -> Finding {
        if downloads(c.nested) { return Finding(.risky, "Télécharge un script et l'exécute", "Exécute du code téléchargé") }
        if let k = args.firstIndex(where: { $0.text.hasPrefix("-") && !$0.text.hasPrefix("--") && $0.text.contains("c") }) {
            guard k + 1 < args.count, !args[k + 1].isDynamic else {
                return Finding(.toCheck, "Lance une commande que Pilote ne peut pas connaître à l'avance", "Commande inconnue à l'avance")
            }
            runNested(args[k + 1].text, &context, level: level + 1)
            return Finding(.reading, "Lance \(name)")
        }
        if let script = args.first(where: { !$0.text.hasPrefix("-") }), !args.contains(where: { $0.text == "-s" }) {
            var f = Finding(.toCheck, "Lance le script \(short(script.text))", "Exécute un script")
            check(script, writes: false, context.directory, &f)
            return f
        }
        if let text = c.stdin {
            runNested(text, &context, level: level + 1)
            return Finding(.toCheck, "Lance le texte donné comme un script", "Exécute un script")
        }
        // Sans script, un shell exécute ce qu'on lui envoie.
        return Finding(.risky, "Exécute le texte reçu d'une autre commande", "Exécute un texte reçu d'ailleurs")
    }

    private func interpreter(_ name: String, _ args: [ShellWord], _ c: ShellCommand, _ directory: String?) -> Finding {
        if downloads(c.nested) { return Finding(.risky, "Télécharge un script et l'exécute", "Exécute du code téléchargé") }
        let inline: Set = ["-c", "-e", "--eval", "-p", "--print", "-r", "-pe", "-ne", "-i", "-pi", "eval"]
        let script = args.first { !$0.text.hasPrefix("-") || $0.isDynamic }
        var f = Finding(.toCheck, args.contains { inline.contains($0.text) } || c.stdin != nil
                        ? "Lance du code \(name) écrit dans la commande" : "Lance \(name)\(script.map { " " + short($0.text) } ?? "")",
                        "Exécute du code")
        if args.allSatisfy({ $0.text == "-" }), c.stdin == nil, c.isPiped {
            f.raise(.risky, "Exécute un texte reçu d'ailleurs")
        }
        scan(args.map(\.text).joined(separator: " ") + " " + (c.stdin ?? ""), &f)
        args.forEach { checkSensitive($0, &f) }
        return f
    }

    private func find(_ args: [ShellWord], _ c: ShellCommand, _ context: inout Context, _ level: Int) -> Finding {
        let roots = args.prefix { !$0.text.hasPrefix("-") && $0.text != "(" && $0.text != "!" }
        var f = Finding(.reading, "Cherche des fichiers\(roots.first.map { " dans " + short($0.text) } ?? "")")
        roots.forEach { check($0, writes: false, context.directory, &f) }
        for (k, a) in args.enumerated() {
            switch a.text {
            case "-delete":
                f.raise(.risky, "Supprime les fichiers trouvés")
                f.summary = "Supprime les fichiers trouvés"
                f.deletion = Deletion(patterns: [], isComplete: false)
                roots.forEach { check($0, writes: true, context.directory, &f) }
            case "-exec", "-execdir", "-ok", "-okdir":
                let inner = Array(args[(k + 1)...].prefix { $0.text != ";" && $0.text != "+" })
                let g = classify(inner, c, &context, level: level + 1)
                f.raise(.toCheck, "Lance une commande sur chaque fichier trouvé")
                if g.level > .reading { f.summary = g.summary }
                g.reasons.forEach { f.raise(g.level, $0) }
                if g.deletion != nil { f.deletion = Deletion(patterns: [], isComplete: false) }
            case "-fprint", "-fprint0", "-fprintf", "-fls":
                f.raise(.toCheck, "Écrit dans un fichier")
                if k + 1 < args.count { check(args[k + 1], writes: true, context.directory, &f) }
            default:
                if a.isDynamic { f.raise(.toCheck, "Une option dépend d'une valeur inconnue") }
            }
        }
        return f
    }

    private func writer(_ name: String, _ args: [ShellWord], _ plain: [ShellWord], _ shown: String,
                        has: (String) -> Bool, short isShort: (Character) -> Bool, _ directory: String?) -> Finding {
        let verbs = ["mv": "Déplace", "cp": "Copie", "ditto": "Copie", "rsync": "Copie", "install": "Copie", "ln": "Crée un lien :", "touch": "Crée",
                     "mkdir": "Crée le dossier", "tee": "Écrit dans", "truncate": "Vide", "patch": "Modifie"]
        var f = Finding(.toCheck, "\(verbs[name] ?? "Change les droits de")\(shown)", "Modifie des fichiers")
        for (k, w) in args.enumerated() {
            // Une copie ne fait que lire sa source.
            let isSource = ["cp", "ln", "ditto", "rsync", "install"].contains(name) && !w.text.hasPrefix("-") && w != plain.last && !has("-t")
            let isMode = ["chmod", "chown", "chgrp"].contains(name) && w == plain.first
            if isMode { continue }
            if name == "rsync", w.text.contains(":") { f.raise(.toCheck, "Agit sur un autre ordinateur"); continue }
            if k < args.count { checkArgument(w, directory, &f, writes: !isSource) }
        }
        if name == "rsync", args.contains(where: { $0.text.hasPrefix("--del") || $0.text == "--remove-source-files" }) {
            f.raise(.risky, "Supprime les fichiers absents de la source")
        }
        if name == "truncate" { f.raise(.risky, "Vide un fichier") }
        if name == "chmod", isShort("R"), plain.first?.text.contains("777") == true { f.raise(.risky, "Donne tous les droits à tout le monde") }
        return f
    }

    private func tool(_ name: String, _ args: [ShellWord], _ plain: [ShellWord], _ directory: String?) -> Finding {
        let words = plain.map(\.text), action = words.first ?? "", second = words.dropFirst().first ?? ""
        var f = Finding(.toCheck, "Lance \(name) \(words.prefix(3).joined(separator: " "))".trimmingCharacters(in: .whitespaces), "Peut lancer du code ou modifier des fichiers")
        if ["install", "i", "add", "ci"].contains(action), !["gh", "go", "cargo", "make"].contains(name) || action == "install" {
            f = Finding(.toCheck, "Installe \(words.dropFirst().isEmpty ? "les paquets du projet" : words.dropFirst().prefix(3).joined(separator: ", ")) avec \(name)",
                        "Installe des paquets, qui peuvent lancer du code")
        } else if ["test", "build", "run", "start"].contains(action) {
            f = Finding(.toCheck, "Lance \(name) \(words.prefix(2).joined(separator: " "))", "Exécute le code du projet")
        }
        let removes: Set = ["delete", "rm", "remove", "prune", "destroy", "purge", "drop", "rmi", "down", "terminate", "kill"]
        if ["docker", "podman", "kubectl", "terraform", "gh", "glab", "heroku", "aws", "gcloud", "vercel"].contains(name),
           words.prefix(3).contains(where: { w in removes.contains(w) || w.hasPrefix("delete-") || w.hasSuffix(":destroy") }) {
            f.raise(.risky, "Supprime quelque chose avec \(name)")
        }
        if action == "publish" || (name == "gh" && action == "release" && second == "create") { f.raise(.risky, "Publie sur Internet, difficile à annuler") }
        if name == "terraform", action == "apply" { f.raise(.risky, "Change une infrastructure réelle") }
        if name == "gh", action == "api" {
            let method = args.enumerated().first { $0.element.text == "-X" || $0.element.text == "--method" }.map { args.dropFirst($0.offset + 1).first?.text.uppercased() ?? "" }
            if method == "DELETE" || args.contains(where: { $0.text.uppercased() == "-XDELETE" || $0.text.uppercased() == "--METHOD=DELETE" }) {
                f.raise(.risky, "Supprime quelque chose sur GitHub")
            }
        }
        let text = args.map(\.text).joined(separator: " ")
        if ["psql", "mysql", "sqlite3", "mongosh", "redis-cli"].contains(name),
           text.range(of: #"\b(drop|delete|truncate|flushall|flushdb|deleteMany|update)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            f.raise(.risky, "Supprime ou change des données de la base")
        }
        args.forEach { checkSensitive($0, &f) }
        scan(["npm", "pnpm", "yarn", "docker", "podman", "gh"].contains(name) && ["rm", "container", "image", "volume"].contains(action)
             ? "" : text.replacingOccurrences(of: #"^(\S+ )?rm "#, with: "", options: .regularExpression) + " ", &f)
        return f
    }

    private func git(_ all: [ShellWord], _ directory: String?) -> Finding {
        var args = all[...], here = directory
        var f = Finding(.toCheck, "Lance git", "Modifie le dépôt Git")
        var configured = false
        while let a = args.first, a.text.hasPrefix("-") {
            args.removeFirst()
            switch a.text {
            case "-C":
                guard let d = args.popFirst() else { return f }
                here = d.isDynamic ? nil : PathResolver.resolve(d.text, from: directory ?? "/")
                if directory == nil, !d.text.hasPrefix("/") { here = nil }
            case "-c", "--git-dir", "--work-tree", "--exec-path", "--namespace", "--config-env":
                configured = true
                args = args.dropFirst()
            case "--no-pager", "-P", "--no-optional-locks", "--literal-pathspecs", "--version": break
            default: configured = true
            }
        }
        guard let sub = args.popFirst() else { return all.first?.text == "--version" ? Finding(.reading, "Affiche la version de git") : f }
        guard !sub.isDynamic else { return f }
        let rest = Array(args), plain = rest.filter { !$0.text.hasPrefix("-") }.map(\.text)
        let flags = rest.map(\.text).filter { $0.hasPrefix("-") }
        func has(_ options: String...) -> Bool { flags.contains { x in options.contains { x == $0 || x.hasPrefix($0 + "=") } } }
        func short(_ letter: Character) -> Bool { flags.contains { !$0.hasPrefix("--") && $0.contains(letter) } }

        let reads: Bool
        switch sub.text {
        case "status", "log", "diff", "show", "blame", "ls-files", "rev-parse", "describe", "shortlog", "grep", "cat-file", "ls-tree",
             "merge-base", "rev-list", "count-objects", "show-ref", "check-ignore", "name-rev", "whatchanged", "diff-tree", "for-each-ref": reads = true
        case "branch": reads = plain.isEmpty && !flags.contains { !["-a", "-r", "-v", "-vv", "--list", "--show-current", "--all", "--remotes"].contains($0) } || has("--list") && flags.count == 1
        case "tag": reads = rest.isEmpty || flags.contains("-l") || flags.contains("--list")
        case "remote": reads = plain.isEmpty || ["show", "get-url"].contains(plain[0])
        case "stash": reads = ["list", "show"].contains(plain.first ?? "")
        case "reflog": reads = plain.isEmpty || plain[0] == "show"
        case "worktree": reads = plain.first == "list"
        case "config": reads = has("--get", "--list", "-l", "--get-all", "--get-regexp") || ["get", "list"].contains(plain.first ?? "")
        default: reads = false
        }
        if reads {
            f = Finding(.reading, "Lit l'état du dépôt (git \(sub.text))")
            if configured { f.raise(.toCheck, "Change la configuration de git pour cette commande") }
            if has("--output", "--ext-diff", "--open-files-in-pager", "--textconv", "--upload-pack") || sub.text == "grep" && short("O") {
                f.raise(.toCheck, "Option de git qui peut écrire ou lancer un programme")
            }
            if let d = here { check(d, writes: false, directory, &f) } else { f.raise(.toCheck, "Dossier de travail inconnu") }
            for w in rest {
                if w.isDynamic { f.raise(.toCheck, "Une option dépend d'une valeur inconnue") }
                checkSensitive(w, &f)
                // `HEAD:.env`
                if let colon = w.text.lastIndex(of: ":") , PathResolver.isSensitive(String(w.text[w.text.index(after: colon)...])) {
                    f.raise(.risky, "Touche à un fichier qui peut contenir des secrets")
                }
                if w.text.hasPrefix("/") || w.text.hasPrefix("../") { check(w, writes: false, here, &f) }
            }
            return f
        }

        let names = ["add": "Prépare des fichiers pour le prochain commit", "commit": "Crée un commit", "push": "Envoie des commits au dépôt distant",
                     "pull": "Récupère et fusionne les commits distants", "fetch": "Récupère les commits distants", "clone": "Copie un dépôt distant",
                     "checkout": "Change de branche ou de fichiers", "switch": "Change de branche", "merge": "Fusionne une branche",
                     "rebase": "Réécrit les commits de la branche", "reset": "Déplace la branche", "restore": "Remet des fichiers dans un état précédent",
                     "clean": "Supprime les fichiers non suivis", "rm": "Supprime des fichiers suivis", "stash": "Met des modifications de côté",
                     "branch": "Change les branches", "tag": "Change les étiquettes"]
        f.summary = names[sub.text] ?? "Lance git \(sub.text)"
        switch sub.text {
        // Ces trois-là peuvent lancer une commande donnée en argument.
        case "submodule", "rebase", "bisect": scan(rest.map(\.text).joined(separator: " ") + " ", &f)
        case "push":
            f.reasons = ["Envoie du code hors du Mac"]
            if has("--force", "--force-with-lease", "--force-if-includes", "--mirror") || short("f") || plain.contains(where: { $0.hasPrefix("+") }) {
                f.raise(.risky, "Écrase l'historique du dépôt distant")
            }
            if has("--delete", "--prune") || short("d") || plain.contains(where: { $0.hasPrefix(":") }) { f.raise(.risky, "Supprime une branche distante") }
        case "reset" where has("--hard", "--merge", "--keep"): f.raise(.risky, "Efface les modifications non enregistrées")
        case "clean" where !(short("n") || has("--dry-run")): f.raise(.risky, "Supprime des fichiers que Git ne peut pas restaurer")
        case "rm": f.raise(.risky, "Supprime des fichiers")
        case "checkout" where flags.contains("--") || short("f") || has("--force") || plain.contains("."): f.raise(.risky, "Efface les modifications non enregistrées")
        case "switch" where short("f") || has("--force", "--discard-changes"): f.raise(.risky, "Efface les modifications non enregistrées")
        case "restore" where !(has("--staged") || short("S")) || has("--worktree") || short("W"): f.raise(.risky, "Efface les modifications non enregistrées")
        case "branch" where short("D") || short("d") || has("--delete"), "tag" where short("d") || has("--delete"): f.raise(.risky, "Supprime une branche ou une étiquette")
        case "stash" where ["drop", "clear"].contains(plain.first ?? ""): f.raise(.risky, "Supprime des modifications mises de côté")
        case "worktree" where ["remove", "prune"].contains(plain.first ?? ""): f.raise(.risky, "Supprime un dossier de travail")
        case "gc" where !has("--prune"): break
        case "filter-branch", "filter-repo", "update-ref", "prune", "gc": f.raise(.risky, "Réécrit ou supprime l'historique")
        case "reflog": f.raise(.risky, "Supprime l'historique de secours")
        case "commit" where has("--no-verify") || short("n"): f.raise(.toCheck, "Saute les vérifications du projet")
        case "config" where plain.contains { $0.lowercased().hasPrefix("alias.") || $0.lowercased().hasPrefix("core.") } || has("--global", "--system"):
            f.raise(.risky, "Change des réglages de git qui peuvent lancer du code")
        default: break
        }
        if configured { f.raise(.toCheck, "Change la configuration de git pour cette commande") }
        if let d = here { check(d, writes: true, directory, &f) }
        // `git commit -m "…"` : un message n'est pas un fichier.
        if !["commit", "tag"].contains(sub.text) { rest.forEach { checkSensitive($0, &f) } }
        return f
    }
}
