import Foundation
import Testing
@testable import PiloteCore

// Faux secrets, assemblés ici pour ne pas alerter les outils qui cherchent de vraies clés.
private let github = "gh" + "p_" + String(repeating: "a1B2", count: 9)
private let aws = "AK" + "IA" + "ABCDEFGHIJKLMNOP"

@Suite("Secrets masqués") struct SecretsTests {
    @Test("secret caché, le reste lisible", arguments: [
        ("PASSWORD=hunter22 npm start", "PASSWORD=••• npm start"),
        ("export DB_PASSWORD='mot de passe' && ls", "export DB_PASSWORD=••• && ls"),
        ("API_TOKEN=\"a\\\"b c\" ./x", "API_TOKEN=••• ./x"),
        ("SECRET=ab'cd ef'gh ls", "SECRET=••• ls"),
        ("MDP_PASS=hunter22 ls", "MDP_PASS=••• ls"),
        ("curl -H 'Authorization: Bearer abc.def-123' https://x.fr", "curl -H 'Authorization: Bearer •••' https://x.fr"),
        ("curl -H \"Cookie: sid=abc; b=2\" https://x.fr", "curl -H \"Cookie: •••\" https://x.fr"),
        ("curl -u moi:hunter22 https://x.fr", "curl -u moi:••• https://x.fr"),
        ("git clone https://moi:hunter22@github.com/a/b", "git clone https://moi:•••@github.com/a/b"),
        ("curl 'https://x.fr/a?token=abc123&page=2'", "curl 'https://x.fr/a?token=•••&page=2'"),
        (#"curl -d '{"password":"hunter22","nom":"a"}' x.fr"#, #"curl -d '{"password":•••,"nom":"a"}' x.fr"#),
        ("outil --api-key abc123 --verbose", "outil --api-key ••• --verbose"),
        ("outil --db-password=abc123 -v", "outil --db-password=••• -v"),
        ("mysql -u root -phunter22 base", "mysql -u root -p••• base"),
        ("docker login -u moi -p hunter22 x.fr", "docker login -u moi -p ••• x.fr"),
        ("echo \(github) | gh auth login", "echo ••• | gh auth login"),
        ("aws configure set a \(aws)", "aws configure set a •••"),
        ("echo 'aB3dE6gH9jK2mN5pQ8sT1vW4yZ7bC0eF'", "echo '•••'"),
        ("echo '-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----' > k", "echo '•••' > k"),
    ]) func hidden(text: String, expected: String) { #expect(Secrets.mask(text) == expected) }

    @Test("rien à cacher : texte inchangé", arguments: [
        "npm run build", "git show 308abc7456793fd4df1507c5f059b55de0000332", "rm -rf node_modules/.cache",
        "echo $TOKEN", "TOKEN=$GH_TOKEN gh pr list", "TOKEN=\"${GH_TOKEN}\" ls", "TOKEN=$(gh auth token) ls",
        "docker login --password-stdin -u moi", "PWD=/tmp/x ls", "mkdir -p src/a", "git log --author=moi", "sort -u fichier",
        "curl https://x.fr:8080/a", "cat src/tokenizer.swift",
    ]) func untouched(text: String) { #expect(Secrets.mask(text) == text) }

    @Test("secret reconnu dans la commande : caché aussi dans la phrase") func across() {
        #expect(Secrets.mask(["Lance hunter22", "PASSWORD=hunter22 x"]) == ["Lance •••", "PASSWORD=••• x"])
    }

    @Test("texte énorme ou répétitif : réponse rapide, sans plantage") func huge() {
        let start = Date()
        for piece in ["a", "a-", "é", "\"", "'", "\\", "token=", "://a:", "-p ", "mysql ", "aB3-", "--pass-"] {
            _ = Secrets.mask(String(repeating: piece, count: 200_000))
        }
        #expect(Date().timeIntervalSince(start) < 20)
        let long = "PASSWORD='" + String(repeating: "x y", count: 6_000) + "' ls"
        #expect(Secrets.mask(long) == "PASSWORD=••• ls")
    }
}

@Suite("Journal") struct JournalTests {
    private func request(_ id: Int, _ tool: String = "Bash", _ input: [String: JSONValue] = ["command": .string("ls")]) -> Request {
        Request(id: id, session: "s", tool: tool, input: .object(input), directory: "/tmp", since: Date(timeIntervalSince1970: Double(id)))
    }
    private func entry(_ id: Int) -> JournalEntry { JournalEntry(request(id), project: "p", source: "Terminal", link: .app, host: nil) }
    private func closed(_ id: Int, _ outcome: ClosedRequest.Outcome) -> [ClosedRequest] {
        [ClosedRequest(request: request(id), outcome: outcome, date: Date(timeIntervalSince1970: 100))]
    }

    @Test("une réponse envoyée n'est dite appliquée qu'avec une preuve") func proof() {
        func label(_ answer: Answer?, _ outcome: ClosedRequest.Outcome?) -> String {
            var e = entry(1); (e.answer, e.outcome) = (answer, outcome)
            return e.result.label
        }
        #expect(label(.allow, nil) == "Accord envoyé" && label(.allow, .ran) == "Accepté")
        #expect(label(.allow, .answeredElsewhere) == "Accord envoyé" && label(.allow, .sessionClosed) == "Accord envoyé")
        #expect(label(.deny, nil) == "Refus envoyé" && label(.deny, .answeredElsewhere) == "Refus envoyé")
        #expect(label(.deny, .ran) == "Accepté dans Claude" && label(.allow, .refusedElsewhere) == "Refusé dans Claude")
        #expect(label(nil, .ran) == "Accepté dans Claude" && label(nil, .answeredElsewhere) == "Répondu ailleurs")
    }

    @Test("une demande en attente n'apparaît pas ; la plus récente d'abord") func order() {
        var j = Journal()
        for i in 1...3 { j.open(entry(i)) }
        #expect(j.entries.isEmpty)
        j.answered(1, .allow)
        j.close(closed(3, .ran))
        #expect(j.entries.map(\.id) == [3, 1])
        j.close(closed(1, .ran))
        #expect(j.entries.last?.result.label == "Accepté" && j.entries.count == 2)
        j.clear()
        #expect(j.entries.isEmpty)
        // Celle qui attendait encore n'est pas perdue.
        j.close(closed(2, .ran))
        #expect(j.entries.map(\.id) == [2])
    }

    @Test("100 demandes au plus ; analyse arrivée après la fin") func limit() {
        var j = Journal()
        for i in 1...130 { j.open(entry(i)); j.close(closed(i, .ran)) }
        #expect(j.entries.count == 100 && j.entries.first?.id == 130 && j.entries.last?.id == 31)
        let text = JournalText(level: .risky, summary: "x", command: nil)
        j.describe(130, text); j.describe(1, text)
        #expect(j.entries.first?.text == text)
    }

    @Test("commande masquée et raccourcie, contenu d'un fichier jamais gardé") func kept() {
        func text(_ r: Request) -> JournalText { JournalText(r, Review(r, project: "/tmp")) }
        let bash = text(request(1, "Bash", ["command": .string("PASSWORD=hunter22 npm start\u{202E} " + String(repeating: "a ", count: 2_000))]))
        #expect(bash.command?.hasPrefix("PASSWORD=••• npm start⟨U+202E⟩") == true && bash.command?.count == JournalText.kept + 1)
        let write = text(request(2, "Write", ["file_path": .string("/tmp/a.txt"), "content": .string("CONTENU")]))
        #expect(write.command == nil && !write.summary.contains("CONTENU") && write.summary.contains("a.txt"))
    }
}
