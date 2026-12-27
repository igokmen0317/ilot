import Foundation
import Testing
@testable import PiloteCore

/// Dossier personnel jetable, au chemin court : une prise locale est limitée à 103 caractères.
final class Home {
    let path = "/tmp/pilote-" + UUID().uuidString.prefix(8)
    var settings: String { path + "/.claude/settings.json" }
    var installer: HookInstaller { HookInstaller(home: path, hook: "/Applications/L'app.app/Contents/MacOS/pilote-hook") }

    init(_ json: String? = nil) throws {
        try FileManager.default.createDirectory(atPath: path + "/.claude", withIntermediateDirectories: true)
        if let json { try write(json) }
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }

    func write(_ json: String) throws { try Data(json.utf8).write(to: URL(fileURLWithPath: settings)) }
    var text: String? { FileManager.default.contents(atPath: settings).map { String(decoding: $0, as: UTF8.self) } }
    var others: [String] { (try? FileManager.default.contentsOfDirectory(atPath: path + "/.claude"))?.filter { $0 != "settings.json" } ?? [] }
}

@Suite("Message du hook") struct MessageTests {
    @Test("aucun message, réponse ni résultat n'est transmis") func privacy() throws {
        let json = #"{"hook_event_name":"PostToolUse","session_id":"s","cwd":"/x","tool_name":"Bash","tool_input":{"command":"ls"},"prompt":"SECRET","tool_response":"SECRET","message":"SECRET","last_assistant_message":"SECRET","transcript_path":"SECRET"}"#
        let data = try #require(HookMessage.encode(hook: Data(json.utf8), entrypoint: "cli", host: "a.b", process: 42, date: Date(timeIntervalSince1970: 5)))
        #expect(!String(decoding: data, as: UTF8.self).contains("SECRET"))
        let m = try #require(HookMessage(data: data))
        #expect(m.process == 42 && m.host == "a.b" && m.event.source == .terminal && m.event.date.timeIntervalSince1970 == 5)
        #expect(m.event.input?["command"]?.string == "ls")
    }

