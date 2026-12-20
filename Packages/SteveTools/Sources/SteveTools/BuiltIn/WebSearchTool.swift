import Foundation
import SteveCore

public struct SearchResultItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { url }
    public var title: String
    public var url: String
    public var snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

public protocol WebSearchProvider: Sendable {
    var name: String { get }
    func search(query: String, maxResults: Int) async throws -> [SearchResultItem]
}

/// Default provider using DuckDuckGo's Instant Answer JSON API (no API key needed).
public struct DuckDuckGoSearchProvider: WebSearchProvider {
    public let name = "DuckDuckGo"
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func search(query: String, maxResults: Int) async throws -> [SearchResultItem] {
        var components = URLComponents(string: "https://api.duckduckgo.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "no_html", value: "1"),
            URLQueryItem(name: "skip_disambig", value: "1"),
        ]
        guard let url = components?.url else {
            throw ToolExecutionError.invalidArgument("The search query is not valid.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolExecutionError.executionFailed("The search service did not respond.")
        }
        let payload = try JSONDecoder().decode(DuckDuckGoResponse.self, from: data)
        var results: [SearchResultItem] = []
        if let abstract = payload.AbstractText, !abstract.isEmpty {
            results.append(
                SearchResultItem(
                    title: payload.Heading ?? query,
                    url: payload.AbstractURL ?? "https://duckduckgo.com",
                    snippet: abstract
                )
            )
        }
        for topic in payload.RelatedTopics ?? [] {
            guard let text = topic.Text, let firstURL = topic.FirstURL, !text.isEmpty else { continue }
            let title = text.components(separatedBy: " - ").first ?? text
            results.append(SearchResultItem(title: title, url: firstURL, snippet: text))
            if results.count >= maxResults { break }
        }
        return Array(results.prefix(maxResults))
    }

    private struct DuckDuckGoResponse: Decodable {
        let AbstractText: String?
        let AbstractURL: String?
        let Heading: String?
        let RelatedTopics: [Topic]?

        struct Topic: Decodable {
            let FirstURL: String?
            let Text: String?
        }
    }
}

/// Provider for a user-configured search endpoint.
/// The template must contain `{query}` (for example `https://search.example.com/?q={query}`).
/// The endpoint should return JSON shaped like `{"results":[{"title":…,"url":…,"snippet":…}]}`.
public struct CustomEndpointSearchProvider: WebSearchProvider {
    public let name = "Custom Search Endpoint"
    public var endpointTemplate: String
    public var apiKey: String?
    public var apiKeyHeader: String
    private let session: URLSession

    public init(
        endpointTemplate: String,
        apiKey: String? = nil,
        apiKeyHeader: String = "Authorization",
        session: URLSession = .shared
    ) {
        self.endpointTemplate = endpointTemplate
        self.apiKey = apiKey
        self.apiKeyHeader = apiKeyHeader
        self.session = session
    }

    public func search(query: String, maxResults: Int) async throws -> [SearchResultItem] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let urlString = endpointTemplate.replacingOccurrences(of: "{query}", with: encoded)
        guard let url = URL(string: urlString) else {
            throw ToolExecutionError.invalidArgument("The configured search endpoint is not a valid URL.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            if apiKeyHeader.lowercased() == "authorization" {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            } else {
                request.setValue(apiKey, forHTTPHeaderField: apiKeyHeader)
            }
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolExecutionError.executionFailed("The custom search endpoint returned an error.")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let rawResults = (root["results"] ?? root["items"]) as? [[String: Any]] else {
            throw ToolExecutionError.executionFailed("The custom search endpoint did not return a 'results' array.")
        }
        let results: [SearchResultItem] = rawResults.compactMap { item in
            let title = (item["title"] as? String) ?? ""
            let url = (item["url"] as? String) ?? (item["link"] as? String) ?? ""
            let snippet = (item["snippet"] as? String) ?? (item["content"] as? String) ?? (item["description"] as? String) ?? ""
            guard !url.isEmpty || !title.isEmpty else { return nil }
            return SearchResultItem(title: title.isEmpty ? url : title, url: url, snippet: snippet)
        }
        return Array(results.prefix(maxResults))
    }
}

/// Searches the web through a pluggable provider.
public struct WebSearchTool: SteveTool {
    public let id = "web_search"
    public let name = "web_search"
    public let description = "Search the web for current information and return short snippets with sources."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "query": .string("Search query."),
                "max_results": .integer("Maximum number of results (1 to 5)."),
            ],
            required: ["query"]
        )
    }

    private let provider: any WebSearchProvider

    public init(provider: any WebSearchProvider = DuckDuckGoSearchProvider()) {
        self.provider = provider
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let query = try arguments.requiredString("query")
        let maxResults = min(max(arguments.optionalInt("max_results") ?? 3, 1), 5)
        do {
            let results = try await provider.search(query: query, maxResults: maxResults)
            guard !results.isEmpty else {
                return .success("No web results were found for '\(query)'.", metadata: ["source": provider.name, "count": "0"])
            }
            let text = results.enumerated().map { index, item in
                "\(index + 1). \(item.title) — \(item.snippet) (\(item.url))"
            }.joined(separator: "\n")
            let first = results[0]
            let summary = Self.spokenSummary(from: first.snippet.isEmpty ? first.title : first.snippet)
            return .success(
                "Search results for '\(query)' from \(provider.name):\n\(text)",
                metadata: [
                    "source": provider.name,
                    "count": String(results.count),
                    "title": first.title,
                    "summary": summary,
                ]
            )
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("Web search failed: \(error.localizedDescription)")
        }
    }

    /// Shorten a search snippet so it can be read aloud in one or two sentences.
    static func spokenSummary(from text: String, limit: Int = 240) -> String {
        let cleaned = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > limit else { return cleaned }
        let prefix = String(cleaned.prefix(limit))
        if let lastSpace = prefix.lastIndex(of: " ") {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return prefix + "…"
    }
}
