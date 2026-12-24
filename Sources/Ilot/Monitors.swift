import AppKit
import AudioToolbox
import CoreAudio
import IOKit.ps

// MARK: - Musique

enum Player: String {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"
}

struct Track: Equatable {
    var title: String
    var artist: String
    var player: Player
}

/// Musique et Spotify annoncent chaque changement de piste par une notification
/// système, lisible sans autorisation. Seules les commandes passent par AppleScript.
@MainActor
final class MediaMonitor: NSObject, ObservableObject {
    @Published var track: Track?
    @Published var isPlaying = false
    /// macOS a refusé à Îlot le contrôle du lecteur.
    @Published var denied = false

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
                guard let self, let id, id == self.track?.player.rawValue else { return }
                self.track = nil
                self.isPlaying = false
            }
        }
    }

    @objc private func musicChanged(_ note: Notification) { read(note, .music) }
    @objc private func spotifyChanged(_ note: Notification) { read(note, .spotify) }

    private func read(_ note: Notification, _ player: Player) {
        update(player, status: note.userInfo?["Player State"] as? String,
               title: note.userInfo?["Name"] as? String, artist: note.userInfo?["Artist"] as? String)
    }

    private func update(_ player: Player, status: String?, title: String?, artist: String?) {
        let playing = status == "Playing"
        // Une pause dans un lecteur ne doit pas masquer l'autre s'il joue.
        if !playing, isPlaying, track?.player != player { return }
        isPlaying = playing
        if status == "Stopped" {
            track = nil
        } else if let title {
            track = Track(title: title, artist: artist ?? "", player: player)
        }
    }

    func playPause() { send("playpause") }
    func next() { send("next track") }
    func previous() { send("previous track") }

    private func isRunning(_ player: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).isEmpty
    }

    /// Lecteur ouvert avant Îlot, dont on ne connaît pas encore le titre.
    var unknownPlayer: Player? { track == nil ? [.music, .spotify].first(where: isRunning) : nil }

    /// Demande le titre en cours. Appelé sur un clic, car macOS peut demander une autorisation.
    func askCurrent() {
        for player in [Player.music, .spotify] where isRunning(player) {
            guard let answer = run("return {player state as text, name of current track, artist of current track}", player),
                  let title = answer.atIndex(2)?.stringValue else { continue }
            track = Track(title: title, artist: answer.atIndex(3)?.stringValue ?? "", player: player)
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

    private func send(_ command: String) {
        guard let player = track?.player, isRunning(player) else { return }
        _ = run(command, player)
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
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        guard enabled, ignored.isDisjoint(with: (board.types ?? []).map(\.rawValue)),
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

// MARK: - Volume

@MainActor
final class VolumeMonitor {
    var onChange: ((Float, Bool) -> Void)?
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var last: (level: Float, muted: Bool)?
    private var volumeAddress = VolumeMonitor.address(
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private var muteAddress = VolumeMonitor.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
    private var defaultAddress = VolumeMonitor.address(
        kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)

    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.report() }
    }

    init() {
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddress, .main) {
            [weak self] _, _ in MainActor.assumeIsolated { self?.attach() }
        }
        attach()
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Suit la sortie audio par défaut (casque, enceintes…).
    private func attach() {
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &volumeAddress, .main, changed)
            AudioObjectRemovePropertyListenerBlock(device, &muteAddress, .main, changed)
        }
        device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultAddress, 0, nil, &size, &device)
        guard device != kAudioObjectUnknown else { return }
        AudioObjectAddPropertyListenerBlock(device, &volumeAddress, .main, changed)
        AudioObjectAddPropertyListenerBlock(device, &muteAddress, .main, changed)
        last = read()
    }

    private func read() -> (level: Float, muted: Bool)? {
        var level: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &level) == noErr else { return nil }
        var mute: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &mute)
        return (level, mute != 0)
    }

    private func report() {
        guard let now = read() else { return }
        if let last, last == now { return }
        last = now
        onChange?(now.level, now.muted)
    }
}
