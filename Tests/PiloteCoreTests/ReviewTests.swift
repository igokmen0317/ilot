import Foundation
import Testing
@testable import PiloteCore

@Suite("Demande à relire") struct ReviewTests {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    private func review(_ tool: String, _ input: [String: JSONValue]) -> Review {
        Review(Request(id: 1, session: "s", tool: tool, input: .object(input), directory: box.project, since: Date()), project: box.project)
    }
    private func marks(_ r: Review) -> [String] {
        r.lines.map { ($0.kind == .added ? "+" : $0.kind == .removed ? "-" : " ") + $0.text }
    }

    @Test("commande montrée en entier, même très longue") func whole() {
        let command = (0..<5_000).map { "echo ligne \($0)" }.joined(separator: "\n")
        #expect(review("Bash", ["command": .string(command)]).lines.map(\.text).joined(separator: "\n") == command)
        let long = "echo " + String(repeating: "é", count: 200_000) + " ; rm x"
        let r = review("Bash", ["command": .string(long)])
        #expect(r.lines.map(\.text) == [long] && r.level == .risky)
    }

    @Test("caractères invisibles ou trompeurs : montrés") func invisible() {
        let r = review("Bash", ["command": .string("ls \u{202E}x\u{200B}\u{1B}[2K\r")])
        #expect(r.lines.map(\.text) == ["ls ⟨U+202E⟩x⟨U+200B⟩⟨U+001B⟩[2K⟨U+000D⟩"])
        #expect(r.level >= .toCheck && r.notes.contains { $0.contains("invisibles") })
        #expect(review("Bash", ["command": .string("echo 'é 👍 日本'\tb")]).notes.isEmpty)
    }

    @Test("suppression : nombre et taille annoncés d'abord") func deletion() {
        let r = review("Bash", ["command": .string("rm -rf src")])
        #expect(r.level == .risky && r.summary == "Supprime src" && r.reasons.first?.hasPrefix("2 fichiers") == true)
    }

    @Test("modification : diff") func edit() {
        #expect(marks(review("Edit", ["file_path": .string("a"), "old_string": .string("un\ndeux\ntrois"), "new_string": .string("un\n2\ntrois")])) == [" un", "-deux", "+2", " trois"])
        let all = review("Edit", ["file_path": .string("a"), "old_string": .string("a"), "new_string": .string("b"), "replace_all": .bool(true)])
        #expect(all.notes == ["Remplace toutes les occurrences"])
    }

    @Test("écriture : comparée au fichier actuel") func write() throws {
        let path = box.project + "/note.txt"
        #expect(review("Write", ["file_path": .string(path), "content": .string("a\nb\n")]).notes == ["Nouveau fichier"])
        try (1...20).map(String.init).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        let r = review("Write", ["file_path": .string(path), "content": .string((1...20).map { $0 == 10 ? "dix" : "\($0)" }.joined(separator: "\n"))])
        #expect(marks(r) == [" ··· 7 lignes sans changement", " 8", " 9", "-10", "+dix", " 11", " 12", " ··· 8 lignes sans changement"])
        #expect(r.notes == ["Remplace un fichier existant"])
        #expect(try String(contentsOfFile: path, encoding: .utf8).hasPrefix("1\n2"))
    }

    @Test("outil inconnu : tout son contenu") func other() {
        let r = review("mcp__x__envoyer", ["a": .string("b"), "n": .number(2)])
        #expect(r.level == .toCheck && r.lines.map(\.text) == ["{", "  \"a\" : \"b\",", "  \"n\" : 2", "}"])
    }
}

@Suite("Lien vers la conversation") struct LinkTests {
    private func link(_ source: Source, _ session: String = "7c13-ab", dir: String = "/Users/moi/projet", host: String? = nil,
                      inApp: String? = nil, tty: String? = nil) -> SessionLink {
        SessionLink(source: source, session: session, directory: dir, host: host, hostSession: inApp, terminal: tty)
    }

    @Test("app Claude, VS Code, Terminal") func known() {
        #expect(link(.claudeApp, inApp: "local_eb4a-1") == .claudeApp(URL(string: "claude://claude.ai/epitaxy/local_eb4a-1")!))
        #expect(link(.vsCode, host: "com.microsoft.VSCode") == .vsCode(folder: "/Users/moi/projet", URL(string: "vscode://anthropic.claude-code/open?session=7c13-ab")!))
        guard case .tab(let script) = link(.terminal, host: "com.apple.Terminal", tty: "/dev/ttys003") else { Issue.record("onglet attendu"); return }
        #expect(script.contains("tty of t is \"/dev/ttys003\""))
    }

    @Test("onglet Code reconnu, conversation gardée") func pages() {
        #expect(ClaudePage.isCode("https://claude.ai/epitaxy/local_a-1", hooked: false))
        #expect(!ClaudePage.isCode("https://claude.ai/chat/7c13", hooked: true))
        #expect(!ClaudePage.isCode("https://claude.ai/new", hooked: false))
        #expect(ClaudePage.isCode("https://claude.ai/autre", hooked: true))
    }

    @Test("identifiant douteux ou absent : l'app seulement") func unsafe() {
        for id in ["local_a/../new?q=x", "autre", "local_é", ""] { #expect(link(.claudeApp, inApp: id) == .app) }
        #expect(link(.claudeApp) == .app)
        #expect(link(.vsCode, "a&prompt=x", host: "com.microsoft.VSCode") == .app)
        #expect(link(.vsCode, host: "autre.editeur") == .app)
        #expect(link(.terminal, host: "com.apple.Terminal", tty: "/dev/ttys003\" then beep") == .app)
        #expect(link(.terminal, host: "com.apple.Terminal") == .app)
    }
}
