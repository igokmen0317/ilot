import AppKit

/// Mode `--essai`, pour les tests : la vraie app, invisible, avec de vrais événements de souris envoyés
/// à sa seule fenêtre. Ne déplace pas le pointeur et n'ouvre aucune autre app.
@MainActor
final class Rehearsal {
    private(set) static var shared: Rehearsal?
    private let state: IslandState
    private let island: IslandController

    static func start(_ state: IslandState, _ island: IslandController) {
        setlinebuf(stdout)
        let test = Rehearsal(state, island)
        shared = test
        state.pinnedOpen = true
        island.panel.alphaValue = 0
        island.panel.ignoresMouseEvents = true
        Thread.detachNewThread {
            while let line = readLine() {
                DispatchQueue.main.async { MainActor.assumeIsolated { test.run(line.split(separator: " ").map(String.init)) } }
            }
        }
        test.say("prêt")
    }

    private init(_ state: IslandState, _ island: IslandController) { (self.state, self.island) = (state, island) }

    func say(_ text: String) { print(text) }

    private func run(_ words: [String]) {
        switch words.first {
        case "etat":
            let card = state.visibleCard
            say("etat ouvert=\(state.expanded) demande=\(card.map { "\($0.project)/\($0.source)/\($0.review?.level.name ?? "analyse")/\($0.canAnswer)" } ?? "aucune")"
                + " touches=\(state.offered.map { $0 == .accept ? "accepter" : "refuser" }.sorted().joined(separator: ","))"
                + " total=\(state.claude.cards.count) sessions=\(state.claude.sessions.map(\.label).joined(separator: ";"))")
        case "clic":
            // x et y depuis le coin haut gauche de l'îlot, puis durée d'appui.
            guard words.count > 2, let x = Double(words[1]), let y = Double(words[2]) else { return }
            mouse(.leftMouseDown, x, y)
            DispatchQueue.main.asyncAfter(deadline: .now() + (words.count > 3 ? Double(words[3]) ?? 0.05 : 0.05)) { self.mouse(.leftMouseUp, x, y) }
        case "touche": state.keys.simulate(words.last == "accepter" ? .accept : .deny)
        case "journal":
            say("journal " + state.claude.journal.map { "\($0.project)/\($0.source)/\($0.result.label)/\($0.text?.level.name ?? "?")/\($0.text?.command ?? $0.tool)" }.joined(separator: " ; "))
        case "voir-journal": state.claude.showsJournal = true
        case "onglet": if let tab = Tab(rawValue: words.last ?? "") { state.tab = tab }
        case "ouvre": state.open()
        case "ferme": state.expanded = false
        case "photo": if words.count > 1 { island.photo(to: words[1]); say("photo") }
        default: break
        }
    }

    private func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
        let panel = island.panel
        guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: panel.frame.height - y), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { return }
        panel.sendEvent(event)
    }
}
