import Foundation

struct GitRemote: Equatable, Sendable {
    let name: String
    /// As Git resolves it, with the shortcuts of the user replaced. It may hold a password: never show it.
    var url: String
    var pushURL: String
}

/// How the user wants a repository to reach its site, when what the app guesses is not enough.
struct GitLinks: Equatable, Sendable {
    /// Empty: guessed from the address.
    var provider = ""
    /// Regular expression; its first group, or all of it, goes in place of `$1` in `issueURL`.
    var issuePattern = ""
    var issueURL = ""
}

/// The pages of a repository on its site, built from the address of a remote. Only http and https addresses come out of
/// here, without user names or passwords, because the address is chosen by whoever made the repository.
struct GitSite: Equatable, Sendable {
    enum Provider: String, CaseIterable, Sendable {
        case github, gitlab, bitbucket
        var label: String {
            switch self {
            case .github: "GitHub"
            case .gitlab: "GitLab"
            case .bitbucket: "Bitbucket"
            }
        }
    }

    /// `https://github.com/owner/repository`, already encoded.
    let base: String
    /// `owner/repository`, encoded.
    let path: String
    /// Nil for a site whose pages are not known.
    let provider: Provider?

    init?(remote: String, provider chosen: String = "") {
        var scheme = "https", host: String, path: String, port: Int?
        if remote.contains("://") {
            guard let parts = URLComponents(string: remote), let name = parts.host, let kind = parts.scheme?.lowercased(),
                  ["http", "https", "ssh", "git", "git+ssh"].contains(kind) else { return nil }
            // The port of ssh is not the one of the site.
            if kind == "http" || kind == "https" { (scheme, port) = (kind, parts.port) }
            (host, path) = (name, parts.path)
        } else {
            // user@host:path
            guard let colon = remote.firstIndex(of: ":") else { return nil }
            host = String(remote[..<colon].split(separator: "@", omittingEmptySubsequences: false).last ?? "")
            path = String(remote[remote.index(after: colon)...])
        }
        host = host.lowercased()
        // ssh through the port of https
        host = ["ssh.github.com": "github.com", "altssh.gitlab.com": "gitlab.com", "altssh.bitbucket.org": "bitbucket.org"][host] ?? host
        // Without a dot it is a nickname from the configuration of ssh, or a disk of Windows.
        guard host.contains("."), host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        guard !path.isEmpty else { return nil }
        self.path = Self.encoded(path)
        base = "\(scheme)://\(host)\(port.map { ":\($0)" } ?? "")/\(self.path)"
        provider = Provider(rawValue: chosen) ?? Provider.allCases.first { host.contains($0.rawValue) }
    }

    private var owner: String { String(path.prefix { $0 != "/" }) }

    func commit(_ id: String) -> String? {
        switch provider {
        case .github: "\(base)/commit/\(id)"
        case .gitlab: "\(base)/-/commit/\(id)"
        case .bitbucket: "\(base)/commits/\(id)"
        case nil: nil
        }
    }

    /// Also for a tag.
    func tree(_ name: String) -> String? {
        switch provider {
        case .github: "\(base)/tree/\(Self.encoded(name))"
        case .gitlab: "\(base)/-/tree/\(Self.encoded(name))"
        case .bitbucket: "\(base)/src/\(Self.encoded(name))"
        case nil: nil
        }
    }

    /// The page where the user chooses whether to make a fork.
    var fork: String? {
        switch provider {
        case .github, .bitbucket: "\(base)/fork"
        case .gitlab: "\(base)/-/forks/new"
        case nil: nil
        }
    }

    var issue: String? {
        switch provider {
        case .github, .bitbucket: "\(base)/issues/$1"
        case .gitlab: "\(base)/-/issues/$1"
        case nil: nil
        }
    }

    /// The page to propose `branch` of this site to `target`, a branch of `destination`.
    func pullRequest(from branch: String, to target: String, of destination: GitSite) -> String? {
        switch provider {
        case .github:
            return "\(destination.base)/compare/\(Self.encoded(target))...\(destination == self ? "" : owner + ":")\(Self.encoded(branch))?expand=1"
        case .gitlab:
            // The other project would have to be named by its number: GitLab proposes the original of a fork by itself.
            let same = destination == self ? "&merge_request%5Btarget_branch%5D=\(Self.query(target))" : ""
            return "\(base)/-/merge_requests/new?merge_request%5Bsource_branch%5D=\(Self.query(branch))\(same)"
        case .bitbucket:
            return "\(base)/pull-requests/new?source=\(Self.query(branch))&dest=\(Self.query(destination.path + "::" + target))"
        case nil: return nil
        }
    }

    private static func encoded(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: ";"))) ?? ""
    }
    private static func query(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")) ?? ""
    }

    // MARK: Issues

    /// The issues named in a text, each once, with their pages.
    static func issues(in text: String, links: GitLinks, site: GitSite?) -> [(name: String, url: String)] {
        let template = links.issueURL.isEmpty ? site?.issue ?? "" : links.issueURL
        guard template.hasPrefix("https://") || template.hasPrefix("http://"),
              let pattern = try? NSRegularExpression(pattern: links.issuePattern.isEmpty ? "#(\\d+)" : links.issuePattern) else { return [] }
        var found: [(name: String, url: String)] = []
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), !whole.isEmpty else { continue }
            let number = match.numberOfRanges > 1 ? Range(match.range(at: 1), in: text) ?? whole : whole
            let url = template.replacingOccurrences(of: "$1", with: query(String(text[number])))
            if !found.contains(where: { $0.url == url }) { found.append((String(text[whole]), url)) }
        }
        return Array(found.prefix(5))
    }
}
