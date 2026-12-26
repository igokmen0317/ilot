import AppKit
import EventKit

/// Événements restants de la journée. Lus à l'ouverture de l'îlot et quand le calendrier change.
@MainActor
final class CalendarMonitor: ObservableObject {
    struct Item: Identifiable, Equatable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var color: NSColor
    }

    enum Access { case unknown, granted, denied }

    @Published var items: [Item] = []
    @Published private(set) var access = CalendarMonitor.currentAccess
    private var store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var isDemo = false

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    private static var currentAccess: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .notDetermined: return .unknown
        default: return .denied
        }
    }

    func ask() {
        guard access == .unknown else { return openSettings() }
        NSApp.activate(ignoringOtherApps: true)
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Un magasin créé avant l'autorisation reste vide.
                    self?.store = EKEventStore()
                    self?.refresh()
                }
            }
        }
    }

    private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func refresh() {
        guard !isDemo else { return }
        access = Self.currentAccess
        guard access == .granted else { items = []; return }
        let now = Date(), day = Calendar.current.startOfDay(for: now)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: day) else { return }
        items = store.events(matching: store.predicateForEvents(withStart: day, end: end, calendars: nil))
            .filter { $0.endDate > now && $0.status != .canceled }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .map {
                Item(id: "\($0.eventIdentifier ?? "")-\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Sans titre",
                     start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay, color: $0.calendar?.color ?? .systemBlue)
            }
    }

    func openApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func loadDemo() {
        isDemo = true
        access = .granted
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ hour: Double) -> Date { day + hour * 3600 }
        items = [Item(id: "1", title: "Anniversaire de Léa", start: day, end: day + 86400, allDay: true, color: .systemPink),
                 Item(id: "2", title: "Point d'équipe", start: at(10), end: at(10.5), allDay: false, color: .systemBlue),
                 Item(id: "3", title: "Dentiste", start: at(17.5), end: at(18), allDay: false, color: .systemGreen)]
    }
}
