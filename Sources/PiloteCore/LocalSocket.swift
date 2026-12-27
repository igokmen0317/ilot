import Darwin
import Foundation

/// Prise locale entre `pilote-hook` et l'app. Un fichier du Mac, jamais le réseau.
public enum LocalSocket {
    /// Dossier lisible par son propriétaire seul.
    public static func folder(home: String) -> String { home + "/Library/Application Support/Ilot/pilote" }
    public static func path(home: String) -> String { folder(home: home) + "/pilote.sock" }

    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        // Limite de macOS : 103 caractères.
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// L'autre bout appartient-il à la même personne ?
    static func isMine(_ fd: Int32) -> Bool {
        var user = uid_t(), group = gid_t()
        return getpeereid(fd, &user, &group) == 0 && user == geteuid()
    }

    /// nil : personne n'écoute.
    public static func connect(to path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard withAddress(path, { Darwin.connect(fd, $0, $1) }) == 0, isMine(fd) else { close(fd); return nil }
        return fd
    }

    /// L'app a bien affiché la demande : le hook peut attendre.
    static let shown = UInt8(ascii: "v")
    static let codes: [Answer: UInt8] = [.allow: UInt8(ascii: "o"), .deny: UInt8(ascii: "n")]

    /// Attend la réponse à une demande. nil : app fermée, figée, ou réponse laissée à Claude.
    public static func answer(on fd: Int32, shownWithin seconds: Double) -> Answer? {
        _ = fcntl(fd, F_SETFL, 0)
        func byte(_ timeout: Int32) -> UInt8? {
            var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0), result: UInt8 = 0
            while true {
                let ready = poll(&wait, 1, timeout)
                if ready < 0, errno == EINTR { continue }
                guard ready > 0, read(fd, &result, 1) == 1 else { return nil }
                return result
            }
        }
        guard byte(Int32(seconds * 1000)) == shown, let code = byte(-1) else { return nil }
        return codes.first { $0.value == code }?.key
    }

    /// Envoie tout ou abandonne à l'échéance. Ne ferme pas.
    @discardableResult
    public static func send(_ data: Data, on fd: Int32, within seconds: Double) -> Bool {
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let deadline = DispatchTime.now() + seconds
        return data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let n = write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if n > 0 { sent += n; continue }
                guard n < 0, errno == EAGAIN || errno == EINTR else { return false }
                let left = Double(deadline.uptimeNanoseconds) - Double(DispatchTime.now().uptimeNanoseconds)
                guard left > 0 else { return false }
                var wait = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                poll(&wait, 1, Int32(left / 1_000_000) + 1)
            }
            return true
        }
    }
}

/// Hook en attente d'une réponse. À n'utiliser que depuis le fil principal.
public final class PendingHook: @unchecked Sendable {
    private var fd: Int32
    private var watch: DispatchSourceRead?

    init(fd: Int32) { self.fd = fd }
    deinit { close() }

    /// La demande est affichée. `gone` est appelé si le hook s'en va : réponse donnée dans Claude, ou délai dépassé.
    public func hold(gone: @escaping () -> Void) {
        guard fd >= 0, watch == nil else { return }
        let fd = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            // Le hook n'écrit plus rien : une lecture possible signifie qu'il est parti.
            guard let self, self.fd >= 0 else { return }
            self.close()
            gone()
        }
        source.setCancelHandler { Darwin.close(fd) }
        watch = source
        source.resume()
        write(LocalSocket.shown)
    }

    /// Faux si le hook n'est plus là pour la transmettre.
    public func send(_ answer: Answer) -> Bool {
        defer { close() }
        return fd >= 0 && write(LocalSocket.codes[answer]!)
    }

    /// Sans réponse : la demande reste ouverte dans Claude.
    public func close() {
        guard fd >= 0 else { return }
        if let watch { watch.cancel() } else { Darwin.close(fd) }
        fd = -1
        watch = nil
    }

    @discardableResult
    private func write(_ byte: UInt8) -> Bool {
        var byte = byte
        return Darwin.write(fd, &byte, 1) == 1
    }
}

/// Reçoit les messages un par un, dans l'ordre. Attend sans minuteur.
public final class SocketServer: @unchecked Sendable {
    public enum Failure: LocalizedError {
        case alreadyRunning, pathTooLong, folder, system(Int32)
        public var errorDescription: String? {
            switch self {
            case .alreadyRunning: return "Une autre copie d'Îlot suit déjà Claude Code."
            case .pathTooLong: return "Le chemin de ton dossier personnel est trop long pour une prise locale."
            case .folder: return "Le dossier de Pilote ne peut pas être réservé à ton compte."
            case .system(let code): return "Prise locale impossible : \(String(cString: strerror(code)))"
            }
        }
    }

    private let path: String
    private let queue = DispatchQueue(label: "pilote.prise", qos: .userInitiated)
    private let source: DispatchSourceRead

    /// `receive` est appelé hors du fil principal.
    public init(path: String, receive: @escaping @Sendable (Data, PendingHook) -> Void) throws {
        self.path = path
        try Self.secure((path as NSString).deletingLastPathComponent)
        if let other = LocalSocket.connect(to: path) { close(other); throw Failure.alreadyRunning }
        // Reste d'une app arrêtée brutalement.
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.system(errno) }
        guard let bound = LocalSocket.withAddress(path, { bind(fd, $0, $1) }) else { close(fd); throw Failure.pathTooLong }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 128) == 0 else {
            let code = errno
            close(fd)
            throw Failure.system(code)
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            while case let client = accept(fd, nil, nil), client >= 0 {
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                // Fermé tout seul si personne ne le garde.
                let hook = PendingHook(fd: client)
                if let data = Self.read(client) { receive(data, hook) }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    public func stop() {
        guard !source.isCancelled else { return }
        source.cancel()
        unlink(path)
    }

    private static func secure(_ folder: String) throws {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        // Ni un lien, ni le dossier de quelqu'un d'autre.
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
              chmod(folder, 0o700) == 0 else { throw Failure.folder }
    }

    /// Un client muet ou trop bavard est abandonné : il ne doit pas retarder les suivants.
    private static func read(_ fd: Int32) -> Data? {
        guard LocalSocket.isMine(fd) else { return nil }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let deadline = DispatchTime.now() + 0.25
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count <= HookMessage.largest {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n == 0 { return data }
            if n > 0 {
                data.append(contentsOf: buffer[0..<n])
                if buffer[n - 1] == UInt8(ascii: "\n") { return data }
                continue
            }
            guard errno == EAGAIN || errno == EINTR else { return nil }
            let left = Double(deadline.uptimeNanoseconds) - Double(DispatchTime.now().uptimeNanoseconds)
            guard left > 0 else { return nil }
            var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            poll(&wait, 1, Int32(left / 1_000_000) + 1)
        }
        return nil
    }
}
