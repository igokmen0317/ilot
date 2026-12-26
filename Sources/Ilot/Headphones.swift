import Foundation

/// Batterie des AirPods et autres casques Bluetooth connectés.
/// Passe par system_profiler, qui la donne sans demander l'accès Bluetooth. Lu seulement à l'ouverture.
@MainActor
final class HeadphonesMonitor: ObservableObject {
    struct Device: Equatable {
        var name: String
        var left: Int?
        var right: Int?
        var box: Int?
        var main: Int?

        /// L'écouteur le plus bas : c'est lui qui s'arrêtera en premier.
        var level: Int? { [left, right, main].compactMap { $0 }.min() }
        var symbol: String {
            if name.localizedCaseInsensitiveContains("AirPods Max") { return "airpodsmax" }
            if name.localizedCaseInsensitiveContains("AirPods Pro") { return "airpodspro" }
            return left != nil || right != nil ? "airpods" : "headphones"
        }
        var detail: String {
            let parts = [("Gauche", left), ("Droite", right), ("Boîtier", box), ("Casque", main)]
                .compactMap { label, value in value.map { "\(label) \($0) %" } }
            return "\(name) : " + parts.joined(separator: ", ")
        }
    }

    @Published var device: Device?
    private var lastRead = Date.distantPast
    private var isDemo = false

    func refresh() {
        guard !isDemo, -lastRead.timeIntervalSinceNow > 20 else { return }
        lastRead = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let device = Self.read().flatMap(Self.parse)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if self?.device != device { self?.device = device } }
            }
        }
    }

    nonisolated private static func read() -> Data? {
        // Exemple enregistré, pour les tests.
        if let sample = ProcessInfo.processInfo.environment["ILOT_BLUETOOTH"] {
            return FileManager.default.contents(atPath: sample)
        }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "5"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    nonisolated private static func parse(_ data: Data) -> Device? {
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let sections = root?["SPBluetoothDataType"] as? [[String: Any]] ?? []
        let connected = sections.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
        for (name, value) in connected.flatMap({ Array($0) }) {
            guard let info = value as? [String: Any] else { continue }
            func level(_ key: String) -> Int? {
                (info["device_batteryLevel" + key] as? String).flatMap { Int($0.filter(\.isNumber)) }
            }
            let device = Device(name: name, left: level("Left"), right: level("Right"),
                                box: level("Case"), main: level("Main"))
            let audio = ["Headphones", "Headset"].contains(info["device_minorType"] as? String ?? "")
            if device.level != nil, audio || device.left != nil || device.right != nil { return device }
        }
        return nil
    }

    func loadDemo() {
        isDemo = true
        device = Device(name: "AirPods Pro", left: 80, right: 75, box: 50)
    }
}
