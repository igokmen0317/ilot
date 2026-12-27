import Foundation

/// Mot d'une commande, guillemets retirés.
struct ShellWord: Equatable {
    var text = ""
    /// Le même mot, où les caractères protégés par des guillemets sont précédés de `\` : pour `glob`.
    var pattern = ""
    /// Contient une variable, une substitution ou une forme qu'on ne sait pas calculer sans exécuter.
    var isDynamic = false
    /// Contient `*`, `?` ou `[` hors guillemets.
    var isGlob = false
    var isQuoted = false
    /// Variables utilisées, sans leur valeur.
    var variables: [String] = []
}

struct ShellCommand: Equatable {
    struct Redirect: Equatable {
        var target: ShellWord
        var writes: Bool
        /// `>` vide le fichier, `>>` ajoute à la fin.
        var replaces = false
    }

    /// `PATH=… commande` : noms des variables.
    var assignments: [String] = []
    var words: [ShellWord] = []
    var redirects: [Redirect] = []
    /// Texte donné sur l'entrée standard par `<<` ou `<<<`.
    var stdin: String?
    /// Reçoit la sortie de la commande précédente.
    var isPiped = false
    /// Commandes lancées pour composer celle-ci : `$(…)`, `` `…` ``, `<(…)`.
    var nested: [ShellCommand] = []
    /// Nombre de parenthèses ouvertes : un `cd` n'y vaut que jusqu'à la fermante.
    var depth = 0
    var definesFunction = false
}

/// Découpe une ligne de shell en commandes simples. N'exécute et ne calcule jamais rien.
/// Une syntaxe non reconnue est une erreur, pas une supposition.
struct ShellParser {
    struct Failure: Error {}

    private let chars: [Character]
    private var i = 0
    private var level: Int
    private var commands: [ShellCommand] = []
    private var current = ShellCommand()
    private var parens = 0
    private var pendingPipe = false
    /// `<<FIN` en attente de leur texte, à la prochaine fin de ligne.
    private var heredocs: [(command: Int?, end: String, stripTabs: Bool, expands: Bool)] = []

    static func parse(_ text: String, level: Int = 0) throws -> [ShellCommand] {
        // Au-delà, c'est un script, pas une commande qu'on lit avant de répondre.
        guard level < 8, text.count < 50_000, !text.contains("\0") else { throw Failure() }
        var p = ShellParser(chars: Array(text), level: level)
        try p.run()
        return p.commands
    }

    private init(chars: [Character], level: Int) {
        self.chars = chars
        self.level = level
    }

    private func peek(_ n: Int = 0) -> Character? { i + n < chars.count ? chars[i + n] : nil }
    private static func isNewline(_ c: Character) -> Bool { c == "\n" || c == "\r\n" || c == "\r" }

    // MARK: Commandes

    private mutating func run() throws {
        while let c = peek() {
            if Self.isNewline(c) {
                i += 1
                finish()
                try readHeredocs()
                continue
            }
            switch c {
            case " ", "\t": i += 1
            case "\\" where peek(1).map(Self.isNewline) == true: i += 2
            case "#": while let d = peek(), !Self.isNewline(d) { i += 1 }
            case ";":
                // `;;` n'existe que dans un `case`.
                guard peek(1) != ";", peek(1) != "&" else { throw Failure() }
                i += 1; finish()
            case "|":
                i += 1
                let isOr = peek() == "|"
                if isOr || peek() == "&" { i += 1 }
                finish()
                pendingPipe = !isOr
            case "&":
                if peek(1) == ">" { try redirect(); break }
                // `&!` : zsh lance en arrière-plan et oublie.
                i += peek(1) == "&" || peek(1) == "!" ? 2 : 1
                finish()
            case "(":
                guard current.words.isEmpty, current.assignments.isEmpty, peek(1) != "(" else { throw Failure() }
                i += 1; parens += 1
                current.depth = parens
            case ")":
                guard parens > 0 else { throw Failure() }
                i += 1; finish(); parens -= 1
            case "<", ">": try redirect()
            default: try addWord()
            }
        }
        finish()
        guard parens == 0, heredocs.isEmpty else { throw Failure() }
    }

    private mutating func finish() {
        // Une ligne vide ne coupe pas un `|` de sa suite.
        guard current != ShellCommand(depth: current.depth) else { current = ShellCommand(depth: parens); return }
        current.depth = parens
        current.isPiped = pendingPipe
        pendingPipe = false
        commands.append(current)
        for k in heredocs.indices where heredocs[k].command == nil { heredocs[k].command = commands.count - 1 }
        current = ShellCommand(depth: parens)
    }

