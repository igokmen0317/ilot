import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let state = IslandState()
    private var island: IslandController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        island = IslandController(state: state)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Îlot")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item

        // --demo [accueil|claude|calendrier|etagere|presse] : contenu factice et îlot ouvert, pour les captures.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--demo") {
            state.loadDemo(tab: args.count > i + 1 ? args[i + 1] : nil)
            if let k = args.firstIndex(of: "--demande"), args.count > k + 1 { state.claude.loadDemoRequest(args[k + 1]) }
            if let k = args.firstIndex(of: "--photo"), args.count > k + 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [island] in
                    island?.photo(to: args[k + 1])
                    NSApp.terminate(nil)
                }
            }
        } else if args.contains("--essai"), let island {
            Rehearsal.start(state, island)
        } else {
            state.memory.start()
            if !UserDefaults.standard.bool(forKey: "dejaLance") {
                // Premier lancement : on montre où se trouve l'îlot.
                UserDefaults.standard.set(true, forKey: "dejaLance")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.state.open(hold: 5) }
            }
        }
        #if DEBUG
        // --simuler-memoire normale|elevee|critique
        if let i = args.firstIndex(of: "--simuler-memoire"), args.count > i + 1 {
            let levels: [String: MemoryPressure] = ["normale": .normal, "elevee": .elevated, "critique": .critical]
            if let level = levels[args[i + 1]] { state.memory.simulate(level) }
        }
        #endif
    }

    /// Rouvrir l'app depuis le Finder ou Spotlight montre l'îlot.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        state.open(hold: 3)
        return false
    }

    // Le menu est reconstruit à chaque ouverture pour refléter l'état courant.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(to: menu, "Ouvrir l'îlot", #selector(openIsland), on: false)
        menu.addItem(.separator())
        add(to: menu, "Lancer à l'ouverture de session", #selector(toggleLogin),
            on: SMAppService.mainApp.status == .enabled)
        add(to: menu, state.claude.status == .outdated ? "Mettre à jour le suivi de Claude Code…" : "Suivre Claude Code…", #selector(toggleClaude), on: state.claude.installed)
        add(to: menu, "Ouvrir l'îlot à chaque demande", #selector(toggleOpening), on: state.opensForRequests)
        add(to: menu, "Suivre l'app Claude", #selector(toggleClaudeApp), on: state.claude.app.enabled)
        if state.claude.app.enabled {
            add(to: menu, "Copier le diagnostic de l'app Claude", #selector(copyReport), on: false)
        }
        if state.claude.t3.available {
            add(to: menu, "Suivre T3 Code", #selector(toggleT3), on: state.claude.t3.enabled)
        }
        add(to: menu, "Alerte mémoire", #selector(toggleMemory), on: state.memory.enabled)
        add(to: menu, "Historique du presse-papiers", #selector(toggleClipboard), on: state.clipboard.enabled)
        add(to: menu, "Effacer l'historique", #selector(clearClipboard), on: false)
        #if DEBUG
        let levels = NSMenu()
        for level in [MemoryPressure.normal, .elevated, .critical] {
            add(to: levels, level.label, #selector(simulateMemory), on: state.memory.level == level)
            levels.items.last?.tag = Int(level.rawValue)
        }
        let simulation = NSMenuItem(title: "Simuler la mémoire", action: nil, keyEquivalent: "")
        simulation.submenu = levels
        menu.addItem(simulation)
        #endif
        menu.addItem(.separator())
        add(to: menu, "Quitter Îlot", #selector(quit), on: false)
    }

    private func add(to menu: NSMenu, _ title: String, _ action: Selector, on: Bool) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        menu.addItem(item)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    @objc private func openIsland() { state.open(hold: 3) }
    @objc private func toggleClaude() { state.claude.toggle() }
    @objc private func toggleOpening() { state.opensForRequests.toggle() }
    @objc private func toggleClaudeApp() { state.claude.app.toggle() }
    @objc private func toggleT3() { state.claude.t3.toggle() }
    @objc private func toggleMemory() { state.memory.toggle() }
    #if DEBUG
    @objc private func simulateMemory(_ item: NSMenuItem) {
        if let level = MemoryPressure(rawValue: Int32(item.tag)) { state.memory.simulate(level) }
    }
    #endif
    @objc private func copyReport() {
        state.claude.app.report { [state] text in
            state.clipboard.copy(text)
            state.show(Flash(symbol: "doc.on.doc.fill", text: "Copié"))
        }
    }
    @objc private func toggleClipboard() { state.clipboard.enabled.toggle() }
    @objc private func clearClipboard() { state.clipboard.items.removeAll() }
    @objc private func quit() { NSApp.terminate(nil) }
}
