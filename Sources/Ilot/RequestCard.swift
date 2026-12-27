import AppKit
import PiloteCore
import SwiftUI

/// Une demande de Claude Code : ce qu'elle va faire, son contenu exact, et la réponse.
struct RequestCard: View {
    @ObservedObject var state: IslandState
    let card: PilotCard
    /// Rang et total, si plusieurs demandes attendent.
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(.yellow)
                Text(card.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text("\(card.source) · \(card.tool)").font(.system(size: 12)).foregroundStyle(.gray).lineLimit(1)
                Spacer()
                if count > 1 { Text("1 sur \(count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.yellow) }
                Text(card.since, style: .timer).font(.system(size: 11).monospacedDigit()).foregroundStyle(.gray)
                    .multilineTextAlignment(.trailing).frame(width: 48, alignment: .trailing)
            }
            if let review = card.review {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(review.level.name, systemImage: symbol(review.level))
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(color(review.level).opacity(0.22), in: Capsule())
                        .foregroundStyle(color(review.level)).fixedSize()
                    Text(review.summary).font(.system(size: 13, weight: .semibold)).lineLimit(2).help(review.summary)
                }
                let details = (review.reasons + review.notes).joined(separator: " · ")
                if !details.isEmpty {
                    Text(details).font(.system(size: 11)).foregroundStyle(.gray).lineLimit(2).help(details)
                }
                ExactText(lines: review.lines)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Lecture de la demande…").font(.system(size: 12)).foregroundStyle(.gray)
                Spacer()
            }
            HStack(spacing: 8) {
                button(card.place, .white.opacity(0.12)) { state.claude.leave(card) }
                    .help("Laisse la demande ouverte dans Claude et t'y amène")
                Spacer()
                if card.doubtful { Text("Peut-être déjà réglée").font(.system(size: 11)).foregroundStyle(.yellow) }
                if card.canAnswer {
                    button("Refuser", .white.opacity(0.18)) { state.answer(card, .deny) }.help("⌃⌘N")
                    if let review = card.review, review.level < .risky {
                        button("Accepter", .green.opacity(0.55)) { state.answer(card, .allow) }.help("⌃⌘O")
                    } else if card.review != nil {
                        HoldButton(title: "Maintenir pour accepter") { state.answer(card, .allow) }
                    }
                } else {
                    Text("Réponds dans Claude").font(.system(size: 12)).foregroundStyle(.gray)
                }
            }
        }
        .padding(12)
        .modifier(Card(radius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Demande de \(card.project), \(card.source)")
    }

    private func button(_ title: String, _ fill: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14).frame(height: 28)
                .background(fill, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(Soft("demande-\(card.id)-\(title)"))
    }

    private func symbol(_ level: RiskLevel) -> String {
        switch level {
        case .reading: return "eye.fill"
        case .toCheck: return "magnifyingglass"
        case .risky: return "exclamationmark.triangle.fill"
        }
    }

    private func color(_ level: RiskLevel) -> Color {
        switch level {
        case .reading: return .green
        case .toCheck: return .yellow
        case .risky: return .red
        }
    }
}

/// Demande un appui d'une seconde, pour une action risquée.
struct HoldButton: View {
    let title: String
    let action: () -> Void
    @StateObject private var hold = Hold()

    /// `@State` est une macro absente des outils en ligne de commande d'Apple.
    final class Hold: ObservableObject {
        @Published var pressed = false
        var pending: DispatchWorkItem?
        /// VoiceOver ne peut pas maintenir : il faut confirmer.
        @Published var armed: Date?
    }

    var body: some View {
        Text(title).font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14).frame(height: 28)
            .background(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Color.red.opacity(0.35)
                    GeometryReader { box in
                        Color.red.opacity(0.7).frame(width: hold.pressed ? box.size.width : 0)
                            .animation(hold.pressed ? .linear(duration: 1) : .easeOut(duration: 0.15), value: hold.pressed)
                    }
                }
            }
            .clipShape(Capsule()).contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    // Glisser hors du bouton annule.
                    let away = abs(drag.translation.width) > 40 || abs(drag.translation.height) > 20
                    if away { stop() } else if !hold.pressed, drag.translation == .zero { start() }
                }
                .onEnded { _ in stop() })
            .onDisappear(perform: stop)
            .help("Maintiens le bouton une seconde")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hold.armed == nil ? "Accepter, action risquée" : "Confirmer : accepter l'action risquée")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if let armed = hold.armed, (1...15).contains(Date().timeIntervalSince(armed)) { action() } else { hold.armed = Date() }
            }
    }

    private func start() {
        hold.pressed = true
        let work = DispatchWorkItem { hold.pressed = false; action() }
        hold.pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func stop() {
        hold.pending?.cancel()
        hold.pending = nil
        hold.pressed = false
    }
}

/// Texte complet : passe à la ligne et défile, sans jamais être coupé.
struct ExactText: NSViewRepresentable {
    let lines: [Review.Line]

    final class Memory { var lines: [Review.Line] = [] }
    func makeCoordinator() -> Memory { Memory() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(white: 0.06, alpha: 1)
        // Toujours visible quand il reste du texte à lire.
        scroll.scrollerStyle = .legacy
        scroll.autohidesScrollers = true
        scroll.scrollerKnobStyle = .light
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.setAccessibilityLabel("Contenu exact de la demande")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.lines != lines, let text = scroll.documentView as? NSTextView else { return }
        context.coordinator.lines = lines
        let isDiff = lines.contains { $0.kind != .plain }
        let result = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        for (i, line) in lines.enumerated() {
            let (mark, color): (String, NSColor) = switch line.kind {
            case .plain: (isDiff ? "  " : "", .white)
            case .added: ("+ ", .systemGreen)
            case .removed: ("− ", .systemRed)
            }
            result.append(NSAttributedString(string: mark + line.text + (i < lines.count - 1 ? "\n" : ""), attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), .foregroundColor: color, .paragraphStyle: paragraph]))
        }
        text.textStorage?.setAttributedString(result)
        text.scrollToBeginningOfDocument(nil)
    }
}
