import SwiftUI

struct IslandView: View {
    @ObservedObject var state: IslandState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if state.expanded {
                ExpandedView(state: state)
                    .frame(width: state.expandedSize.width, height: state.expandedSize.height)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
            } else {
                CollapsedView(state: state)
                    .frame(width: state.collapsedSize.width, height: state.collapsedSize.height)
                    .contentShape(Rectangle())
                    .onTapGesture { state.activate() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Îlot")
                    .accessibilityValue(state.summary)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { state.activate(hold: 10) }
                    .transition(.opacity)
            }
        }
        .frame(width: state.size.width, height: state.size.height, alignment: .top)
        .background(.black)
        .clipShape(shape)
        .contentShape(shape)
        .dropDestination(for: URL.self) { urls, _ in
            state.addToShelf(urls)
            return urls.contains(where: \.isFileURL)
        } isTargeted: { targeted in
            state.dropTargeted = targeted
            if targeted {
                state.open()
                state.tab = .shelf
            }
        }
        .overlay(shape.stroke(.blue, lineWidth: state.dropTargeted ? 2 : 0))
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.8), value: state.size)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private var shape: UnevenRoundedRectangle {
        let radius: CGFloat = state.expanded ? 26 : 11
        return UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
    }
}

// MARK: - Replié

/// Le centre reste vide : il est caché par l'encoche physique.
struct CollapsedView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        if state.hasActivity {
            HStack(spacing: 0) {
                left.frame(width: IslandState.wing)
                Spacer(minLength: 0)
                right.frame(width: IslandState.wing)
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(maxHeight: .infinity)
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var left: some View {
        if let flash = state.flash {
            Image(systemName: flash.symbol).foregroundStyle(flash.tint)
        } else if !state.claude.waiting.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: "hand.raised.fill")
                Text("\(state.claude.waiting.count)")
            }
            .foregroundStyle(.yellow)
        } else if state.memory.level == .critical {
            Image(systemName: Tab.memory.symbol).foregroundStyle(.red)
        } else if state.timer.isActive {
            Image(systemName: "timer").foregroundStyle(.orange)
        } else if !state.claude.working.isEmpty {
            Image(systemName: "terminal.fill").foregroundStyle(.cyan)
        } else {
            if let artwork = state.media.track?.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "music.note").foregroundStyle(.pink)
            }
        }
    }

    @ViewBuilder private var right: some View {
        if let flash = state.flash {
            Text(flash.text).foregroundStyle(flash.tint).fixedSize()
        } else if !state.claude.waiting.isEmpty {
            if state.claude.working.isEmpty {
                Text(state.claude.waitingName).foregroundStyle(.yellow).fixedSize()
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "terminal.fill")
                    Text("\(state.claude.working.count)")
                }
                .foregroundStyle(.cyan)
            }
        } else if state.memory.level == .critical {
            Text("RAM").foregroundStyle(.red)
        } else if state.timer.isActive {
            Text(state.timer.label).foregroundStyle(.orange)
        } else if !state.claude.working.isEmpty {
            HStack(spacing: 4) {
                Text("\(state.claude.working.count)")
                Pulse(symbol: "ellipsis")
            }
            .foregroundStyle(.cyan)
        } else {
            Pulse(symbol: "waveform")
                .foregroundStyle(.pink)
        }
    }
}

// MARK: - Déplié

