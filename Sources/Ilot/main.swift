import AppKit

let arguments = CommandLine.arguments
if arguments.contains("--journal") { setlinebuf(stdout) }
if arguments.contains(ClaudeInstaller.flag) {
    ClaudeHook.run()
    exit(0)
}
if arguments.contains("--claude-installer") || arguments.contains("--claude-retirer") {
    do {
        if arguments.contains("--claude-installer") { try ClaudeInstaller.install() } else { try ClaudeInstaller.uninstall() }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}

// Le programme démarre toujours sur le fil principal.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // `delegate` est une référence faible côté AppKit : on la garde pendant toute l'exécution.
    withExtendedLifetime(delegate) { app.run() }
}
