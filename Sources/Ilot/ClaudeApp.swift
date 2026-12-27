import AppKit
import ApplicationServices

/// Lit l'interface de l'app Claude par l'API d'accessibilité de macOS. À n'utiliser que depuis une seule file.
/// Lit l'adresse et le titre de la page, les boutons, et le texte d'une demande d'autorisation.
/// Jamais les messages.
final class ClaudeAppProbe {
    struct Page {
        var url: String
        var title: String
        var generating: Bool
        var prompt: Prompt?
    }

    /// Demande d'autorisation affichée dans la conversation.
    struct Prompt: Equatable {
        /// Vide si le texte n'a pas pu être isolé : il faut alors répondre dans Claude.
        var text: String
    }

    /// Accord pour une seule fois : « Toujours autoriser » n'est jamais actionné par Îlot.
    private static let allowLabels: Set<String> = ["allow", "allow once", "autoriser", "autoriser une fois",
                                                   "permettre", "permettre une fois"]
    private static let denyLabels: Set<String> = ["deny", "decline", "refuser", "don't allow", "ne pas autoriser"]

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
                            buttons(area, containing: word).contains { Self.stopLabels.contains($0.label.lowercased()) }
                        },
                        prompt: controls(area)?.prompt)
        }
    }

    /// Appuie sur le bouton, à condition que la demande affichée soit toujours celle que l'utilisateur a lue.
    func answer(_ pid: pid_t, _ expected: Prompt, allow: Bool) -> Bool {
        refresh(pid)
        for area in areas {
            guard let found = controls(area), found.prompt == expected, !expected.text.isEmpty else { continue }
            return AXUIElementPerformAction(allow ? found.allow : found.deny, kAXPressAction as CFString) == .success
        }
        return false
    }

    private func controls(_ area: AXUIElement) -> (prompt: Prompt, allow: AXUIElement, deny: AXUIElement)? {
        func last(_ words: [String], _ labels: Set<String>) -> AXUIElement? {
            for word in words {
                // Un raccourci clavier peut suivre le libellé : « Autoriser une fois ⏎ ».
                let match = buttons(area, containing: word).last {
                    let letters = $0.label.lowercased().replacingOccurrences(of: "’", with: "'")
                        .filter { $0.isLetter || $0 == " " || $0 == "'" }
                    return labels.contains(letters.trimmingCharacters(in: .whitespaces))
                }
                if let match { return match.element }
            }
            return nil
        }
        guard let allow = last(["allow", "autoriser", "permettre"], Self.allowLabels),
              let deny = last(["deny", "decline", "refuser", "don", "ne pas"], Self.denyLabels) else { return nil }

        // Remonte jusqu'au plus petit bloc qui contient les deux boutons et du texte.
        var block = allow
        for _ in 0..<10 {
            guard let parent = value(block, kAXParentAttribute) else { break }
            block = parent as! AXUIElement
            guard let content = read(block) else { break }
            if content.elements.contains(where: { CFEqual($0, deny) }), !content.text.isEmpty {
                return (Prompt(text: content.text), allow, deny)
            }
        }
        return (Prompt(text: ""), allow, deny)
    }

    /// Texte et éléments d'un bloc ; nil s'il est trop grand pour être une simple demande.
    private func read(_ block: AXUIElement) -> (text: String, elements: [AXUIElement])? {
        var stack = [block], elements: [AXUIElement] = [], words: [String] = []
        while let element = stack.popLast() {
            elements.append(element)
            guard elements.count < 250 else { return nil }
            let role = value(element, kAXRoleAttribute) as? String
            if role == kAXStaticTextRole, let text = value(element, kAXValueAttribute) as? String { words.append(text) }
            if role != kAXButtonRole {
                stack += (value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).reversed()
            }
        }
        return (words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines), elements)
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
            for word in Self.searches + ["stopp", "annuler", "cancel", "allow", "autoriser", "permettre", "deny", "decline", "refuser"] {
                lines += buttons(area, containing: word).map { "    « \($0.label.prefix(60)) »" }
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
    private func buttons(_ area: AXUIElement, containing text: String) -> [(element: AXUIElement, label: String)] {
        let query: [String: Any] = ["AXSearchKey": "AXButtonSearchKey", "AXSearchText": text,
                                    "AXDirection": "AXDirectionNext", "AXResultsLimit": 30]
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            area, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &result) == .success
        else { return [] }
        return (result as? [AXUIElement] ?? []).compactMap { button in
            [kAXDescriptionAttribute, kAXTitleAttribute]
                .compactMap { value(button, $0) as? String }.first { !$0.isEmpty }.map { (button, $0) }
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
    static let sessionID = "app-claude"
    private(set) var session: ClaudeSession?
    private(set) var request: ClaudeRequest?
    private var prompt: ClaudeAppProbe.Prompt?
    /// Appelé quand la session ou la demande a changé.
    var onUpdate: (() -> Void)?
    /// Page déjà suivie par les hooks de Claude Code.
    var isCode: ((String) -> Bool)?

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

    init() { if enabled, !CommandLine.arguments.contains("--essai") { start() } }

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

    func answer(allow: Bool) {
        guard let prompt, let pid = application?.processIdentifier else { return }
        request = nil
        queue.async { [probe, verbose, weak self] in
            let done = probe.answer(pid, prompt, allow: allow)
            if verbose { print("app-claude: réponse \(allow ? "oui" : "non") \(done ? "transmise" : "impossible")") }
            // Relit la page : si le bouton n'a pas répondu, la demande réapparaît.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.prompt = nil } }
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
        let pages = pages.filter { !(isCode?($0.url) ?? false) }
        let before = (session, request)
        defer { if before.0 != session || before.1 != request { onUpdate?() } }
        let asking = pages.first { $0.prompt != nil }
        if asking?.prompt != prompt {
            prompt = asking?.prompt
            request = prompt.map {
                ClaudeRequest(id: UUID().uuidString, session: Self.sessionID, project: "App Claude",
                              detail: $0.text.isEmpty ? "Ouvre Claude pour voir la demande." : $0.text,
                              created: Date(), answerable: !$0.text.isEmpty)
            }
        }
        if let page = asking {
            missed = 0
            workingURL = page.url
            update(.waiting, title: page.title)
        } else if session?.status == .waiting, !pages.contains(where: \.generating) {
            missed += 1
            if missed >= 2 { update(nil) }
        } else if let page = pages.first(where: \.generating) {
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
            prompt = nil
            request = nil
            if session != nil, verbose { print("app-claude: aucune") }
            let changed = session != nil
            session = nil
            if changed { onUpdate?() }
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
        session = ClaudeSession(id: Self.sessionID, project: name, source: "App Claude", status: status,
                                label: [.waiting: "attend ta réponse", .working: "écrit", .done: "a fini"][status] ?? "",
                                since: same ? session?.since ?? now : now, hostApp: bundle)
    }
}