struct ExpandedView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: max(state.notch.height, 32))
            Group {
                switch state.tab {
                case .home: HomeView(state: state)
                case .claude: ClaudeView(state: state)
                case .calendar: CalendarView(state: state)
                case .shelf: ShelfView(state: state)
                case .clipboard: ClipboardView(state: state)
                case .memory: MemoryView(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(EdgeInsets(top: 8, leading: 20, bottom: 18, trailing: 20))
        }
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 4) {
            ForEach(Tab.permanent, id: \.self) { tab in
                Button { state.tab = tab } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 32, height: 24)
                        .background(state.tab == tab ? Color.white.opacity(0.16) : .clear, in: Capsule())
                        .foregroundStyle(state.tab == tab ? .white : .gray)
                        .contentShape(Capsule())
                        .overlay(alignment: .topTrailing) {
                            if tab == .claude, state.tab != .claude, !state.claude.waiting.isEmpty {
                                Image(systemName: "hand.raised.fill").font(.system(size: 8)).foregroundStyle(.yellow)
                            }
                        }
                }
                .buttonStyle(Soft("onglet-\(tab.rawValue)"))
                .onHover { state.hover(tab, $0) }
                .help(tab.title)
                .accessibilityLabel(tab.title)
            }
            Spacer()
            if state.memory.level != .normal {
                Button(action: state.openMemory) {
                    HStack(spacing: 4) {
                        Image(systemName: Tab.memory.symbol)
                        Text("RAM")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(state.memory.level.tint.opacity(state.tab == .memory ? 0.3 : 0.16), in: Capsule())
                    .foregroundStyle(state.memory.level.tint)
                    .contentShape(Capsule())
                }
                .buttonStyle(Soft("memoire"))
                .padding(.trailing, 8)
                .help("\(state.memory.level.label) : voir les apps")
                .accessibilityLabel(state.memory.level.label)
            }
            if let device = state.headphones.device, let level = device.level {
                HStack(spacing: 4) {
                    Image(systemName: device.symbol)
                    Text("\(level) %").monospacedDigit()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(level <= 20 ? .red : .white)
                .padding(.trailing, 8)
                .help(device.detail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(device.detail)
            }
            if let percent = state.battery.percent {
                HStack(spacing: 4) {
                    if state.battery.charging { Image(systemName: "bolt.fill") }
                    Text("\(percent) %").monospacedDigit()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(state.battery.charging ? .green : percent <= 20 ? .red : .white)
            }
        }
        .padding(.horizontal, 18)
    }
}

struct HomeView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        HStack(spacing: 14) {
            media.frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Card())
            timer.frame(width: 190).frame(maxHeight: .infinity).modifier(Card())
        }
    }

    @ViewBuilder private var media: some View {
        if state.media.denied {
            VStack(spacing: 10) {
                Text("Autorise Îlot à piloter ton lecteur dans Réglages › Confidentialité › Automatisation")
                    .font(.system(size: 12)).multilineTextAlignment(.center)
                pill("Ouvrir les Réglages", state.media.openSettings)
            }
            .padding(12)
        } else if let track = state.media.track {
            VStack(alignment: .leading, spacing: 8) {
                Button(action: state.media.reveal) {
                    HStack(spacing: 12) {
                        cover(track)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(track.artist).font(.system(size: 12)).foregroundStyle(.gray).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Soft("media-ouvrir"))
                .help("Ouvrir l'app qui joue")
                if track.duration > 0 { ProgressRow(media: state.media, track: track) }
                HStack(spacing: 22) {
                    control("backward.fill", "Précédent", state.media.previous)
                    control(state.media.isPlaying ? "pause.fill" : "play.fill",
                            state.media.isPlaying ? "Pause" : "Lecture", state.media.playPause)
                    control("forward.fill", "Suivant", state.media.next)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(12)
        } else if state.media.unknownPlayer != nil {
            VStack(spacing: 10) {
                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.gray)
                pill("Afficher le titre en cours", state.media.askCurrent)
            }
        } else {
            Placeholder(symbol: "music.note", text: "Lance une musique ou une vidéo")
        }
    }

    private func cover(_ track: Track) -> some View {
        Group {
            if let artwork = track.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.08))
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private func control(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18)).frame(width: 32, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(Soft("media-\(symbol)"))
        .accessibilityLabel(label)
    }

    private var timer: some View {
        VStack(spacing: 10) {
            if state.timer.isActive {
                Text(state.timer.label)
                    .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.orange)
                HStack(spacing: 8) {
                    pill("+5 min") { state.timer.add(minutes: 5) }
                    pill("Arrêter") { state.timer.cancel() }
                }
            } else {
                Label("Minuteur", systemImage: "timer").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 6) {
                    ForEach([5, 15, 25], id: \.self) { minutes in
                        pill("\(minutes) min") { state.timer.start(minutes: minutes) }
                    }
                }
            }
        }
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(.white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(Soft("pilule-\(title)"))
    }
}

