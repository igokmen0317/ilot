import PiloteCore
import SwiftUI

/// Demandes déjà réglées. Un clic rouvre la conversation.
struct JournalView: View {
    @ObservedObject var state: IslandState

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { state.claude.showsJournal = false } label: {
                    Label("Journal", systemImage: "chevron.left").font(.system(size: 12, weight: .semibold)).contentShape(Rectangle())
                }
                .buttonStyle(Soft("journal-retour")).help("Revenir aux sessions").accessibilityLabel("Revenir aux sessions")
                Spacer()
                Button("Effacer", action: state.claude.clearJournal)
                    .buttonStyle(Soft("journal-effacer")).font(.system(size: 11)).foregroundStyle(.gray)
                    .help("Oublier ces demandes. Le journal s'efface aussi quand Îlot quitte")
            }
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 6) { ForEach(state.claude.journal, content: row) }
            }
        }
    }

    private func row(_ entry: JournalEntry) -> some View {
        let result = entry.result, summary = entry.text?.summary ?? entry.tool
        let risky = entry.text?.level == .risky
        return Button { state.claude.reveal(entry) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol(result.verdict))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(color(result.verdict)).frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(summary).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if risky { Text("Risqué").font(.system(size: 10, weight: .bold)).foregroundStyle(.red).fixedSize() }
                    }
                    if let command = entry.text?.command {
                        Text(command.split(whereSeparator: \.isNewline).joined(separator: " ⏎ "))
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(.gray).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(result.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(color(result.verdict))
                    Text("\(entry.project) · \(entry.source) · \(entry.since.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.gray).lineLimit(1)
                }
                .frame(maxWidth: 230, alignment: .trailing)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .modifier(Card(radius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(Soft("journal-\(entry.id)"))
        .help(entry.text?.command ?? summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(result.label), \(summary)\(risky ? ", risqué" : ""), \(entry.project), \(entry.source)")
        .accessibilityValue(Text(entry.since, style: .time))
        .accessibilityHint("Ouvrir cette conversation")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { state.claude.reveal(entry) }
    }

    private func symbol(_ verdict: JournalEntry.Verdict) -> String {
        switch verdict {
        case .accepted: return "checkmark"
        case .refused: return "xmark"
        case .unknown: return "questionmark"
        }
    }

    private func color(_ verdict: JournalEntry.Verdict) -> Color {
        switch verdict {
        case .accepted: return .green
        case .refused: return .red
        case .unknown: return .gray
        }
    }
}
