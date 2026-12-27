import Foundation

/// Tout ce qu'il faut montrer avant de répondre à une demande.
/// Lit le disque (chemins, fichiers à supprimer, fichier à modifier) : à préparer hors du fil principal.
public struct Review: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public enum Kind: Sendable { case plain, added, removed }
        public var kind: Kind
        public var text: String
    }

    public var level: RiskLevel
    public var summary: String
    public var reasons: [String]
    /// Contenu exact, jamais coupé.
    public var lines: [Line]
    /// Ce que le contenu ne dit pas : fichier remplacé, caractères invisibles…
    public var notes: [String] = []

    public init(_ request: Request, project: String) {
        let risk = RiskAnalyzer(project: project).assess(request)
        level = risk.level
        summary = Self.visible(risk.summary)
        reasons = risk.reasons.map(Self.visible)
        if let deletion = risk.deletion { reasons.insert(DeletionReport.measure(deletion).summary, at: 0) }
        var hidden = false
        (lines, notes) = Self.content(request)
        for i in lines.indices {
            let text = Self.visible(lines[i].text)
            if text != lines[i].text { hidden = true }
            lines[i].text = text
        }
        if hidden {
            notes.append("Contient des caractères invisibles, montrés entre ⟨ ⟩")
            level = max(level, .toCheck)
        }
    }

    /// Un caractère invisible ou qui inverse le sens de lecture pourrait cacher une partie de la commande.
    static func visible(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            let hides: Bool
            switch c.properties.generalCategory {
            case .control: hides = c != "\n" && c != "\t"
            case .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: hides = c != "\u{200D}"
            case .spaceSeparator: hides = c != " " && c != "\u{A0}" && c != "\u{202F}"
            default: hides = false
            }
            if hides { result.append(contentsOf: "⟨\(String(format: "U+%04X", c.value))⟩".unicodeScalars) } else { result.append(c) }
        }
        return String(result)
    }

    private static func split(_ text: String, _ kind: Line.Kind = .plain) -> [Line] {
        var lines = text.components(separatedBy: "\n")
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        return lines.map { Line(kind: kind, text: $0) }
    }

    private static func content(_ r: Request) -> ([Line], [String]) {
        let input = r.input
        switch r.tool {
        case "Bash":
            guard let command = input["command"]?.string else { break }
            var notes: [String] = []
            if input["run_in_background"] == .bool(true) { notes.append("Continue en arrière-plan") }
            return (split(command), notes)
        case "Edit":
            guard let old = input["old_string"]?.string, let new = input["new_string"]?.string else { break }
            return (diff(old, new), input["replace_all"] == .bool(true) ? ["Remplace toutes les occurrences"] : [])
        case "MultiEdit":
            guard case .array(let edits)? = input["edits"] else { break }
            var lines: [Line] = []
            for e in edits {
                guard let old = e["old_string"]?.string, let new = e["new_string"]?.string else { return (split(pretty(input)), []) }
                if !lines.isEmpty { lines.append(Line(kind: .plain, text: "···")) }
                lines += diff(old, new)
            }
            return (lines, [])
        case "Write":
            guard let new = input["content"]?.string, let path = input["file_path"]?.string else { break }
            let full = path.hasPrefix("/") ? path : r.directory + "/" + path
            guard FileManager.default.fileExists(atPath: full) else { return (split(new, .added), ["Nouveau fichier"]) }
            var info = stat()
            guard stat(full, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 1_000_000,
                  let old = try? String(contentsOfFile: full, encoding: .utf8) else {
                return (split(new, .added), ["Remplace un fichier existant, que Pilote ne peut pas comparer"])
            }
            return old == new ? (split(new), ["Contenu identique au fichier actuel"]) : (diff(old, new, context: 2), ["Remplace un fichier existant"])
        case "NotebookEdit":
            guard let source = input["new_source"]?.string else { break }
            return (split(source, .added), input["edit_mode"]?.string == "delete" ? ["Supprime une cellule"] : [])
        default: break
        }
        return (split(pretty(input)), [])
    }

    private static func pretty(_ input: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(input)).map { String(decoding: $0, as: UTF8.self) } ?? "Contenu illisible"
    }

    /// Lignes retirées puis ajoutées. `context` : lignes inchangées gardées autour ; nil pour toutes.
    static func diff(_ old: String, _ new: String, context: Int? = nil) -> [Line] {
        let a = split(old).map(\.text), b = split(new).map(\.text)
        // Le calcul exact est trop long sur de gros fichiers : tout l'ancien, puis tout le nouveau.
        guard a.count * b.count <= 4_000_000 else { return split(old, .removed) + split(new, .added) }
        var gone = Set<Int>(), come = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case .remove(let i, _, _): gone.insert(i)
            case .insert(let i, _, _): come.insert(i)
            }
        }
        var lines: [Line] = [], i = 0, k = 0
        while i < a.count || k < b.count {
            if gone.contains(i) { lines.append(Line(kind: .removed, text: a[i])); i += 1 }
            else if come.contains(k) { lines.append(Line(kind: .added, text: b[k])); k += 1 }
            else { lines.append(Line(kind: .plain, text: a[i])); i += 1; k += 1 }
        }
        // Seule la fin de fichier diffère.
        if gone.isEmpty, come.isEmpty, old != new { lines.append(Line(kind: .added, text: "(retour à la ligne final modifié)")) }
        guard let context else { return lines }
        var keep = Set<Int>()
        for n in lines.indices where lines[n].kind != .plain { keep.formUnion(max(0, n - context)...min(lines.count - 1, n + context)) }
        var result: [Line] = [], skipped = 0
        for n in lines.indices {
            if keep.contains(n) {
                if skipped > 0 { result.append(Line(kind: .plain, text: "··· \(skipped) ligne\(skipped > 1 ? "s" : "") sans changement")) }
                skipped = 0
                result.append(lines[n])
            } else { skipped += 1 }
        }
        if skipped > 0 { result.append(Line(kind: .plain, text: "··· \(skipped) ligne\(skipped > 1 ? "s" : "") sans changement")) }
        return result
    }
}