/// Barre d'avancement. Ne se redessine qu'une fois par seconde, et seulement îlot ouvert.
struct ProgressRow: View {
    let media: MediaMonitor
    let track: Track

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let position = track.position(at: context.date)
            HStack(spacing: 8) {
                Text(clock(position)).frame(width: 42, alignment: .leading)
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white).frame(width: area.size.width * position / track.duration)
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { media.seek(to: $0.location.x / area.size.width) })
                }
                .frame(height: 14)
                Text("-" + clock(track.duration - position)).frame(width: 42, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.gray)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Avancement")
            .accessibilityValue("\(clock(position)) sur \(clock(track.duration))")
        }
    }

    private func clock(_ seconds: Double) -> String {
        let all = Int(seconds)
        return all >= 3600 ? String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60)
                           : String(format: "%d:%02d", all / 60, all % 60)
    }
}

struct CalendarView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        if state.calendar.access != .granted {
            VStack(spacing: 10) {
                Text(state.calendar.access == .denied
                     ? "Autorise Îlot dans Réglages › Confidentialité › Calendriers"
                     : "Voir tes événements du jour")
                    .font(.system(size: 12))
                Button(action: state.calendar.ask) {
                    Text(state.calendar.access == .denied ? "Ouvrir les Réglages" : "Afficher mon calendrier")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(.white.opacity(0.18), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(Soft("calendrier-acces"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Card())
        } else if state.calendar.items.isEmpty {
            Placeholder(symbol: "calendar", text: "Plus rien de prévu aujourd'hui").modifier(Card())
        } else {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) { ForEach(state.calendar.items, content: row) }
            }
        }
    }