    @Test("les captures traversent le message sans changer", arguments: ["terminal-macos/parcours", "vs-code", "app-claude"])
    func captures(folder: String) throws {
        for url in try FileManager.default.contentsOfDirectory(at: Capture.root.appendingPathComponent(folder), includingPropertiesForKeys: nil) {
            let sheet = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let json = try JSONSerialization.data(withJSONObject: try #require(sheet["recu"])), date = Date(timeIntervalSince1970: 1)
            var direct = try #require(HookEvent(json: json, entrypoint: "cli", date: date))
            let sent = try #require(HookMessage.encode(hook: json, entrypoint: "cli", host: nil, process: nil, date: date))
            if ![.permissionRequest, .postToolUse, .postToolUseFailure].contains(direct.kind) { direct.input = nil }
            #expect(HookMessage(data: sent)?.event == direct)
        }
    }

    @Test("attend une réponse seulement pour une autorisation lisible") func waits() throws {
        func waits(_ event: String, _ tool: String, _ input: String?) throws -> Bool {
            let json = #"{"hook_event_name":"\#(event)","session_id":"s","tool_name":"\#(tool)"\#(input.map { #","tool_input":"# + $0 } ?? "")}"#
            let data = try #require(HookMessage.encode(hook: Data(json.utf8), entrypoint: nil, host: nil, hostSession: "local_a", process: nil, date: Date()))
            let m = try #require(HookMessage(data: data))
            #expect(m.hostSession == "local_a")
            return m.waits
        }
        #expect(try waits("PermissionRequest", "Bash", #"{"command":"ls"}"#))
        #expect(try !waits("PermissionRequest", "Bash", nil))
        #expect(try !waits("PermissionRequest", "AskUserQuestion", "{}"))
        #expect(try !waits("PermissionRequest", "ExitPlanMode", "{}"))
        #expect(try !waits("PreToolUse", "Bash", #"{"command":"ls"}"#))
        #expect(String(decoding: Answer.allow.decision, as: UTF8.self) == #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
        #expect(String(decoding: Answer.deny.decision, as: UTF8.self).contains(#""behavior":"deny""#))
    }

    @Test("message illisible : ignoré", arguments: ["", "x", "{}", #"{"v":2}"#, #"{"v":1,"date":1,"event":{}}"#])
    func broken(text: String) {
        #expect(HookMessage(data: Data(text.utf8)) == nil)
        #expect(HookMessage.encode(hook: Data(text.utf8), entrypoint: nil, host: nil, process: nil, date: Date()) == nil)
    }

    @Test("contenu énorme : l'événement passe sans lui") func huge() throws {
        let json = #"{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"Write","tool_input":{"content":""# + String(repeating: "a", count: 2_000_000) + #""}}"#
        let data = try #require(HookMessage.encode(hook: Data(json.utf8), entrypoint: nil, host: nil, process: nil, date: Date()))
        #expect(data.count < 1000 && HookMessage(data: data)?.event.kind == .permissionRequest)
    }
}

@Suite("Prise locale") struct SocketTests {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Data] = []
        func add(_ d: Data) { lock.withLock { list.append(d) } }
        var all: [Data] { lock.withLock { list } }
        func wait(_ n: Int) async throws { for _ in 0..<100 where all.count < n { try await Task.sleep(nanoseconds: 20_000_000) } }
    }

    @discardableResult static func send(_ data: Data, _ path: String) throws -> Bool {
        let fd = try #require(LocalSocket.connect(to: path))
        defer { close(fd) }
        return LocalSocket.send(data, on: fd, within: 1)
    }

    @MainActor final class Desk { var hook: PendingHook?; var gone = false }

    @Test("réponse transmise ; app fermée, muette ou hook parti : aucune décision") @MainActor func answers() async throws {
        let home = try Home(), path = LocalSocket.path(home: home.path), desk = Desk()
        let server = try SocketServer(path: path) { _, hook in DispatchQueue.main.async { MainActor.assumeIsolated { desk.hook = hook } } }
        defer { server.stop() }
        /// Joue le rôle du hook : envoie, puis attend dans un autre fil.
        func ask() async throws -> (Int32, Task<Answer?, Never>) {
            desk.hook = nil
            let fd = try #require(LocalSocket.connect(to: path))
            LocalSocket.send(Data("{}\n".utf8), on: fd, within: 1)
            for _ in 0..<100 where desk.hook == nil { try await Task.sleep(nanoseconds: 10_000_000) }
            return (fd, Task.detached { LocalSocket.answer(on: fd, shownWithin: 0.2) })
        }
        for answer in [Answer.allow, .deny] {
            let (fd, result) = try await ask()
            desk.hook?.hold { desk.gone = true }
            try await Task.sleep(nanoseconds: 300_000_000)
            #expect(desk.hook?.send(answer) == true)
            #expect(await result.value == answer)
            #expect(desk.hook?.send(.allow) == false, "une seule réponse")
            close(fd)
        }
        // Demande jamais affichée : le hook n'attend pas plus de 200 ms.
        let start = Date(), (mute, silent) = try await ask()
        #expect(await silent.value == nil && Date().timeIntervalSince(start) < 0.6)
        close(mute)
        // « Voir là-bas » : fermé sans décision.
        let (other, left) = try await ask()
        desk.hook?.hold {}
        desk.hook?.close()
        #expect(await left.value == nil)
        close(other)
        // Hook parti pendant l'attente.
        let (dead, _) = try await ask()
        desk.gone = false
        desk.hook?.hold { desk.gone = true }
        shutdown(dead, SHUT_RDWR); close(dead)
        for _ in 0..<100 where !desk.gone { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(desk.gone && desk.hook?.send(.allow) == false)
    }

    @Test("messages reçus dans l'ordre, dossier réservé, un seul serveur") func order() async throws {
        let home = try Home(), path = LocalSocket.path(home: home.path), box = Box()
        #expect(LocalSocket.connect(to: path) == nil)
        let server = try SocketServer(path: path) { data, _ in box.add(data) }
        for i in 0..<100 { try Self.send(Data("\(i)".utf8), path) }
        let big = Data(repeating: 65, count: 1_500_000)
        #expect(try Self.send(big, path))
        try await box.wait(101)
        #expect(box.all.dropLast().map { String(decoding: $0, as: UTF8.self) } == (0..<100).map(String.init))
        #expect(box.all.last == big)
        let mode = try FileManager.default.attributesOfItem(atPath: LocalSocket.folder(home: home.path))[.posixPermissions] as? Int
        #expect(mode == 0o700)
        #expect(throws: SocketServer.Failure.self) { try SocketServer(path: path) { _, _ in } }
        server.stop()
        #expect(LocalSocket.connect(to: path) == nil)
    }

    @Test("un client muet ne bloque pas les suivants") func silent() async throws {
        let home = try Home(), path = LocalSocket.path(home: home.path), box = Box()
        let server = try SocketServer(path: path) { data, _ in box.add(data) }
        defer { server.stop() }
        let mute = try #require(LocalSocket.connect(to: path))
        defer { close(mute) }
        try Self.send(Data("ok".utf8), path)
        try await box.wait(1)
        #expect(box.all == [Data("ok".utf8)])
    }

    @Test("prise abandonnée par une app tuée : remplacée ; lien à la place du dossier : refusé") func leftovers() throws {
        let home = try Home(), path = LocalSocket.path(home: home.path)
        try FileManager.default.createDirectory(atPath: LocalSocket.folder(home: home.path), withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: path))
        try SocketServer(path: path) { _, _ in }.stop()
        try FileManager.default.removeItem(atPath: LocalSocket.folder(home: home.path))
        try FileManager.default.createSymbolicLink(atPath: LocalSocket.folder(home: home.path), withDestinationPath: "/tmp")
        #expect(throws: SocketServer.Failure.self) { try SocketServer(path: path) { _, _ in } }
        #expect(throws: SocketServer.Failure.self) { try SocketServer(path: home.path + "/" + String(repeating: "a", count: 100) + "/s") { _, _ in } }
    }
}

@Suite("Commande lancée par Claude") struct ProcessTests {
    @Test("reconnue à son texte exact, après la demande seulement") func running() throws {
        let command = "sleep 5; echo 'a' \"b\"", quoted = command.replacingOccurrences(of: "'", with: "'\"'\"'")
        let before = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", "true && eval '\(quoted)' < /dev/null && pwd -P >| /dev/null"]
        try p.run()
        defer { p.terminate() }
        usleep(200_000)
        let me = getpid()
        #expect(Processes.isRunning(command, under: me, since: before))
        #expect(!Processes.isRunning("sleep 5", under: me, since: before))
        #expect(!Processes.isRunning(command, under: me, since: Date()))
        #expect(!Processes.isRunning(command, under: 1, since: before))
    }
}

@Suite("Installation des hooks") struct InstallerTests {
    static let originals = [
        "{\n  \"theme\": \"dark\",\n  \"model\": \"opus\"\n}\n",
        "{\n  \"theme\": \"dark\",\n  \"model\": \"opus\"\n}",
        "{\n    \"b\": 1.50,\n    \"a\": \"\\u00e9 \\/ é\"\n}\n",
        "{\"z\":1,\"hooks\":{\"Stop\":[{\"matcher\":\"\",\"hooks\":[{\"type\":\"command\",\"command\":\"echo a/b\"}]}]},\"a\":[ ]}",
        "{\n  \"hooks\": {},\n  \"x\": null\n}\n", "{ \"hooks\" : { \"Stop\" : [ ] } }", "{}", "{}\n",
    ]

