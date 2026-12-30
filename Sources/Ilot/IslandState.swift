import AppKit
import Combine
import PiloteCore
import SwiftUI

enum Tab: String, CaseIterable {
    case home = "accueil", claude, calendar = "calendrier", shelf = "etagere", clipboard = "presse"
    /// Ouvert par le bouton d'alerte, absent des onglets permanents.
    case memory = "memoire"

    static let permanent = allCases.filter { $0 != .memory }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .claude: return "terminal.fill"
        case .calendar: return "calendar"
        case .shelf: return "tray.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .memory: return "memorychip.fill"
        }
    }

    var title: String {
        switch self {
        case .home: return "Accueil"
        case .claude: return "Claude Code"
        case .calendar: return "Calendrier"
        case .shelf: return "Étagère"
        case .clipboard: return "Presse-papiers"
        case .memory: return "Mémoire"
        }
    }
}

/// Message bref affiché dans l'îlot replié (chargeur, fin de minuteur…).
struct Flash: Equatable {
    var symbol: String
    var text: String
    var tint = Color.white
}

@MainActor
final class IslandState: ObservableObject {
    @Published var expanded = false
    @Published var tab: Tab = .home
    @Published var flash: Flash?
    @Published var shelf: [URL] = []
    /// Un fichier est en train d'être glissé sur l'îlot.
    @Published var dropTargeted = false
    /// Texte tout juste recopié, le temps d'afficher « Copié ».
    @Published var copied: String?
    /// Taille de l'encoche, ou de la pilule sur un écran sans encoche.
    @Published var notch = CGSize(width: 190, height: 32)

    let media = MediaMonitor()
    let battery = BatteryMonitor()
    let timer = CountdownTimer()
    let clipboard = ClipboardMonitor()
    let calendar = CalendarMonitor()
    let headphones = HeadphonesMonitor()
    let claude = ClaudeMonitor()
    let memory = MemoryMonitor()

    private var openedAt = Date.distantPast
    private var tabHover: DispatchWorkItem?

    /// Survoler un onglet l'ouvre, sans clic. Un court délai évite d'en changer au passage.
    func hover(_ tab: Tab, _ inside: Bool) {
        tabHover?.cancel()
        // L'îlot vient de s'ouvrir sous le pointeur : ce n'est pas un choix.
        guard inside, self.tab != tab, Date().timeIntervalSince(openedAt) > 0.35 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.expanded else { return }
            self.tab = tab
        }
        tabHover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    var pinnedOpen = false
    /// Garde l'îlot ouvert un moment même si le pointeur est ailleurs.
    var holdUntil = Date.distantPast
    /// Plus haut pour une demande : la commande doit être lisible.
    var expandedSize: CGSize { CGSize(width: 640, height: visibleCard == nil && !(tab == .claude && claude.showsJournal) ? 216 : 350) }
    var visibleCard: PilotCard? { expanded && tab == .claude ? claude.card : nil }
    /// Ouvrir l'îlot quand Claude demande quelque chose.
    @Published var opensForRequests = UserDefaults.standard.object(forKey: "ouvrirDemandes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(opensForRequests, forKey: "ouvrirDemandes") }
    }
    static let wing: CGFloat = 64

    private var flashReset: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()

    init() {
        // Les vues observent cet objet : on relaie les changements des moniteurs.
        for change in [media.objectWillChange, battery.objectWillChange,
                       timer.objectWillChange, clipboard.objectWillChange, claude.objectWillChange,
                       calendar.objectWillChange, headphones.objectWillChange, memory.objectWillChange] {
            change.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
        battery.onPlugChange = { [weak self] charging, percent in
            self?.show(Flash(symbol: charging ? "bolt.fill" : "battery.50percent", text: "\(percent) %"))
        }
        claude.onChange = { [weak self] session in
            // L'attente reste affichée tant qu'elle dure ; seule la fin a besoin d'un message.
            if session.status == .done {
                self?.show(Flash(symbol: "checkmark.circle.fill", text: T3Monitor.owns(session) ? "T3 Code" : "Claude"), seconds: 4)
            } else if session.status == .failed {
                self?.show(Flash(symbol: "exclamationmark.triangle.fill", text: "Erreur"), seconds: 4)
            }
        }
        claude.onRequest = { [weak self] in
            guard let self, self.opensForRequests, !self.expanded else { return }
            self.open(hold: 12)
            self.openedForRequest = true
        }
        objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.followCard() }.store(in: &bag)
        memory.onRise = { [weak self] level in
            self?.show(Flash(symbol: Tab.memory.symbol, text: "RAM", tint: level.tint), seconds: 4)
        }
        timer.onFinish = { [weak self] in
            NSSound(named: "Glass")?.play()
            self?.show(Flash(symbol: "bell.fill", text: "Fini"), seconds: 6)
        }
    }

    // MARK: Réponse à une demande

    private(set) var offered: Set<HotKeys.Key> = []
    private(set) lazy var keys = HotKeys { [weak self] key in
        guard let self, let card = self.visibleCard else { return }
        // Pas de raccourci pour accepter une action risquée.
        if key == .deny { self.answer(card, .deny) }
        else if let level = card.review?.level, level < .risky { self.answer(card, .allow) }
    }
    private var shown: (id: PilotCard.ID, reviewed: Bool, at: Date)?
    private var openedForRequest = false