    private func row(_ item: CalendarMonitor.Item) -> some View {
        Button(action: state.calendar.openApp) {
            HStack(spacing: 10) {
                Capsule().fill(Color(nsColor: item.color)).frame(width: 4, height: 16)
                Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(item.allDay ? "Toute la journée" : "\(hour(item.start)) – \(hour(item.end))")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.gray)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .modifier(Card(radius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(Soft("calendrier-\(item.id)"))
        .help("Ouvrir Calendrier")
    }

    private func hour(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

struct ClaudeView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        let app = state.claude.app, t3 = state.claude.t3
        if let card = state.claude.card {
            RequestCard(state: state, card: card, count: state.claude.cards.filter { !$0.doubtful }.count).id(card.id)
        } else if state.claude.showsJournal {
            JournalView(state: state)
        } else if state.claude.journal.isEmpty, state.claude.sessions.isEmpty, state.claude.installed, state.claude.problem == nil, app.enabled, app.trusted,
                  t3.enabled ? !t3.unreadable : !t3.available {
            Placeholder(symbol: "terminal", text: "Tes sessions Claude Code\(t3.enabled ? ", tes fils T3 Code" : "") et les réponses en cours dans l'app Claude apparaîtront ici")
                .modifier(Card())
        } else {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    if app.needsPermission {
                        setup("App Claude", "Coche Îlot dans Réglages › Confidentialité › Accessibilité",
                              "Ouvrir", app.openSettings)
                    }
                    if let problem = state.claude.problem {
                        setup("Claude Code", problem, "Réessayer", state.claude.retry)
                    }
                    if state.claude.status == .outdated {
                        setup("Claude Code", "Les hooks viennent d'une autre version d'Îlot", "Mettre à jour…", state.claude.toggle)
                    }
                    ForEach(state.claude.cards) { card in
                        setup(card.project, "Demande peut-être déjà réglée dans Claude · \(card.tool)", "Revoir") {
                            state.claude.reopened = card.id
                        }
                    }
                    if t3.unreadable {
                        setup("T3 Code", "Cette version de T3 Code n'est pas reconnue par Îlot", "Désactiver", t3.toggle)
                    }
                    ForEach(state.claude.requests, content: request)
                    ForEach(state.claude.sessions.filter { session in
                        !state.claude.requests.contains { $0.session == session.id }
                    }, content: row)
                    if !state.claude.journal.isEmpty {
                        let count = state.claude.journal.count
                        setup("Journal", count == 1 ? "Une demande réglée" : "\(count) demandes réglées", "Voir") { state.claude.showsJournal = true }
                    }
                    if state.claude.sessions.isEmpty {
                        if state.claude.status == .absent || state.claude.status == .unreadable {
                            setup("Claude Code", "Ajoute des hooks à ~/.claude/settings.json, après t'avoir montré lesquels",
                                  "Activer…", state.claude.toggle)
                        }
                        if !app.enabled {
                            setup("App Claude", "Voir quand une réponse est finie. Demande l'accès Accessibilité",
                                  "Activer", app.toggle)
                        }
                        if !t3.enabled, t3.available {
                            setup("T3 Code", "Voir les fils qui travaillent, t'attendent ou ont fini. Lecture seule",
                                  "Activer", t3.toggle)
                        }
                    }
                }
            }
        }
    }

    private func setup(_ title: String, _ detail: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.gray).lineLimit(1)
            }
            Spacer()
            Button(action: action) {
                Text(button)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.white.opacity(0.18), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(Soft("claude-\(title)-\(button)"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .modifier(Card(radius: 10))
    }

    private func request(_ request: ClaudeRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(.yellow)
                Text(request.project)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                if request.answerable {
                    choice("Refuser", .white.opacity(0.18), request, allow: false)
                    choice("Autoriser", .green.opacity(0.55), request, allow: true)
                }
            }
            Text(request.detail)
                .font(.system(size: 11, design: .default))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .modifier(Card(radius: 12))
    }

    private func choice(_ title: String, _ color: Color, _ request: ClaudeRequest, allow: Bool) -> some View {
        Button { state.claude.answer(request, allow: allow) } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 76, height: 26)
                .background(color, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(Soft("demande-\(request.id)-\(allow)"))
    }

    private func row(_ session: ClaudeSession) -> some View {
        Button { state.claude.reveal(session) } label: {
            HStack(spacing: 10) {
                // Un symbole par état : la couleur ne suffit pas.
                Image(systemName: symbol(session.status))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(color(session.status)).frame(width: 14)
                Text(session.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(session.label).font(.system(size: 12)).foregroundStyle(.gray).lineLimit(1)
                Spacer()
                Text(session.source).font(.system(size: 11)).foregroundStyle(.gray).lineLimit(1).fixedSize()
                Text(session.since, style: .timer)
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.gray)
                    .multilineTextAlignment(.trailing).frame(width: 48, alignment: .trailing)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .modifier(Card(radius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(Soft("claude-\(session.id)"))
        .help("Ouvrir cette conversation")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.project), \(session.source), \(session.label)")
        .accessibilityValue(Text(session.since, style: .relative))
        .accessibilityHint("Ouvrir cette conversation")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { state.claude.reveal(session) }
    }

    private func symbol(_ status: ClaudeSession.Status) -> String {
        switch status {
        case .waiting: return "hand.raised.fill"
        case .working: return "ellipsis"
        case .failed: return "exclamationmark.triangle.fill"
        case .done: return "checkmark"
        case .idle: return "moon.fill"
        }
    }

    private func color(_ status: ClaudeSession.Status) -> Color {
        switch status {
        case .waiting: return .yellow
        case .working: return .cyan
        case .failed: return .red
        case .done: return .green
        case .idle: return .gray
        }
    }
}

struct MemoryView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        let level = state.memory.level
        VStack(alignment: .leading, spacing: 6) {
            Text(level.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(level == .normal ? .gray : level.tint)
            ForEach(state.memory.apps, content: row)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ app: MemoryMonitor.App) -> some View {
        Button { state.memory.reveal(app) } label: {
            HStack(spacing: 10) {
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                Text(app.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Text(app.size).font(.system(size: 12).monospacedDigit()).foregroundStyle(.gray)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .modifier(Card(radius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(Soft("memoire-\(app.id)"))
        .help("Afficher l'app")
    }
}

struct ShelfView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        if state.shelf.isEmpty {
            Placeholder(symbol: "tray.and.arrow.down", text: "Glisse des fichiers ici pour les garder sous la main")
                .modifier(Card())
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(state.shelf, id: \.self, content: item) }
                }
                HStack {
                    Button { airDrop(state.shelf) } label: {
                        Label("AirDrop", systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.white.opacity(0.14), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(Soft("etagere-airdrop"))
                    .help("Envoyer tous les fichiers de l'étagère")
                    Spacer()
                    Button("Tout retirer") { state.shelf.removeAll() }
                        .buttonStyle(Soft("etagere-vider")).font(.system(size: 11)).foregroundStyle(.gray)
                }
            }
        }
    }

    private func airDrop(_ urls: [URL]) {
        let files = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        // La fenêtre AirDrop appartient à Îlot : sans ceci, elle s'ouvrirait derrière les autres.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: files)
    }

    private func item(_ url: URL) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 52, height: 52)
            Text(url.lastPathComponent).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
        }
        .frame(width: 88)
        .padding(.vertical, 8)
        .modifier(Card())
        .overlay(alignment: .topTrailing) {
            Button { state.shelf.removeAll { $0 == url } } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14)).foregroundStyle(.white, .gray.opacity(0.6))
                    .padding(5).contentShape(Rectangle())
            }
            .buttonStyle(Soft("etagere-\(url.path)"))
            .help("Retirer de l'étagère")
            .accessibilityLabel("Retirer \(url.lastPathComponent)")
        }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Envoyer par AirDrop") { airDrop([url]) }
            Button("Ouvrir") { NSWorkspace.shared.open(url) }
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Retirer") { state.shelf.removeAll { $0 == url } }
        }
        .help(url.path)
    }
}