    /// Mots qui introduisent une autre commande.
    private static let openers: Set = ["if", "then", "else", "elif", "while", "until", "do", "{", "!", "time"]
    private static let closers: Set = ["fi", "done", "}"]

    private mutating func addWord() throws {
        // `2>` : le numéro fait partie de la redirection.
        var n = 0
        while let d = peek(n), d.isASCII, d.isNumber { n += 1 }
        if n > 0, peek(n) == ">" || peek(n) == "<" { i += n; return try redirect() }

        let word = try readWord()
        if peek() == "(" {
            // `nom() {` : définition de fonction. Tout autre `mot(` est une forme propre à zsh.
            guard peek(1) == ")", current.words.isEmpty, !word.isDynamic, !word.isGlob else { throw Failure() }
            i += 2
            current.definesFunction = true
            current.words = [word]
            finish()
            return
        }
        if current.words.isEmpty {
            if !word.isQuoted {
                if Self.openers.contains(word.text) { return }
                if Self.closers.contains(word.text) { return }
                if word.text == "for" || word.text == "select" { return try skipLoopHeader() }
                if word.text == "[[" { return try skipTest() }
                if ["case", "esac", "function", "coproc", "in", "repeat", "foreach"].contains(word.text) { throw Failure() }
            }
            if let name = Self.assignedName(word) { current.assignments.append(name); return }
        }
        current.words.append(word)
    }

