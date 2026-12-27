import Darwin
import Foundation
import PiloteCore

// Lancé par Claude Code à chaque événement. Sort toujours avec le code 0, et n'écrit rien
// sauf une réponse donnée dans l'îlot : sinon, Claude se comporte comme si Pilote n'existait pas.

/// Quoi qu'il arrive ensuite, le programme s'arrête à l'échéance.
func stop(after seconds: Double) {
    var timer = itimerval()
    timer.it_value = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1_000_000))
    setitimer(ITIMER_REAL, &timer, nil)
}

signal(SIGPIPE, SIG_IGN)
signal(SIGTERM) { _ in _exit(0) }
signal(SIGALRM) { _ in _exit(0) }

// Tout lire d'abord, même sans app : Claude ne doit pas écrire dans un tuyau fermé.
stop(after: 2)
let input = FileHandle.standardInput.readDataToEndOfFile()
stop(after: 0.2)
let start = DispatchTime.now().uptimeNanoseconds

let environment = ProcessInfo.processInfo.environment
if let home = environment["HOME"], let socket = LocalSocket.connect(to: LocalSocket.path(home: home)),
   let message = HookMessage.encode(hook: input, entrypoint: environment["CLAUDE_CODE_ENTRYPOINT"],
                                    host: environment["__CFBundleIdentifier"],
                                    hostSession: environment["CLAUDE_CODE_HOST_SESSION_ID"], process: Processes.launcher(), date: Date()) {
    let sent = LocalSocket.send(message, on: socket, within: 0.2)
    // Seule une demande d'autorisation attend. Claude l'affiche aussi de son côté : la première réponse compte.
    if sent, HookMessage(data: message)?.waits == true {
        // 200 ms en tout pour savoir si l'app est là.
        let spent = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        stop(after: Double(HookInstaller.patience - 10))
        if let answer = LocalSocket.answer(on: socket, shownWithin: max(0, 0.2 - spent)) { FileHandle.standardOutput.write(answer.decision) }
    }
}
_exit(0)
