import Darwin
import Foundation

/// Lecture des processus du Mac, comme le fait `ps`.
public enum Processes {
    private static func info(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard pid > 1, sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    public static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno != ESRCH }

    /// Le processus qui a lancé celui-ci, au-delà d'un éventuel shell.
    public static func launcher() -> Int32? {
        var pid = getppid()
        for _ in 0..<8 {
            guard var found = info(pid) else { return nil }
            let name = withUnsafeBytes(of: &found.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard ["sh", "bash", "zsh", "dash"].contains(name) else { return pid }
            pid = found.kp_eproc.e_ppid
        }
        return nil
    }

    /// Terminal où tourne le processus, par exemple `/dev/ttys003`.
    public static func terminal(of pid: Int32) -> String? {
        guard let device = info(pid)?.kp_eproc.e_tdev, device != -1, let name = devname(device, S_IFCHR) else { return nil }
        let text = String(cString: name)
        return text.hasPrefix("tty") ? "/dev/" + text : nil
    }

    /// Claude a-t-il lancé cette commande depuis `date` ? C'est la preuve qu'elle a été acceptée.
    /// Claude Code lance `zsh -c "… eval '<commande>' < /dev/null …"`. Si cette forme change, la réponse est non.
    public static func isRunning(_ command: String, under parent: Int32, since date: Date) -> Bool {
        let quoted = "eval '" + command.replacingOccurrences(of: "'", with: "'\"'\"'") + "' < /dev/null"
        let bare = "eval " + command + " < /dev/null"
        var children = [Int32](repeating: 0, count: 1024)
        let count = proc_listchildpids(parent, &children, Int32(children.count * MemoryLayout<Int32>.size))
        return children.prefix(max(0, Int(count))).contains { pid in
            guard let start = info(pid)?.kp_proc.p_starttime,
                  Double(start.tv_sec) + Double(start.tv_usec) / 1e6 > date.timeIntervalSince1970,
                  let text = arguments(pid) else { return false }
            return text.contains(quoted) || text.contains(bare)
        }
    }

    private static func arguments(_ pid: Int32) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        // Nombre d'arguments, chemin du programme, arguments, puis variables d'environnement, qu'on ne lit pas.
        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var parts = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var result: [String] = []
        for _ in 0..<argc {
            result.append(String(decoding: parts.prefix { $0 != 0 }, as: UTF8.self))
            parts = parts.drop { $0 != 0 }.dropFirst()
        }
        return result.joined(separator: " ")
    }
}
