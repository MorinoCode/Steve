import Foundation

/// Reasons a cloud base URL can be rejected before anything is sent to it.
public enum CloudEndpointError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case credentialsNotAllowed
    case queryOrFragmentNotAllowed
    case insecureRemoteHost
    case repeatedChatCompletionsPath

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Enter a base URL like https://api.openai.com/v1."
        case .credentialsNotAllowed:
            return "Remove the username and password from the base URL."
        case .queryOrFragmentNotAllowed:
            return "Remove the query string and fragment from the base URL."
        case .insecureRemoteHost:
            return "Use https:// for remote servers. http:// is allowed only on this device or a private local network."
        case .repeatedChatCompletionsPath:
            return "Enter the base URL without repeated /chat/completions paths."
        }
    }
}

/// Validates and normalizes OpenAI-compatible base URLs.
///
/// Rules:
/// - Remote servers must use HTTPS. HTTP is allowed only for loopback,
///   private network addresses, and `.local` hosts.
/// - Credentials, query strings, fragments, and whitespace are rejected.
/// - A pasted `/chat/completions` suffix is removed once so the route is not
///   duplicated. Repeated suffixes are rejected.
public enum CloudEndpoint {
    public static func normalizeBaseURL(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CloudEndpointError.invalidURL }
        if trimmed.contains("?") || trimmed.contains("#") {
            throw CloudEndpointError.queryOrFragmentNotAllowed
        }
        if trimmed.contains(where: { $0.isWhitespace || $0 == "\\" }) {
            throw CloudEndpointError.invalidURL
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            throw CloudEndpointError.invalidURL
        }
        if components.user != nil || components.password != nil {
            throw CloudEndpointError.credentialsNotAllowed
        }
        if components.query != nil || components.fragment != nil {
            throw CloudEndpointError.queryOrFragmentNotAllowed
        }
        if scheme == "http", !isLocalOrPrivateHost(host) {
            throw CloudEndpointError.insecureRemoteHost
        }

        var path = components.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let suffix = "/chat/completions"
        if path.lowercased().hasSuffix(suffix) {
            path = String(path.dropLast(suffix.count))
            while path.hasSuffix("/") {
                path.removeLast()
            }
            if path.lowercased().hasSuffix(suffix) {
                throw CloudEndpointError.repeatedChatCompletionsPath
            }
        }

        // URLComponents keeps IPv6 brackets in `host`; strip them and add one pair back.
        let loweredHost = host
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        let hostPart = loweredHost.contains(":") ? "[\(loweredHost)]" : loweredHost
        let portPart = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(hostPart)\(portPart)\(path)"
    }

    /// Builds the full chat completions URL from a user-entered base URL.
    public static func chatCompletionsURL(baseURL: String) throws -> URL {
        let normalized = try normalizeBaseURL(baseURL)
        guard let url = URL(string: normalized + "/chat/completions") else {
            throw CloudEndpointError.invalidURL
        }
        return url
    }

    /// True for loopback, private network addresses, and `.local` host names.
    public static func isLocalOrPrivateHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "127.0.0.1" || host == "::1" {
            return true
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 {
            let octets = parts.compactMap { Int($0) }
            if octets.count == 4,
               parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
               octets.allSatisfy({ (0...255).contains($0) }) {
                let (a, b) = (octets[0], octets[1])
                return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
            }
        }
        if host.contains(":") {
            // fc00::/7 unique local addresses and fe80::/10 link-local addresses.
            let firstGroup = host.split(separator: ":").first.map(String.init) ?? ""
            if firstGroup.hasPrefix("fc") || firstGroup.hasPrefix("fd") {
                return true
            }
            if firstGroup.hasPrefix("fe"),
               let value = Int(firstGroup, radix: 16),
               (0xfe80...0xfebf).contains(value) {
                return true
            }
            return false
        }
        if host.hasSuffix(".local") {
            let name = host.dropLast(".local".count)
            return !name.isEmpty
                && !name.contains(".")
                && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
        return false
    }
}
