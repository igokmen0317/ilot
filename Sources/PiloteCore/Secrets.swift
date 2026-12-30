import Foundation

/// Masque ce qui ressemble à un secret avant de garder un texte. Peut masquer à tort, et peut manquer
/// un secret que rien n'annonce : ce n'est pas une garantie.
public enum Secrets {
    public static let mark = "•••"
    /// Au-delà, le texte n'est pas examiné, donc pas gardé.
    static let limit = 20_000

    private static let value = #"((?:"(?:\\.|[^"\\])*"|'[^']*'|\\.|[^\s"'&;|,)}\\]++|["'])+)"#
    /// `$TOKEN` nomme un secret sans le montrer.
    private static let named = #"(?!"?\$(?:\w+|\{\w+\})"?(?:[\s;&|)]|$))(?!"?\$\()"#
    private static let words = #"(?:password|passwd|passphrase|passwort|mot_?de_?passe|secret|token|credentials?|(?:api|access|private|auth|account|encryption|signing)[_-]?key)"#

    /// Le premier groupe de chaque motif est ce qu'il faut cacher.
    private static let patterns: [NSRegularExpression] = [
        #"(-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z))"#,
        // Authorization: Bearer …, Cookie: …
        #"authorization\\?["']?\s*[:=]\s*\\?["']?(?:(?:bearer|basic|token|digest)\s+)?([^\s"'\\]+)"#,
        #"\bbearer\s+([A-Za-z0-9._~+/=-]{8,})"#,
        #"\b(?:set-)?cookie\\?["']?\s*:\s*([^"'\n]+)"#,
        // https://nom:motdepasse@hote
        #"://[^/\s:@"']{0,200}:([^@\s"']+)@"#,
        // PASSWORD=…, "api_key": "…", ?token=…
        words + #"[\w-]*\\?["']?\s*[:=]\s*"# + named + value,
        #"(?<![A-Za-z])(?:PASS|PWD|PASSE)=(?!/)"# + named + value,
        #"[?&](?:key|sig|signature|code|auth)=([^&\s"'#]+)"#,
        // --password …, --api-key=…
        #"(?<![\w-])--?(?:[A-Za-z0-9]+-){0,4}(?:pass|"# + words + #")[\s=]+"# + named + value,
        #"\bpass:([^\s"']+)"#,
        // Options courtes de programmes connus.
        #"\b(?:mysql\w*|mariadb\w*|sshpass)\b[^|;&\n]{0,300}?\s-p\s?"# + named + value,
        #"\b(?:docker|podman|npm|helm|az)\b[^|;&\n]{0,100}?\blogin\b[^|;&\n]{0,300}?\s-p\s*"# + named + value,
        #"\bredis-cli\b[^|;&\n]{0,300}?\s-a\s*"# + named + value,
        #"(?:^|\s)(?:-u|--user|--proxy-user)[\s=]*["']?[^\s:"'/]{1,200}:([^\s"']+)"#,
        // Formats connus : OpenAI, Anthropic, GitHub, GitLab, Slack, AWS, Google, npm, PyPI, Hugging Face, Stripe, JWT.
        #"(?<![A-Za-z0-9])((?:sk-[\w-]{16,}|gh[pousr]_\w{20,}|github_pat_\w{20,}|glpat-[\w-]{16,}|xox[a-z]-[\w-]{10,}|(?:AKIA|ASIA)[0-9A-Z]{16}|AIza[\w-]{30,}|ya29\.[\w.-]+|npm_\w{30,}|pypi-[\w-]{30,}|hf_\w{20,}|[srp]k_(?:live|test)_\w+|eyJ[\w-]+\.[\w-]+(?:\.[\w-]*)?))"#,
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    /// Longue suite mêlant majuscules, minuscules et chiffres. Un identifiant de commit reste lisible.
    private static let random = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_-])((?=[A-Za-z0-9_-]*[a-z])(?=[A-Za-z0-9_-]*[A-Z])(?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{32,}+)"#)

    public static func mask(_ text: String) -> String { mask([text])[0] }

    /// Un secret reconnu dans un des textes est aussi caché dans les autres.
    public static func mask(_ texts: [String]) -> [String] {
        var found = Set<String>()
        var result = texts.map { text -> String in
            var text = String(text.prefix(limit))
            for pattern in patterns + [random] {
                let all = NSRange(text.startIndex..., in: text)
                for match in pattern.matches(in: text, range: all).reversed() {
                    guard let range = Range(match.range(at: 1), in: text) else { continue }
                    let secret = text[range].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    guard !secret.isEmpty, secret != mark else { continue }
                    if secret.count >= 4 { found.insert(secret) }
                    text.replaceSubrange(range, with: mark)
                }
            }
            return text
        }
        for secret in found.sorted(by: { $0.count > $1.count }) {
            for i in result.indices { result[i] = result[i].replacingOccurrences(of: secret, with: mark) }
        }
        return result
    }
}
