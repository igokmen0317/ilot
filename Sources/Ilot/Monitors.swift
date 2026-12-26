import AppKit
import IOKit.ps

// MARK: - Musique

enum Player: String {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"
}

struct Track: Equatable {
    var title: String
    var artist: String
    var bundle: String
    var artwork: NSImage?
    /// 0 : durée inconnue, ou direct.
    var duration: Double = 0
    var elapsed: Double = 0
    var rate: Double = 0
    var stamp = Date()

    func position(at date: Date) -> Double {
        min(max(0, elapsed + date.timeIntervalSince(stamp) * rate), duration)
    }
}

/// Lecture en cours. Source principale : NowPlayingBridge, pour toutes les apps et les navigateurs.
/// Secours : les annonces de Musique et de Spotify, avec AppleScript pour les commandes.
@MainActor
final class MediaMonitor: NSObject, ObservableObject {
    @Published var track: Track?
    @Published var isPlaying = false
    /// macOS a refusé à Îlot le contrôle du lecteur.
    @Published var denied = false

    private let bridge = NowPlayingBridge()
    private var bridged = false
    private var artwork: (id: Int, image: NSImage?) = (0, nil)
    private let verbose = CommandLine.arguments.contains("--journal")

    override init() {
        super.init()
        // `deliverImmediately` : sinon macOS retient ces annonces tant que l'app n'est pas active,
        // ce qui n'arrive jamais pour une app sans fenêtre.
        for (name, action) in [("com.apple.Music.playerInfo", #selector(musicChanged)),
                               ("com.spotify.client.PlaybackStateChanged", #selector(spotifyChanged))] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: action, name: Notification.Name(name), object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, let id, id == self.track?.bundle else { return }
                self.track = nil
                self.isPlaying = false
            }
        }
        bridge.onLine = { [weak self] in self?.receive($0) }
        bridge.onEnd = { [weak self] in
            guard let self, self.bridged else { return }
            self.bridged = false
            self.track = nil
            self.isPlaying = false
        }
        if !CommandLine.arguments.contains("--demo") { bridge.start() }
    }

    private func receive(_ line: NowPlayingBridge.Line) {
        if let art = line.art { artwork = (line.artId, NSImage(data: art)) }
        guard !line.title.isEmpty else {
            // Rien en cours, ou accès refusé : dans le doute, le secours garde la main.
            if bridged {
                track = nil
                isPlaying = false
            }
            return
        }
        bridged = true
        denied = false
        let new = Track(title: line.title, artist: line.artist, bundle: line.bundle,
                        artwork: line.artId != 0 && line.artId == artwork.id ? artwork.image : nil,
                        duration: line.duration, elapsed: line.elapsed, rate: line.rate,
                        stamp: Date(timeIntervalSince1970: line.stamp))
        if new != track { track = new }
        if isPlaying != (line.rate > 0) { isPlaying = line.rate > 0 }
        if verbose {
            print("media: \(line.rate > 0 ? "lecture" : "pause") | \(line.title) | \(line.artist) | \(line.bundle)",
                  "| pochette \(new.artwork != nil) | durée \(Int(line.duration))")
        }
    }

    @objc private func musicChanged(_ note: Notification) { read(note, .music) }
    @objc private func spotifyChanged(_ note: Notification) { read(note, .spotify) }

    private func read(_ note: Notification, _ player: Player) {
        guard !bridged else { return }
        let status = note.userInfo?["Player State"] as? String
        let playing = status == "Playing"
        // Une pause dans un lecteur ne doit pas masquer l'autre s'il joue.
        if !playing, isPlaying, track?.bundle != player.rawValue { return }
        isPlaying = playing
        if status == "Stopped" {
            track = nil
        } else if let title = note.userInfo?["Name"] as? String {
            track = Track(title: title, artist: note.userInfo?["Artist"] as? String ?? "", bundle: player.rawValue)
        }
    }

    func playPause() { send("toggle", script: "playpause") }
    func next() { send("next", script: "next track") }
    func previous() { send("previous", script: "previous track") }

    func seek(to fraction: Double) {
        guard bridged, let track, track.duration > 0 else { return }
        bridge.send("seek \(track.duration * min(max(fraction, 0), 1))")
    }

    /// Revient à l'app ou au navigateur qui joue.
    func reveal() {
        guard let id = track?.bundle,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func isRunning(_ player: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).isEmpty
    }

    /// Lecteur ouvert avant Îlot, dont on ne connaît pas encore le titre.
    var unknownPlayer: Player? {
        track == nil && !bridged ? [.music, .spotify].first(where: isRunning) : nil
    }

    /// Demande le titre en cours. Appelé sur un clic, car macOS peut demander une autorisation.
    func askCurrent() {
        for player in [Player.music, .spotify] where isRunning(player) {
            guard let answer = run("return {player state as text, name of current track, artist of current track}", player),
                  let title = answer.atIndex(2)?.stringValue else { continue }
            track = Track(title: title, artist: answer.atIndex(3)?.stringValue ?? "", bundle: player.rawValue)
            isPlaying = answer.atIndex(1)?.stringValue == "playing"
            if isPlaying { return }
        }
    }

    private func run(_ command: String, _ player: Player) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let answer = NSAppleScript(source: "tell application id \"\(player.rawValue)\"\n\(command)\nend tell")?
            .executeAndReturnError(&error)
        denied = error?[NSAppleScript.errorNumber] as? Int == -1743
        return error == nil ? answer : nil
    }

