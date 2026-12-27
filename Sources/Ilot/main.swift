import AppKit

let arguments = CommandLine.arguments
// Écrire à un hook déjà parti ne doit pas arrêter Îlot.
signal(SIGPIPE, SIG_IGN)
if arguments.contains("--journal") { setlinebuf(stdout) }
// Hook d'une ancienne version, encore présent dans settings.json : il ne fait plus rien.
if arguments.contains("--claude-hook") {
    _ = FileHandle.standardInput.readDataToEndOfFile()
    exit(0)
}
// Montre les changements ; ne les écrit qu'avec --confirmer.
if arguments.contains("--claude-installer") || arguments.contains("--claude-retirer") {
    do {
        let installer = MainActor.assumeIsolated { PilotMonitor.installer }
        let plan = try installer.plan(adding: arguments.contains("--claude-installer"))
        print(plan.isEmpty ? "Rien à changer." : plan.diff)
        if arguments.contains("--confirmer") {
            if let copy = try installer.apply(plan) { print("Copie de l'original : \(copy.path)") }
            MainActor.assumeIsolated { PilotMonitor.removeOldFiles() }
        } else if !plan.isEmpty {
            print("Rien n'est écrit. Pour appliquer, ajoute --confirmer.")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}

if arguments.contains("--pilote-seul") {
    setlinebuf(stdout)
    MainActor.assumeIsolated { PilotMonitor.runAlone() }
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
