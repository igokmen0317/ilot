import Foundation
import Testing
@testable import PiloteCore

/// Vrais JSON de l'étape 0, dans l'ordre où Claude Code les a envoyés.
struct Capture {
    var event: HookEvent
    var issue: String

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("pilote/etape0/captures")

    static func load(_ folder: String) throws -> [Capture] {
        let urls = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
        return try urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
            let sheet = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let json = try JSONSerialization.data(withJSONObject: try #require(sheet["recu"]))
            let entry = (sheet["environnement"] as? [String: String])?["CLAUDE_CODE_ENTRYPOINT"]
            let start = try #require(sheet["debut"] as? Double)
            let event = try #require(HookEvent(json: json, entrypoint: entry, date: Date(timeIntervalSince1970: start)))
            return Capture(event: event, issue: sheet["issue"] as? String ?? "")
        }
    }
}

struct Replay {
    var state = PilotState()
    var closed: [ClosedRequest] = []

    init(_ folder: String) throws { for c in try Capture.load(folder) { closed += state.receive(c.event) } }

    var story: [String] {
        closed.map { "\($0.request.input["command"]?.string ?? $0.request.tool) : \($0.outcome.rawValue)" }
    }
}

@Suite("Captures de l'étape 0") struct CaptureTests {
    @Test("chaque source est reconnue", arguments: [
        ("terminal-linux/parcours", Source.terminal), ("terminal-macos/parcours", .terminal), ("vs-code", .vsCode), ("app-claude", .claudeApp)])
    func source(folder: String, expected: Source) throws {
        #expect(try Capture.load(folder).allSatisfy { $0.event.source == expected })
    }

    @Test("terminal : parcours complet", arguments: ["terminal-linux/parcours", "terminal-macos/parcours"])
    func terminal(folder: String) throws {
        let r = try Replay(folder)
        #expect(r.state.requests.isEmpty)
        #expect(r.state.sessions.isEmpty)
        #expect(r.story == ["touch a-repondre.txt : ran", "touch b-accepter.txt : ran", "touch c-refuser.txt : answeredElsewhere",
                            "Write : ran", "AskUserQuestion : ran"])
    }

    @Test("refus dans le terminal", arguments: ["terminal-linux/refuse_la_bas", "terminal-macos/refuse_la_bas"])
    func refusal(folder: String) throws {
        let r = try Replay(folder)
        #expect(r.closed.map(\.outcome) == [.refusedElsewhere])
        #expect(r.state.requests.isEmpty)
        #expect(r.state.sessions.values.map(\.activity) == [.idle])
    }

    @Test("VS Code : un refus avec commentaire n'envoie rien, la demande est quand même retirée")
    func vsCode() throws {
        let r = try Replay("vs-code")
        #expect(r.state.requests.isEmpty)
        #expect(r.story == [
            "touch a-repondre.txt : ran", "touch b-accepter.txt : ran", "touch c-refuser.txt : answeredElsewhere", "Write : interrupted",
            "touch a-repondre.txt : answeredElsewhere", "touch b-accepter.txt : answeredElsewhere",
            "touch a-repondre.txt : answeredElsewhere", "touch b-accepter.txt : answeredElsewhere",
            "touch c-refuser.txt : answeredElsewhere", "Write : answeredElsewhere", "AskUserQuestion : ran",
            "touch b-accepter.txt && sleep 6 : ran", "touch e-refuser.txt : refusedElsewhere", "touch d-attendre.txt : ran"])
    }

    @Test("app Claude : trois sessions") func claudeApp() throws {
        let r = try Replay("app-claude")
        #expect(r.state.requests.isEmpty)
        #expect(r.state.sessions.count == 3)
        #expect(r.story == [
            "touch a-repondre.txt : ran", "AskUserQuestion : ran",
            "touch b-accepter.txt : ran", "touch c-refuser.txt : answeredElsewhere", "touch d-attendre.txt : ran",
            "touch b-accepter.txt && sleep 6 : ran", "touch e-refuser.txt : refusedElsewhere",
            "touch d-attendre.txt : ran", "touch f-accepter.txt && sleep 6 : ran"])
    }

    @Test("une demande n'est jamais retirée avant la réponse", arguments: ["terminal-macos/parcours", "vs-code", "app-claude"])
    func neverEarly(folder: String) throws {
        // Tant que l'outil n'a pas tourné et qu'aucun autre événement de fin n'arrive, la demande reste affichée.
        var state = PilotState()
        for c in try Capture.load(folder) {
            state.receive(c.event)
            if c.event.kind == .permissionRequest {
                #expect(state.requests.last?.input == c.event.input)
                #expect(state.requests.last?.doubtful == false)
                #expect(state.waitingCount == 1)
            }
            if c.event.kind == .notification { #expect(state.requests.count == 1) }
        }
    }

    @Test("les captures ne contiennent rien de personnel") func privacy() throws {
        let files = try #require(FileManager.default.enumerator(at: Capture.root, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "json" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let users = text.matches(of: #//Users/(\w+)/#).map { String($0.1) }.filter { $0 != "moi" && $0 != "runner" }
            #expect(users.isEmpty && !text.contains("sk-ant") && !text.contains("@gmail"), "\(url.lastPathComponent)")
        }
    }
}