    @Test("installer puis désinstaller rend le fichier à l'octet près", arguments: originals) func roundTrip(original: String) throws {
        let home = try Home(original), i = home.installer
        #expect(i.status == .absent)
        let plan = try i.plan(adding: true)
        #expect(home.text == original, "rien n'est écrit avant l'accord")
        let backup = try #require(try i.apply(plan))
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
        #expect(i.status == .installed)
        #expect(try i.plan(adding: true).isEmpty)
        try i.apply(try i.plan(adding: false))
        #expect(home.text == original)
        #expect(i.status == .absent)
        #expect(try i.plan(adding: false).isEmpty)
    }

    @Test("sans fichier : créé, puis retiré") func noFile() throws {
        let home = try Home(), i = home.installer
        try i.apply(try i.plan(adding: true))
        #expect(i.status == .installed)
        try i.apply(try i.plan(adding: false))
        #expect(home.text == nil && home.others.isEmpty == false)
    }

    @Test("réglage changé entre l'installation et la désinstallation : conservé") func changedLater() throws {
        let home = try Home(Self.originals[0]), i = home.installer
        try i.apply(try i.plan(adding: true))
        try home.write(try #require(home.text).replacingOccurrences(of: "\"dark\"", with: "\"light\""))
        #expect(i.status == .installed)
        try i.apply(try i.plan(adding: false))
        #expect(home.text == Self.originals[0].replacingOccurrences(of: "dark", with: "light"))
    }

    @Test("changement pendant la relecture : rien n'est écrasé") func race() throws {
        let home = try Home("{}"), i = home.installer, plan = try i.plan(adding: true)
        try home.write("{\"a\": 1}")
        #expect(throws: HookInstaller.Failure.self) { try i.apply(plan) }
        #expect(home.text == "{\"a\": 1}" && home.others.isEmpty)
    }

    @Test("forme inattendue : intacte", arguments: ["{ cassé", "[]", "{\"hooks\": []}", "{\"hooks\": {\"Stop\": 3}}", "{\"a\": 1 // non\n}", ""])
    func unreadable(text: String) throws {
        let home = try Home(text)
        #expect(throws: HookInstaller.Failure.self) { try home.installer.plan(adding: true) }
        #expect(home.text == text)
    }

    @Test("anciens hooks d'Îlot remplacés, ceux de la personne gardés à leur place") func upgrade() throws {
        let old = "[ -x '/Applications/Ilot.app/Contents/MacOS/Ilot' ] && '/Applications/Ilot.app/Contents/MacOS/Ilot' --claude-hook || true"
        let home = try Home("{\"hooks\":{\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"echo a\"},{\"type\":\"command\",\"command\":\"\(old)\"}]}],\"PreToolUse\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"\(old)\"}]}]}}")
        let i = home.installer
        #expect(i.status == .outdated)
        let plan = try i.plan(adding: true)
        #expect(plan.removed == 2 && plan.added == 12)
        try i.apply(plan)
        let text = try #require(home.text)
        #expect(i.status == .installed && !text.contains("--claude-hook") && text.contains("echo a"))
        try i.apply(try i.plan(adding: false))
        #expect(home.text?.contains("pilote-hook") == false && home.text?.contains("echo a") == true)
    }

    @Test("lien symbolique suivi, permissions gardées") func link() throws {
        let home = try Home(), real = home.path + "/dotfiles.json"
        try Data("{}".utf8).write(to: URL(fileURLWithPath: real))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real)
        try FileManager.default.createSymbolicLink(atPath: home.settings, withDestinationPath: real)
        try home.installer.apply(try home.installer.plan(adding: true))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: home.settings) == real)
        #expect(try FileManager.default.attributesOfItem(atPath: real)[.posixPermissions] as? Int == 0o600)
        #expect(home.installer.status == .installed)
    }

    @Test("le détail montré ne contient que des ajouts") func diff() throws {
        let home = try Home(Self.originals[0]), lines = try home.installer.plan(adding: true).diff.components(separatedBy: "\n")
        #expect(lines.contains("    \"theme\": \"dark\","))
        // Seule la virgule après le dernier réglage change une ligne existante.
        #expect(lines.filter { $0.hasPrefix("-") } == ["-   \"model\": \"opus\""])
    }
}
