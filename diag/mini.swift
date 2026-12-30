// TEMPORAIRE. Surveille les processus dont on lui donne le numéro, comme Îlot, et rien d'autre.
import Dispatch
import Foundation
let mode = CommandLine.arguments[1]
var sources: [DispatchSourceProcess] = []
Thread.detachNewThread {
    while let line = readLine(), let pid = Int32(line) {
        guard mode != "temoin" else { continue }
        DispatchQueue.main.async {
            let s = DispatchSource.makeProcessSource(identifier: pid, eventMask: mode == "exit" ? .exit : .fork, queue: .main)
            s.setEventHandler {}
            sources.append(s)
            s.resume()
        }
    }
}
RunLoop.main.run()
