import Foundation
import Testing
@testable import PiloteCore

private func event(_ kind: HookEvent.Kind, _ session: String = "s1", at t: Double = 0, tool: String? = nil, command: String? = nil,
                   agent: String? = nil, extra: [String: Any] = [:], entry: String? = "cli") -> HookEvent {
    var o: [String: Any] = ["hook_event_name": kind.rawValue, "session_id": session, "cwd": "/Users/moi/projet"]
    o["tool_name"] = tool ?? (command == nil ? nil : "Bash")
    if let command { o["tool_input"] = ["command": command] }
    o["agent_id"] = agent
    o.merge(extra) { $1 }
    return HookEvent(json: try! JSONSerialization.data(withJSONObject: o), entrypoint: entry, date: Date(timeIntervalSince1970: t))!
}

@Suite("État des sessions") struct StateTests {
    @Test("JSON illisible ou inconnu : ignoré", arguments: [
        "", "{", "[]", "null", #"{"hook_event_name":"Stop"}"#, #"{"hook_event_name":"Nouveau","session_id":"a"}"#, #"{"hook_event_name":"Stop","session_id":""}"#])
    func unreadable(text: String) { #expect(HookEvent(json: Data(text.utf8), entrypoint: nil, date: Date()) == nil) }

    @Test("source inconnue : « Claude Code », sans deviner") func unknownSource() {
        #expect(Source(entrypoint: nil).name == "Claude Code")
        #expect(Source(entrypoint: "sdk-py").name == "Claude Code")
        #expect(Source(entrypoint: "claude-vscode").name == "VS Code")
    }

    @Test("deux sessions en même temps : chacune garde sa demande") func twoSessions() {
        var s = PilotState()
        s.receive(event(.permissionRequest, "vscode", at: 1, command: "touch x", entry: "claude-vscode"))
        s.receive(event(.permissionRequest, "terminal", at: 2, command: "touch x"))
        #expect(s.requests.map(\.session) == ["vscode", "terminal"])
        #expect(s.waitingCount == 2 && s.workingCount == 0)
        // Même commande, autre session : seule la bonne demande est retirée.
        let closed = s.receive(event(.postToolUse, "terminal", at: 5, command: "touch x"))
        #expect(closed.map(\.request.session) == ["terminal"] && closed[0].waited == 3)
        #expect(s.requests.map(\.session) == ["vscode"])
        s.receive(event(.interrupt, "terminal", at: 6, extra: ["reason": "stop"]))
        #expect(s.requests.count == 1)
    }

    @Test("outils en parallèle : un doute ne retire pas la demande") func parallel() {
        var s = PilotState()
        s.receive(event(.permissionRequest, command: "a"))
        s.receive(event(.preToolUse, command: "b"))
        #expect(s.requests.map(\.doubtful) == [true])
        #expect(s.waitingCount == 0 && s.workingCount == 1)
        #expect(s.receive(event(.postToolUse, command: "b")).isEmpty)
        #expect(s.receive(event(.postToolUse, command: "a")).map(\.outcome) == [.ran])
    }

    @Test("deux demandes annoncées avant la première réponse : les deux restent") func twoRequests() {
        var s = PilotState()
        s.receive(event(.preToolUse, command: "a"))
        s.receive(event(.preToolUse, command: "b"))
        s.receive(event(.permissionRequest, command: "a"))
        s.receive(event(.permissionRequest, command: "b"))
        #expect(s.requests.count == 2)
        #expect(Set(s.requests.map(\.id)).count == 2)
    }

    @Test("sous-agent : sa demande compte, ses autres événements non") func agents() {
        var s = PilotState()
        s.receive(event(.stop))
        s.receive(event(.permissionRequest, command: "a", agent: "x"))
        #expect(s.waitingCount == 1)
        s.receive(event(.preToolUse, command: "z", agent: "y"))
        s.receive(event(.preToolUse, command: "z"))
        #expect(s.requests.map(\.doubtful) == [false])
        s.receive(event(.postToolUse, command: "a", agent: "x"))
        #expect(s.requests.isEmpty)
    }

    @Test("activité d'une session") func activity() {
        var s = PilotState()
        func now() -> Session.Activity? { s.sessions["s1"]?.activity }
        s.receive(event(.sessionStart, at: 1, extra: ["source": "startup"])); #expect(now() == .idle)
        s.receive(event(.userPromptSubmit, at: 2)); #expect(now() == .working)
        s.receive(event(.preToolUse, at: 3, command: "ls")); #expect(s.sessions["s1"]?.tool == "Bash" && s.sessions["s1"]?.since.timeIntervalSince1970 == 2)
        s.receive(event(.sessionStart, at: 4, extra: ["source": "compact"])); #expect(now() == .working)
        s.receive(event(.postToolUse, at: 5, command: "ls")); #expect(s.sessions["s1"]?.tool == nil)
        s.receive(event(.stop, at: 6)); #expect(now() == .done)
        s.receive(event(.notification, at: 7, extra: ["notification_type": "idle_prompt"])); #expect(now() == .done)
        s.receive(event(.stopFailure, at: 8)); #expect(now() == .failed)
        s.receive(event(.permissionRequest, at: 9, command: "a"))
        #expect(s.receive(event(.sessionEnd, at: 10)).map(\.outcome) == [.sessionClosed])
        #expect(s.sessions.isEmpty)
    }

    @Test("questions et plans : signalés comme tels") func kinds() {
        var s = PilotState()
        s.receive(event(.permissionRequest, "a", tool: "AskUserQuestion"))
        s.receive(event(.permissionRequest, "b", tool: "ExitPlanMode"))
        s.receive(event(.permissionRequest, "c", command: "ls"))
        #expect(s.requests.map(\.kind) == [.question, .plan, .permission])
    }
}