    private static func assignedName(_ w: ShellWord) -> String? {
        guard let equal = w.text.firstIndex(of: "=") else { return nil }
        var name = w.text[..<equal]
        if name.last == "+" { name.removeLast() }
        guard let first = name.first, first.isLetter || first == "_",
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "[" || $0 == "]" }) else { return nil }
        return String(name)
    }

    /// `for x in a b c` : les valeurs ne sont pas des commandes, mais leurs `$(…)` sont lancés.
    private mutating func skipLoopHeader() throws {
        while let c = peek(), c != ";", !Self.isNewline(c) {
            if c == " " || c == "\t" { i += 1; continue }
            guard !"()<>|&".contains(c) else { throw Failure() }
            _ = try readWord()
        }
    }

    private mutating func skipTest() throws {
        current.words.append(ShellWord(text: "[[", pattern: "[["))
        while let c = peek() {
            if " \t&|()<>!".contains(c) || Self.isNewline(c) { i += 1; continue }
            let start = i
            let w = try readWord()
            if w.text == "]]", !w.isQuoted { return }
            // `;` n'a pas sa place ici : sans avancer, on tournerait sans fin.
            guard i > start else { throw Failure() }
        }
        throw Failure()
    }

    // MARK: Redirections

    private mutating func redirect() throws {
        var op = ""
        while let c = peek(), "<>&|".contains(c), op.count < 3 {
            // `>|` force l'écrasement ; ailleurs, `|` commence une autre commande.
            if c == "|", op != ">" { break }
            if c == "&", op == ">>" || op == "&>" { break }
            op.append(c); i += 1
            if ["<<<", "&>>", ">&", "<&", "<>", ">|"].contains(op) { break }
            if peek() == "(" { break }
        }
        if (op == "<" || op == ">"), peek() == "(" {
            i += 1
            current.nested += try ShellParser.parse(try readBalanced(), level: level + 1)
            current.words.append(ShellWord(text: "", isDynamic: true))
            return
        }
        if op == "<<" {
            let strip = peek() == "-"
            if strip { i += 1 }
            skipBlanks()
            let end = try readWord()
            guard !end.isDynamic, !end.text.isEmpty else { throw Failure() }
            heredocs.append((nil, end.text, strip, !end.isQuoted))
            // Garde la commande même si elle n'a rien d'autre.
            current.stdin = ""
            return
        }
        skipBlanks()
        let target = try readWord()
        guard !target.text.isEmpty || target.isDynamic || target.isQuoted else { throw Failure() }
        switch op {
        case "<<<": current.stdin = target.isDynamic ? nil : target.text
        case ">&", "<&":
            // `2>&1` duplique une sortie ; `>& fichier` écrit.
            if target.text.allSatisfy({ $0.isNumber || $0 == "-" }), !target.isDynamic { return }
            current.redirects.append(.init(target: target, writes: true))
        case "<": current.redirects.append(.init(target: target, writes: false))
        case ">", ">>", ">|", "&>", "&>>", "<>":
            current.redirects.append(.init(target: target, writes: true, replaces: op == ">" || op == ">|" || op == "&>"))
        default: throw Failure()
        }
    }

    private mutating func skipBlanks() { while peek() == " " || peek() == "\t" { i += 1 } }

    private mutating func readHeredocs() throws {
        for h in heredocs {
            var body: [String] = [], closed = false
            while i < chars.count, !closed {
                var line = ""
                while let c = peek(), !Self.isNewline(c) { line.append(c); i += 1 }
                if i < chars.count { i += 1 }
                let stripped = h.stripTabs ? String(line.drop { $0 == "\t" }) : line
                if stripped == h.end { closed = true } else { body.append(stripped) }
            }
            guard closed, let k = h.command else { throw Failure() }
            let text = body.joined(separator: "\n")
            commands[k].stdin = text
            if h.expands {
                // Sans guillemets autour de FIN, les `$(…)` du texte sont exécutés.
                var p = ShellParser(chars: Array(text), level: level)
                var w = ShellWord()
                while p.peek() != nil { try p.readExpandable(into: &w, until: nil) }
                commands[k].nested += p.current.nested
            }
        }
        heredocs = []
    }

    // MARK: Mots

    private mutating func readWord() throws -> ShellWord {
        var w = ShellWord()
        func literal(_ c: Character, _ w: inout ShellWord) {
            w.text.append(c)
            if "*?[]\\".contains(c) { w.pattern.append("\\") }
            w.pattern.append(c)
        }
        let start = i
        loop: while let c = peek() {
            if Self.isNewline(c) { break }
            switch c {
            case " ", "\t", ";", "|", "&", "(", ")", "<", ">": break loop
            case "\\":
                guard let next = peek(1) else { throw Failure() }
                i += 2
                if !Self.isNewline(next) { w.isQuoted = true; literal(next, &w) }
            case "'":
                w.isQuoted = true
                i += 1
                while let d = peek(), d != "'" { literal(d, &w); i += 1 }
                guard peek() == "'" else { throw Failure() }
                i += 1
            case "\"":
                w.isQuoted = true
                i += 1
                while let d = peek(), d != "\"" { try readExpandable(into: &w, until: "\"") }
                guard peek() == "\"" else { throw Failure() }
                i += 1
            case "$" where peek(1) == "'":
                // `$'\x72m'` : codes à décoder. On lit jusqu'au bout sans prétendre savoir.
                w.isQuoted = true; w.isDynamic = true
                i += 2
                while let d = peek(), d != "'" { i += d == "\\" ? 2 : 1 }
                guard peek() == "'" else { throw Failure() }
                i += 1
            case "$", "`": try readExpandable(into: &w, until: nil)
            case "*", "?", "[":
                w.isGlob = true
                w.text.append(c); w.pattern.append(c); i += 1
            case "{":
                // `{a,b}` donne plusieurs mots.
                var k = 1
                while let d = peek(k), d != "}", !d.isWhitespace { k += 1 }
                if peek(k) == "}", k > 1 { w.isDynamic = true }
                w.text.append(c); w.pattern.append(c); i += 1
            case "~" where i == start && !(peek(1).map { $0 == "/" || " \t;|&)<>\n".contains($0) } ?? true):
                w.isDynamic = true     // `~quelqu'un`
                w.text.append(c); w.pattern.append(c); i += 1
            case "~" where i == start:
                let home = NSHomeDirectory()
                home.forEach { literal($0, &w) }
                i += 1
            case "=" where i == start && peek(1).map({ !$0.isWhitespace }) == true:
                w.isDynamic = true     // `=ls` : zsh cherche le programme
                w.text.append(c); w.pattern.append(c); i += 1
            default: w.text.append(c); w.pattern.append(c); i += 1
            }
        }
        // `[` seul est la commande de test, pas un motif.
        if w.text == "[" { w.isGlob = false }
        return w
    }

    /// Un caractère de texte où `$` et `` ` `` gardent leur sens (entre guillemets doubles, par exemple).
    private mutating func readExpandable(into w: inout ShellWord, until end: Character?) throws {
        guard let c = peek() else { return }
        switch c {
        case "\\" where end != nil || peek(1) == "$" || peek(1) == "`" || peek(1) == "\\":
            guard let next = peek(1) else { throw Failure() }
            i += 2
            if Self.isNewline(next) { return }
            if !"$`\"\\".contains(next) { w.text.append("\\"); w.pattern.append("\\\\") }
            w.text.append(next)
            if "*?[]\\".contains(next) { w.pattern.append("\\") }
            w.pattern.append(next)
        case "`":
            w.isDynamic = true
            i += 1
            var inner = ""
            while let d = peek(), d != "`" {
                if d == "\\", let next = peek(1), "`\\$".contains(next) { inner.append(next); i += 2 } else { inner.append(d); i += 1 }
            }
            guard peek() == "`" else { throw Failure() }
            i += 1
            current.nested += try ShellParser.parse(inner, level: level + 1)
        case "$":
            switch peek(1) {
            case "(" where peek(2) == "(":
                // Calcul : pas de commande, sauf s'il contient une substitution.
                w.isDynamic = true
                i += 2
                let inner = try readBalanced()
                guard !inner.contains("$("), !inner.contains("`") else { throw Failure() }
            case "(":
                w.isDynamic = true
                i += 2
                current.nested += try ShellParser.parse(try readBalanced(), level: level + 1)
            case "{":
                i += 2
                var name = ""
                while let d = peek(), d != "}" { name.append(d); i += 1 }
                guard peek() == "}", !name.contains("$("), !name.contains("`"), !name.contains("(") else { throw Failure() }
                i += 1
                expand(name, &w)
            case let d? where d.isLetter || d == "_":
                i += 1
                var name = ""
                while let e = peek(), e.isLetter || e.isNumber || e == "_" { name.append(e); i += 1 }
                expand(name, &w)
            case let d? where d.isNumber || "@*#?$!-".contains(d):
                w.isDynamic = true
                i += 2
            case "[": throw Failure()
            default: w.text.append(c); w.pattern.append(c); i += 1
            }
        default:
            w.text.append(c)
            if end != nil, "*?[]".contains(c) { w.pattern.append("\\") }
            w.pattern.append(c)
            i += 1
        }
    }

    private func expand(_ name: String, _ w: inout ShellWord) {
        // Seule variable dont la valeur est sûre, tant que la commande ne la change pas.
        if name == "HOME", !assignsHome { w.text += NSHomeDirectory(); w.pattern += NSHomeDirectory(); return }
        w.isDynamic = true
        w.variables.append(name)
    }

    private var assignsHome: Bool { String(chars).contains("HOME=") }

    /// Texte jusqu'à la parenthèse fermante, guillemets compris.
    private mutating func readBalanced() throws -> String {
        var depth = 1, out = "", ends: [String] = []
        while let c = peek() {
            // Le texte d'un `<<FIN` peut contenir n'importe quel guillemet : on le recopie tel quel.
            if c == "<", peek(1) == "<", peek(2) != "<" {
                out += "<<"; i += 2
                if peek() == "-" { out.append("-"); i += 1 }
                while peek() == " " { i += 1 }
                let from = i
                let end = try readWord()
                guard !end.isDynamic, !end.text.isEmpty else { throw Failure() }
                out += String(chars[from..<i])
                ends.append(end.text)
                continue
            }
            if Self.isNewline(c), !ends.isEmpty {
                out.append("\n"); i += 1
                for end in ends {
                    while true {
                        guard i < chars.count else { throw Failure() }
                        var line = ""
                        while let d = peek(), !Self.isNewline(d) { line.append(d); i += 1 }
                        out += line
                        if i < chars.count { out.append("\n"); i += 1 }
                        if line.drop(while: { $0 == "\t" }) == end { break }
                    }
                }
                ends = []
                continue
            }
            switch c {
            case "\\":
                out.append(c); i += 1
                if let d = peek() { out.append(d); i += 1 }
                continue
            case "'", "\"":
                out.append(c); i += 1
                while let d = peek(), d != c {
                    // `"$(echo ")")"` : trop imbriqué pour une lecture sûre.
                    if c == "\"", d == "`" || (d == "$" && peek(1) == "(") {
                        out.append(try readNestedQuote()); continue
                    }
                    out.append(d); i += 1
                    if c == "\"", d == "\\", let e = peek() { out.append(e); i += 1 }
                }
                guard peek() == c else { throw Failure() }
                out.append(c); i += 1
                continue
            case "#" where out.last.map({ $0.isWhitespace }) ?? true: throw Failure()
            case "(": depth += 1
            case ")":
                depth -= 1
                if depth == 0 { i += 1; return out }
            default: break
            }
            out.append(c); i += 1
        }
        throw Failure()
    }

    private mutating func readNestedQuote() throws -> String {
        guard peek() == "$" else { throw Failure() }
        i += 2
        return "$(" + (try readBalanced()) + ")"
    }
}
