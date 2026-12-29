import AppKit

/// Niveau annoncé par macOS, avec les valeurs du noyau. Ce n'est pas le pourcentage de RAM utilisée.
enum MemoryPressure: Int32 {
    case normal = 1, elevated = 2, critical = 4

    var label: String {
        switch self {
        case .normal: return "Pression mémoire normale"
        case .elevated: return "Pression mémoire élevée"
        case .critical: return "Pression mémoire critique"
        }
    }

    /// Lecture unique : la source système n'annonce que les changements, pas l'état de départ.
    static var current: MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressure(rawValue: level) ?? .normal
    }
}

/// Suit la pression mémoire par les événements de macOS, sans vérification en boucle.
@MainActor
final class MemoryMonitor: ObservableObject {
    struct App: Identifiable {
        var id: String
        var name: String
        var icon: NSImage?
        var url: URL?
        var bytes: UInt64
        var size: String {
            Int64(bytes).formatted(.byteCount(style: .memory).locale(Locale(identifier: "fr_FR")))
        }
    }

    @Published private(set) var level = MemoryPressure.normal
    /// Les plus gourmandes au moment du dernier clic.
    @Published private(set) var apps: [App] = []
    @Published private(set) var enabled = UserDefaults.standard.object(forKey: "alerteMemoire") as? Bool ?? true
    /// Le niveau vient de monter, et ce n'est pas une répétition.
    var onRise: ((MemoryPressure) -> Void)?

    /// Délai pendant lequel un même niveau n'est pas annoncé une seconde fois.
    private static let quiet: TimeInterval = 600
    private var announced: [MemoryPressure: Date] = [:]
    private var source: DispatchSourceMemoryPressure?

    /// À appeler une fois `onRise` branché.
    func start() {
        guard enabled, source == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.receive() }
        }
        self.source = source
        source.activate()
        update(.current)
    }

    func toggle() {
        enabled.toggle()
        UserDefaults.standard.set(enabled, forKey: "alerteMemoire")
        if enabled {
            start()
        } else {
            stop()
            level = .normal
            apps = []
            announced = [:]
        }
    }

    private func stop() {
        source?.cancel()
        source = nil
    }

    private func receive() {
        guard let event = source?.data else { return }
        switch event {
        case .normal: update(.normal)
        case .warning: update(.elevated)
        case .critical: update(.critical)
        // Plusieurs changements regroupés : on demande lequel est le bon.
        default: update(.current)
        }
    }

    private func update(_ new: MemoryPressure) {
        guard enabled, new != level else { return }
        let rises = new.rawValue > level.rawValue
        level = new
        guard rises, -(announced[new] ?? .distantPast).timeIntervalSinceNow > Self.quiet else { return }
        announced[new] = Date()
        onRise?(new)
    }

    // MARK: Apps

    /// Les 3 apps qui occupent le plus de mémoire, processus internes compris. Seulement sur un clic.
    func readApps() {
        var owners: [String: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
            guard let bundle = Self.bundle(of: app.processIdentifier) else { continue }
            // Une app et ses assistants partagent le même paquet : on garde celle qui a une fenêtre.
            if owners[bundle] == nil || app.activationPolicy == .regular { owners[bundle] = app }
        }

        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        var totals: [String: UInt64] = [:]
        for pid in pids.prefix(max(0, count)) {
            // Les processus du système sont illisibles, et ne sont pas des apps.
            guard let bytes = Self.footprint(of: pid), let bundle = Self.bundle(of: pid),
                  owners[bundle] != nil else { continue }
            totals[bundle, default: 0] += bytes
        }
        apps = totals.sorted { $0.value > $1.value }.prefix(3).map { bundle, bytes in
            let app = owners[bundle]
            return App(id: bundle, name: app?.localizedName ?? URL(fileURLWithPath: bundle).lastPathComponent,
                       icon: app?.icon, url: app?.bundleURL, bytes: bytes)
        }
    }

    /// Met l'app au premier plan, sans jamais la fermer.
    func reveal(_ app: App) {
        guard let url = app.url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// La mesure affichée par Moniteur d'activité.
    private static func footprint(of pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    /// Paquet le plus extérieur : « Chrome Helper.app » est rangé dans « Chrome.app ».
    private static func bundle(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(length), as: UTF8.self)
        return path.range(of: ".app/").map { path[..<$0.lowerBound] + ".app" }
    }

    func loadDemo() {
        level = .elevated
        apps = [("Safari", 3_900), ("Mail", 1_250), ("Notes", 480)].map { name, megabytes in
            let path = name == "Safari" ? "/Applications/Safari.app" : "/System/Applications/\(name).app"
            return App(id: name, name: name, icon: NSWorkspace.shared.icon(forFile: path), url: nil,
                       bytes: UInt64(megabytes) * 1_048_576)
        }
    }

    #if DEBUG
    /// Remplace les événements du système jusqu'au prochain lancement ou à la réactivation de l'alerte.
    func simulate(_ level: MemoryPressure) {
        stop()
        update(level)
    }
    #endif
}
