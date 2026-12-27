import AppKit
import PiloteCore

/// Amène au premier plan la conversation d'une session, et pas seulement son app.
@MainActor
enum SessionOpener {
    static func open(_ link: SessionLink, host: String?) {
        let app = host.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        let plain = NSWorkspace.OpenConfiguration()
        switch link {
        case .app:
            if let app { NSWorkspace.shared.openApplication(at: app, configuration: plain) }
        case .claudeApp(let url):
            guard let app else { return }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: plain)
        case .vsCode(let folder, let url):
            guard let app else { return }
            guard FileManager.default.fileExists(atPath: folder) else { return open(.app, host: host) }
            NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: app, configuration: plain) { _, _ in
                // Le lien va à la fenêtre active : on laisse celle du dossier passer devant.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())
                }
            }
        case .tab(let script):
            open(.app, host: host)
            // Processus à part : macOS peut demander l'autorisation sans figer l'îlot.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }
}
