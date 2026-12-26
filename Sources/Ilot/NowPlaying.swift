import Foundation

/// Dialogue avec Pont/pont.m, chargé par le perl de macOS. Voir ce fichier pour la raison.
@MainActor
final class NowPlayingBridge {
    struct Line: Decodable {
        var title: String
        var artist: String
        var bundle: String
        var duration: Double
        var elapsed: Double
        var rate: Double
        var stamp: Double
        var artId: Int
        var art: Data?
    }

    var onLine: ((Line) -> Void)?
    var onEnd: (() -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0

    func start() {
        guard let library = Bundle.main.url(forResource: "pont", withExtension: "dylib") else { return }
        let process = Process(), output = Pipe(), orders = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-MDynaLoader", "-e", """
            my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
            my $sym = DynaLoader::dl_find_symbol($lib, "ilot_pont") or die "ilot_pont absent";
            DynaLoader::dl_install_xsub("main::pont", $sym);
            &pont();
            """, library.path]
        process.standardOutput = output
        process.standardInput = orders
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(data) } }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended() } }
        }
        do { try process.run() } catch { return }
        self.process = process
        input = orders.fileHandleForWriting
    }

    func send(_ order: String) {
        guard process?.isRunning == true else { return }
        try? input?.write(contentsOf: Data((order + "\n").utf8))
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[buffer.index(after: end)...])
            if let line = try? JSONDecoder().decode(Line.self, from: line) { onLine?(line) }
        }
    }

    private func ended() {
        process = nil
        input = nil
        buffer = Data()
        onEnd?()
        failures += 1
        guard failures < 4 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
    }
}