struct ClipboardView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        if state.clipboard.items.isEmpty {
            Placeholder(symbol: "doc.on.clipboard",
                        text: state.clipboard.enabled ? "Les textes copiés apparaîtront ici"
                                                      : "Historique désactivé dans le menu d'Îlot")
                .modifier(Card())
        } else {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(state.clipboard.items, id: \.self) { text in
                        Button {
                            state.clipboard.copy(text)
                            state.copied = text
                        } label: {
                            HStack {
                                Text(preview(text))
                                    .font(.system(size: 12)).lineLimit(1)
                                Spacer()
                                if state.copied == text {
                                    Label("Copié", systemImage: "checkmark")
                                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.green)
                                } else {
                                    Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(.gray)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .modifier(Card(radius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(Soft("presse-\(text.hashValue)"))
                        .help("Copier de nouveau")
                    }
                }
            }
            .task(id: state.copied) {
                guard state.copied != nil, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                state.copied = nil
            }
        }
    }

    /// Une ligne lisible, même pour un texte très long ou sur plusieurs lignes.
    private func preview(_ text: String) -> String {
        text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

// MARK: - Éléments communs

/// Icône qui s'anime par paliers. `symbolEffect` redessine à chaque image de l'écran
/// et coûtait à lui seul plusieurs pour cent de processeur, en continu pendant la musique.
struct Pulse: View {
    let symbol: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Image(systemName: symbol)
        } else {
            TimelineView(.periodic(from: .now, by: 0.6)) { context in
                let step = Int(context.date.timeIntervalSinceReferenceDate / 0.6) % 3
                // Changer `variableValue` d'une même image lance une animation à chaque pas : on garde
                // les trois images, et on n'en montre qu'une.
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: symbol, variableValue: Double(i + 1) / 3).opacity(i == step ? 1 : 0)
                    }
                }
                .transaction { $0.animation = nil }
            }
        }
    }
}

/// Bouton survolé. Partagé plutôt que gardé dans un `@State` : depuis le SDK macOS 27, `@State` est
/// une macro absente des outils en ligne de commande, et l'app ne compilerait plus sans Xcode.
@MainActor
final class Hover: ObservableObject {
    static let shared = Hover()
    @Published var id: String?
}

/// Bouton sans décor qui réagit au survol et au clic. `id` doit être unique dans l'îlot.
struct Soft: ButtonStyle {
    let id: String
    init(_ id: String) { self.id = id }

    func makeBody(configuration: Configuration) -> some View { Face(id: id, configuration: configuration) }

    private struct Face: View {
        let id: String
        let configuration: Configuration
        @ObservedObject var hover: Hover = .shared

        var body: some View {
            configuration.label
                .brightness(hover.id == id ? 0.12 : 0)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .onHover { inside in
                    if inside { hover.id = id } else if hover.id == id { hover.id = nil }
                }
                .animation(.easeOut(duration: 0.12), value: hover.id == id)
        }
    }
}

struct Card: ViewModifier {
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content.background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct Placeholder: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20))
            Text(text).font(.system(size: 12)).multilineTextAlignment(.center)
        }
        .foregroundStyle(.gray)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