    func openSettings() {
        denied = false
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private func send(_ order: String, script: String) {
        if bridged { return bridge.send(order) }
        guard let player = track.flatMap({ Player(rawValue: $0.bundle) }), isRunning(player) else { return }
        _ = run(script, player)
    }
}

// MARK: - Batterie

@MainActor
final class BatteryMonitor: ObservableObject {
    /// nil sur un Mac sans batterie.
    @Published var percent: Int?
    @Published var charging = false
    var onPlugChange: ((Bool, Int) -> Void)?

    init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private func refresh() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = info[kIOPSCurrentCapacityKey] as? Int
            else { continue }
            let plugged = info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let changed = percent != nil && plugged != charging
            if percent != level { percent = level }
            if charging != plugged { charging = plugged }
            if changed { onPlugChange?(plugged, level) }
        }
    }
}

// MARK: - Minuteur

@MainActor
final class CountdownTimer: ObservableObject {
    @Published private(set) var remaining = 0
    var onFinish: (() -> Void)?
    private var end = Date()
    private var ticker: Timer?

    var isActive: Bool { ticker != nil }
    var label: String { String(format: "%d:%02d", remaining / 60, remaining % 60) }

    func start(minutes: Int) {
        ticker?.invalidate()
        end = Date().addingTimeInterval(Double(minutes) * 60)
        let ticker = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
        tick()
    }

    func add(minutes: Int) {
        end += Double(minutes) * 60
        tick()
    }

    func cancel() {
        ticker?.invalidate()
        ticker = nil
        remaining = 0
    }

    // On compare à une date de fin : le compte reste juste après une mise en veille.
    private func tick() {
        let left = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        if left != remaining { remaining = left }
        if left == 0 {
            cancel()
            onFinish?()
        }
    }
}

// MARK: - Presse-papiers

/// Historique de texte, gardé en mémoire seulement : rien n'est écrit sur le disque.
@MainActor
final class ClipboardMonitor: ObservableObject {
    @Published var items: [String] = []
    @Published var enabled = UserDefaults.standard.object(forKey: "clipboard") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "clipboard")
            if !enabled { items.removeAll() }
        }
    }

    private var lastChange = NSPasteboard.general.changeCount
    private var poller: Timer?
    // Marqueurs posés par les gestionnaires de mots de passe (voir nspasteboard.org).
    private let ignored: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
    ]

    init() {
        let poller = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(poller, forMode: .common)
        self.poller = poller
    }

    private func poll() {
        let board = NSPasteboard.general
        let count = board.changeCount
        guard count != lastChange else { return }
        // Une copie se fait en deux temps, vider puis remplir, et seul le premier change le compteur.
        // Encore vide : on repasse au prochain tour, sinon ce texte serait perdu.
        let types = board.types ?? []
        guard !types.isEmpty else { return }
        lastChange = count
        guard enabled, ignored.isDisjoint(with: types.map(\.rawValue)),
              let text = board.string(forType: .string), text.utf8.count < 1_000_000,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        remember(text)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        lastChange = NSPasteboard.general.changeCount
        remember(text)
    }

    private func remember(_ text: String) {
        items.removeAll { $0 == text }
        items.insert(text, at: 0)
        if items.count > 20 { items.removeLast(items.count - 20) }
    }
}