    /// Retient depuis quand la demande est sous les yeux, et pose ou retire les raccourcis.
    private func followCard() {
        let card = visibleCard
        if card?.id != shown?.id || (card?.review != nil) != (shown?.reviewed ?? false) {
            shown = card.map { ($0.id, $0.review != nil, Date()) }
        }
        var active: Set<HotKeys.Key> = []
        if let card, card.canAnswer, !CommandLine.arguments.contains("--demo") {
            active = [.deny]
            if let level = card.review?.level, level < .risky { active.insert(.accept) }
        }
        offered = active
        // Un essai ne prend pas les raccourcis de la personne.
        if Rehearsal.shared == nil { keys.set(active) }
        if !expanded { openedForRequest = false }
        // Ouvert tout seul pour une demande : se referme une fois qu'elle est réglée.
        if openedForRequest, claude.card == nil, claude.waiting.isEmpty { holdUntil = min(holdUntil, Date() + 0.8) }
    }

    /// Seul chemin vers une réponse : un clic ou un raccourci, sur la demande affichée depuis une demi-seconde.
    func answer(_ card: PilotCard, _ answer: Answer) {
        guard let shown, shown.id == card.id, visibleCard?.id == card.id, Date().timeIntervalSince(shown.at) >= 0.5 else { return }
        if !claude.answer(card, answer) { show(Flash(symbol: "exclamationmark.circle.fill", text: "Trop tard")) }
    }

    var hasActivity: Bool {
        flash != nil || timer.isActive || media.isPlaying || !claude.waiting.isEmpty || !claude.working.isEmpty
            || memory.level == .critical
    }

    /// L'alerte mémoire est ce que montre l'îlot replié.
    private var showsMemory: Bool {
        if let flash { return flash.symbol == Tab.memory.symbol }
        return memory.level == .critical && claude.waiting.isEmpty
    }

    var collapsedSize: CGSize {
        CGSize(width: notch.width + (hasActivity ? Self.wing * 2 : 0), height: notch.height)
    }

    var size: CGSize { expanded ? expandedSize : collapsedSize }

    func show(_ value: Flash, seconds: Double = 1.6) {
        flashReset?.cancel()
        flash = value
        let reset = DispatchWorkItem { [weak self] in self?.flash = nil }
        flashReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: reset)
    }

    /// Ouvre sur ce qui réclame l'attention, sinon sur le dernier onglet.
    func open(hold seconds: Double = 0) {
        guard !expanded else { return }
        holdUntil = Date() + seconds
        openedAt = Date()
        claude.showsJournal = false
        // La liste des apps date du dernier clic : on ne la rouvre pas toute seule.
        if tab == .memory { tab = .home }
        if !claude.waiting.isEmpty { tab = .claude }
        shelf.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
        claude.refreshInstalled()
        if Rehearsal.shared == nil {
            calendar.refresh()
            headphones.refresh()
        }
        expanded = true
    }

    /// Clic sur l'îlot replié : va droit à l'alerte si c'est elle qui est affichée.
    func activate(hold seconds: Double = 0) {
        let alert = showsMemory
        open(hold: seconds)
        if alert { openMemory() }
    }

    func openMemory() {
        tabHover?.cancel()
        memory.readApps()
        tab = .memory
    }

    /// Résumé lu par VoiceOver.
    var summary: String {
        if showsMemory { return memory.level.label }
        if let flash { return flash.text }
        let (waiting, working) = (claude.waiting.count, claude.working.count)
        // « Claude » n'est dit que si toutes les sessions en viennent.
        let kind = claude.sessions.contains(where: T3Monitor.owns) ? "" : " Claude"
        if waiting > 0 {
            return (waiting == 1 ? "Une session\(kind) attend ta réponse" : "\(waiting) sessions\(kind) attendent ta réponse")
                + (working > 0 ? ", \(working) au travail" : "")
        }
        if timer.isActive { return "Minuteur, \(timer.label)" }
        if working > 0 { return working == 1 ? "Une session\(kind) au travail" : "\(working) sessions\(kind) au travail" }
        if let track = media.track, media.isPlaying { return "\(track.title), \(track.artist)" }
        return "Rien en cours"
    }

    func addToShelf(_ urls: [URL]) {
        for url in urls where url.isFileURL && !shelf.contains(url) { shelf.append(url) }
    }

    func loadDemo(tab name: String?) {
        claude.loadDemo()
        calendar.loadDemo()
        headphones.loadDemo()
        media.track = Track(title: "Clair de lune", artist: "Claude Debussy", bundle: "com.apple.Music",
                            artwork: NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app"),
                            duration: 302, elapsed: 74, rate: 1)
        media.isPlaying = true
        timer.start(minutes: 25)
        shelf = ["/System/Applications/Calculator.app", "/System/Applications/Notes.app"]
            .map { URL(fileURLWithPath: $0) }
        clipboard.items = ["Rendez-vous mardi à 14 h", "https://www.example.com/article", "git status"]
        if let name, let tab = Tab(rawValue: name) {
            if tab == .memory { memory.loadDemo() }
            self.tab = tab
            pinnedOpen = true
            expanded = true
        }
    }
}

extension MemoryPressure {
    var tint: Color { self == .critical ? .red : .yellow }
}
