import Foundation

/// Comment revenir à une conversation précise, selon l'app qui l'héberge.
public enum SessionLink: Equatable, Sendable {
    /// Lien que l'app Claude donne elle-même pour ses sessions.
    case claudeApp(URL)
    /// Lien documenté de l'extension. Il ne marche que dans la fenêtre du bon dossier : on l'ouvre d'abord.
    case vsCode(folder: String, URL)
    /// Onglet reconnu à son terminal (`/dev/ttys003`), par un script.
    case tab(script: String)
    /// Rien de plus précis : l'app au premier plan.
    case app

    public init(source: Source, session: String, directory: String, host: String?, hostSession: String?, terminal: String?) {
        func safe(_ id: String) -> Bool { !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }
        self = .app
        switch source {
        case .claudeApp:
            if let id = hostSession, id.hasPrefix("local_"), safe(id), let url = URL(string: "claude://claude.ai/epitaxy/\(id)") { self = .claudeApp(url) }
        case .vsCode:
            let schemes = ["com.microsoft.VSCode": "vscode", "com.microsoft.VSCodeInsiders": "vscode-insiders"]
            if let scheme = schemes[host ?? ""], safe(session), directory.hasPrefix("/"),
               let url = URL(string: "\(scheme)://anthropic.claude-code/open?session=\(session)") { self = .vsCode(folder: directory, url) }
        case .terminal, .unknown:
            guard let terminal, terminal.wholeMatch(of: #//dev/ttys?[0-9a-z]+/#) != nil else { return }
            if host == "com.apple.Terminal" {
                self = .tab(script: """
                tell application id "com.apple.Terminal"
                  repeat with w in windows
                    repeat with t in tabs of w
                      if tty of t is "\(terminal)" then
                        set selected of t to true
                        set index of w to 1
                        return
                      end if
                    end repeat
                  end repeat
                end tell
                """)
            } else if host == "com.googlecode.iterm2" {
                self = .tab(script: """
                tell application id "com.googlecode.iterm2"
                  repeat with w in windows
                    repeat with t in tabs of w
                      repeat with s in sessions of t
                        if tty of s is "\(terminal)" then
                          select w
                          select t
                          select s
                          return
                        end if
                      end repeat
                    end repeat
                  end repeat
                end tell
                """)
            }
        }
    }
}
