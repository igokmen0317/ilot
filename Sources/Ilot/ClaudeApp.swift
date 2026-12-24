import AppKit
import ApplicationServices

/// Lit l'interface de l'app Claude par l'API d'accessibilité de macOS. À n'utiliser que depuis une seule file.
/// Ne lit que l'adresse et le titre de la page, et les boutons : jamais le texte des messages.
final class ClaudeAppProbe {
    struct Page {
        var url: String
        var title: String
        var generating: Bool
    }

    /// Libellés exacts du bouton présent pendant que Claude écrit.
    private static let stopLabels: Set<String> = [
        "stop response", "stop generating", "stop claude", "stop",
        "arrêter la réponse", "arrêter la génération", "arrêter claude", "arrêter",
        "interrompre la réponse", "interrompre la génération", "interrompre",
    ]
    private static let searches = ["stop", "arrêter", "interrompre"]

    private var pid: pid_t = 0
    private var areas: [AXUIElement] = []

    func scan(_ pid: pid_t) -> [Page] {
        refresh(pid)
        return areas.compactMap { area in
            // Une page fermée ne répond plus.
            guard value(area, kAXRoleAttribute) != nil else { return nil }
            return Page(url: (value(area, "AXURL") as? URL)?.absoluteString ?? "",
                        title: value(area, kAXTitleAttribute) as? String ?? "",
                        generating: Self.searches.contains { word in
                            buttons(area, containing: word).contains { Self.stopLabels.contains($0.lowercased()) }
                        })
        }
    }

    func release() {
        if pid != 0 { setAccessible(AXUIElementCreateApplication(pid), false) }
        pid = 0
        areas = []
    }

    /// Ce qu'Îlot voit de l'app, pour corriger la détection si Claude change ses libellés.
    func report(_ pid: pid_t) -> String {
        refresh(pid)
        var lines = ["pages : \(areas.count)"]
        for area in areas {
            let url = value(area, "AXURL") as? URL
            lines.append("- \(url?.host ?? "?")/\(url?.pathComponents.dropFirst().first ?? "")")
            for word in Self.searches + ["stopp", "annuler", "cancel"] {
                lines += buttons(area, containing: word).map { "    « \($0.prefix(60)) »" }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func refresh(_ pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        if pid != self.pid {
            self.pid = pid
            areas = []
            setAccessible(app, true)
        }
        let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let found = windows.flatMap(webAreas)
        // Les fenêtres d'un autre bureau ne sont pas listées : on garde celles déjà connues.
        for area in found where !areas.contains(where: { CFEqual($0, area) }) { areas.append(area) }
        areas.removeAll { value($0, kAXRoleAttribute) == nil }
    }

    /// Les apps Electron ne décrivent leur interface que si on le leur demande.
    private func setAccessible(_ app: AXUIElement, _ on: Bool) {
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    }

    private func webAreas(in window: AXUIElement) -> [AXUIElement] {
        var queue = [window], found: [AXUIElement] = [], seen = 0
        while !queue.isEmpty, seen < 300 {
            let element = queue.removeFirst()
            seen += 1
            if value(element, kAXRoleAttribute) as? String == "AXWebArea" {
                found.append(element)
            } else {
                queue += value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            }
        }
        return found
    }

    /// La recherche est faite par l'app elle-même : bien plus léger que de parcourir toute la conversation.
    private func buttons(_ area: AXUIElement, containing text: String) -> [String] {
        let query: [String: Any] = ["AXSearchKey": "AXButtonSearchKey", "AXSearchText": text,
                                    "AXDirection": "AXDirectionNext", "AXResultsLimit": 30]
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            area, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &result) == .success
        else { return [] }
        return (result as? [AXUIElement] ?? []).compactMap { button in
            [kAXDescriptionAttribute, kAXTitleAttribute]
                .compactMap { value(button, $0) as? String }.first { !$0.isEmpty }
        }
    }

    private func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }
}

/// Suit les conversations de l'app Claude pour Mac.
@MainActor
final class ClaudeAppMonitor: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "appClaude")
    @Published private(set) var trusted = AXIsProcessTrusted()
    private(set) var session: ClaudeSession?

    // La variable d'environnement sert aux tests, avec une fausse app.
    private let bundle = ProcessInfo.processInfo.environment["ILOT_APP_CLAUDE"] ?? "com.anthropic.claudefordesktop"
    private let verbose = CommandLine.arguments.contains("--journal")
    private let probe = ClaudeAppProbe()
    private let queue = DispatchQueue(label: "ilot.app-claude", qos: .utility)
    private var ticker: Timer?
    private var busy = false
    private var missed = 0
    private var workingURL = ""

    var needsPermission: Bool { enabled && !trusted }

    init() { if enabled { start() } }

    func toggle() {
        enabled.toggle()
        UserDefaults.standard.set(enabled, forKey: "appClaude")
        if enabled {
            askPermission()
            start()
        } else {
            ticker?.invalidate()
            ticker = nil
            update(nil)
            queue.async { [probe] in probe.release() }
        }
    }

    func askPermission() {
        trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func report(_ done: @escaping @MainActor (String) -> Void) {
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        guard let pid = application?.processIdentifier, AXIsProcessTrusted() else {
            done("macOS \(version)\napp Claude ouverte : \(application != nil)\naccessibilité : \(AXIsProcessTrusted())")
            return
        }
        queue.async { [probe] in
            let text = "macOS \(version)\n" + probe.report(pid)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(text) } }
        }
    }

    private var application: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
    }

    private func start() {
        ticker?.invalidate()
        let ticker = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
    }

    private func tick() {
        let now = AXIsProcessTrusted()
        if now != trusted { trusted = now }
        guard trusted, let pid = application?.processIdentifier else { return update(nil) }
        guard !busy else { return }
        busy = true
        queue.async { [probe, weak self] in
            let pages = probe.scan(pid)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.read(pages) } }
        }
    }

    private func read(_ pages: [ClaudeAppProbe.Page]) {
        busy = false
        guard enabled else { return }
        if let page = pages.first(where: \.generating) {
            missed = 0
            workingURL = page.url
            update(.working, title: page.title)
        } else if session?.status == .working {
            // Deux lectures de suite : le bouton peut disparaître un instant pendant la réponse.
            missed += 1
            guard missed >= 2 else { return }
            if verbose { print("adresse avant \(workingURL), après \(pages.map(\.url))") }
            // Si la page a changé, l'utilisateur est allé ailleurs : on ne sait pas si Claude a fini.
            if let page = pages.first(where: { $0.url == workingURL }) {
                update(.done, title: page.title)
            } else {
                update(nil)
            }
        }
    }

    private func update(_ status: ClaudeSession.Status?, title: String = "") {
        guard let status else {
            if session != nil, verbose { print("app-claude: aucune") }
            session = nil
            return
        }
        var name = title
        for suffix in [" - Claude", " | Claude", " \\ Claude"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        if name.isEmpty { name = "Claude" }
        let same = session?.status == status
        let now = Date()
        if !same, verbose { print("app-claude: \(status.rawValue) \(name)") }
        session = ClaudeSession(id: "app-claude", project: name, status: status,
                                since: same ? session?.since ?? now : now,
                                updated: same ? session?.updated ?? now : now, hostApp: bundle)
    }
}
