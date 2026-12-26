import AppKit
import Combine

enum Tab: String, CaseIterable {
    case home = "accueil", claude, calendar = "calendrier", shelf = "etagere", clipboard = "presse"

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .claude: return "terminal.fill"
        case .calendar: return "calendar"
        case .shelf: return "tray.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        }
    }

    var title: String {
        switch self {
        case .home: return "Accueil"
        case .claude: return "Claude Code"
        case .calendar: return "Calendrier"
        case .shelf: return "Étagère"
        case .clipboard: return "Presse-papiers"
        }
    }
}

/// Message bref affiché dans l'îlot replié (chargeur, fin de minuteur…).
struct Flash: Equatable {
    var symbol: String
    var text: String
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

    var pinnedOpen = false
    /// Garde l'îlot ouvert un moment même si le pointeur est ailleurs.
    var holdUntil = Date.distantPast
    static let expandedSize = CGSize(width: 640, height: 216)
    static let wing: CGFloat = 64

    private var flashReset: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()

    init() {
        // Les vues observent cet objet : on relaie les changements des moniteurs.
        for change in [media.objectWillChange, battery.objectWillChange,
                       timer.objectWillChange, clipboard.objectWillChange, claude.objectWillChange,
                       calendar.objectWillChange, headphones.objectWillChange] {
            change.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
        battery.onPlugChange = { [weak self] charging, percent in
            self?.show(Flash(symbol: charging ? "bolt.fill" : "battery.50percent", text: "\(percent) %"))
        }
        claude.onChange = { [weak self] session in
            // L'attente reste affichée tant qu'elle dure ; seule la fin a besoin d'un message.
            if session.status == .done {
                self?.show(Flash(symbol: "checkmark.circle.fill", text: "Claude"), seconds: 4)
            }
        }
        timer.onFinish = { [weak self] in
            NSSound(named: "Glass")?.play()
            self?.show(Flash(symbol: "bell.fill", text: "Fini"), seconds: 6)
        }
    }

    var hasActivity: Bool {
        flash != nil || timer.isActive || media.isPlaying || !claude.waiting.isEmpty || !claude.working.isEmpty
    }

    var collapsedSize: CGSize {
        CGSize(width: notch.width + (hasActivity ? Self.wing * 2 : 0), height: notch.height)
    }

    var size: CGSize { expanded ? Self.expandedSize : collapsedSize }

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
        if !claude.waiting.isEmpty { tab = .claude }
        shelf.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
        claude.refreshInstalled()
        calendar.refresh()
        headphones.refresh()
        expanded = true
    }

    /// Résumé lu par VoiceOver.
    var summary: String {
        if let flash { return flash.text }
        if !claude.waiting.isEmpty { return "Claude attend ta réponse" }
        if timer.isActive { return "Minuteur, \(timer.label)" }
        if !claude.working.isEmpty { return "Claude travaille" }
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
            self.tab = tab
            pinnedOpen = true
            expanded = true
        }
    }
}
