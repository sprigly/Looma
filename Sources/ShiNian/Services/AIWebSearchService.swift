import Foundation

// MARK: - Provider-Native Web Search Strategy & Zero-Key Fallback Tools

enum NativeWebSearchMode: Equatable, Sendable {
    case geminiNativeGoogleSearch
    case anthropicNativeWebSearch
    case qwenEnableSearch
    case zhipuWebSearchTool
    case openRouterWebPlugin
    case openAISearchOptions
    case clientFallback

    var usesServerNativeSearch: Bool {
        self != .clientFallback
    }

    var shortLabel: String {
        switch self {
        case .geminiNativeGoogleSearch: return "Gemini 原生 Google Search"
        case .anthropicNativeWebSearch: return "Claude 原生 Web Search"
        case .qwenEnableSearch: return "通义千问原生联网搜索"
        case .zhipuWebSearchTool: return "智谱 GLM 原生联网搜索"
        case .openRouterWebPlugin: return "OpenRouter 原生 Web 插件"
        case .openAISearchOptions: return "OpenAI 原生搜索模型"
        case .clientFallback: return "内置免密联网检索兜底"
        }
    }
}

struct WebSearchResultItem: Equatable, Sendable {
    let title: String
    let url: String
    let snippet: String
}

struct FetchedWebpageResult: Equatable, Sendable {
    let url: String
    let title: String
    let text: String
    let truncated: Bool
}

enum AIWebSearchError: LocalizedError, Equatable {
    case emptyQuery
    case unsafeOrInvalidURL
    case networkFailure(String)

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "搜索关键词不能为空。"
        case .unsafeOrInvalidURL:
            return "仅允许访问公开的 HTTP/HTTPS 网页地址（已拦截本地或内网地址）。"
        case .networkFailure(let detail):
            return "联网请求失败：\(detail)"
        }
    }
}

enum AIWebSearchService {

    /// Determines whether the configured provider/protocol accepts a native server-side web search parameter,
    /// or should fall back to Looma's built-in zero-key client web search tool (preventing HTTP 400 on
    /// DeepSeek / Ollama / generic third-party relays).
    static func resolveMode(
        provider: AIProviderPreset,
        proto: AIProtocolKind,
        baseURL: String,
        modelName: String
    ) -> NativeWebSearchMode {
        let lowerBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        switch proto {
        case .geminiNative:
            return .geminiNativeGoogleSearch
        case .anthropicMessages:
            return .anthropicNativeWebSearch
        case .openAICompatible:
            if provider == .qwen || lowerBase.contains("dashscope.aliyuncs.com") || lowerBase.contains("dashscope-intl.aliyuncs.com") {
                return .qwenEnableSearch
            }
            if provider == .zhipu || lowerBase.contains("open.bigmodel.cn") || lowerBase.contains("api.z.ai") {
                return .zhipuWebSearchTool
            }
            if provider == .openRouter || lowerBase.contains("openrouter.ai") {
                return .openRouterWebPlugin
            }
            if lowerModel.contains("search-preview") || lowerModel.hasSuffix("-search") || lowerModel.contains(":online") {
                return .openAISearchOptions
            }
            return .clientFallback
        }
    }

    static func resolveMode(for settings: AppSettings) -> NativeWebSearchMode {
        resolveMode(
            provider: settings.aiProvider,
            proto: settings.aiProtocol,
            baseURL: settings.effectiveAIBaseURL,
            modelName: settings.aiModelName
        )
    }

    /// Injects provider-native search parameters into an OpenAI-compatible `/chat/completions` JSON body.
    /// Returns true if a native parameter was injected (so caller knows it can auto-retry without it on HTTP 400).
    @discardableResult
    static func applyOpenAINativeSearch(
        to body: inout [String: Any],
        mode: NativeWebSearchMode
    ) -> Bool {
        switch mode {
        case .qwenEnableSearch:
            body["enable_search"] = true
            return true
        case .zhipuWebSearchTool:
            body["tools"] = [
                [
                    "type": "web_search",
                    "web_search": [
                        "enable": true,
                        "search_result": true
                    ]
                ]
            ]
            return true
        case .openRouterWebPlugin:
            body["plugins"] = [["id": "web"]]
            return true
        case .openAISearchOptions:
            body["web_search_options"] = [:] as [String: Any]
            // OpenAI search-preview models reject temperature
            body.removeValue(forKey: "temperature")
            return true
        case .geminiNativeGoogleSearch, .anthropicNativeWebSearch, .clientFallback:
            return false
        }
    }

    @discardableResult
    static func applyAnthropicNativeSearch(to body: inout [String: Any]) -> Bool {
        body["tools"] = [
            [
                "type": "web_search_20250305",
                "name": "web_search",
                "max_uses": 5
            ]
        ]
        return true
    }

    @discardableResult
    static func applyGeminiNativeSearch(to body: inout [String: Any]) -> Bool {
        body["tools"] = [
            ["google_search": [:] as [String: Any]]
        ]
        return true
    }

    /// Heuristic to detect when an upstream relay or older model rejects a native web-search parameter.
    static func isLikelyUnsupportedSearchParamError(statusCode: Int, snippet: String) -> Bool {
        guard statusCode == 400 || statusCode == 422 else { return false }
        let lower = snippet.lowercased()
        let hints = [
            "enable_search", "web_search", "google_search", "plugins",
            "unknown field", "unrecognized", "extra inputs", "unsupported",
            "not supported", "invalid tool", "tools"
        ]
        return hints.contains(where: { lower.contains($0) })
    }

    // MARK: - Provider Grounding / Citation Extraction

    static func extractGeminiGroundingSources(from candidate: [String: Any]) -> [(title: String, url: String)] {
        guard let meta = candidate["groundingMetadata"] as? [String: Any],
              let chunks = meta["groundingChunks"] as? [[String: Any]] else {
            return []
        }
        var out: [(String, String)] = []
        for chunk in chunks {
            guard let web = chunk["web"] as? [String: Any],
                  let uri = web["uri"] as? String, !uri.isEmpty else { continue }
            let title = (web["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append((title?.isEmpty == false ? title! : uri, uri))
        }
        return out
    }

    static func extractOpenAICitationSources(from json: [String: Any]) -> [(title: String, url: String)] {
        var out: [(String, String)] = []
        if let citations = json["citations"] as? [String] {
            for url in citations where url.hasPrefix("http://") || url.hasPrefix("https://") {
                out.append((url, url))
            }
        }
        if let choices = json["choices"] as? [[String: Any]], let first = choices.first {
            for containerKey in ["delta", "message"] {
                if let obj = first[containerKey] as? [String: Any],
                   let annotations = obj["annotations"] as? [[String: Any]] {
                    for ann in annotations {
                        if let uc = ann["url_citation"] as? [String: Any],
                           let url = uc["url"] as? String, !url.isEmpty {
                            let title = (uc["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                            out.append((title?.isEmpty == false ? title! : url, url))
                        }
                    }
                }
            }
        }
        return out
    }

    static func formatAppendedSourcesMarkdown(
        _ sources: [(title: String, url: String)],
        existingContent: String
    ) -> String {
        var seen = Set<String>()
        var unique: [(title: String, url: String)] = []
        for item in sources {
            let cleanURL = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanURL.isEmpty,
                  cleanURL.hasPrefix("http://") || cleanURL.hasPrefix("https://"),
                  !existingContent.contains(cleanURL),
                  seen.insert(cleanURL).inserted else { continue }
            let cleanTitle = item.title
                .replacingOccurrences(of: "[", with: "(")
                .replacingOccurrences(of: "]", with: ")")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            unique.append((cleanTitle.isEmpty ? cleanURL : cleanTitle, cleanURL))
            if unique.count >= 8 { break }
        }
        guard !unique.isEmpty else { return "" }
        let lines = unique.map { "- [\($0.title)](\($0.url))" }.joined(separator: "\n")
        return "\n\n---\n**参考来源**\n\(lines)"
    }

    // MARK: - Strict Public Web URL Guard (SSRF Prevention)

    static func isPublicWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawHost.isEmpty else {
            return false
        }

        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost

        if host == "localhost"
            || host == "::1"
            || host == "0.0.0.0"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".lan")
            || host.hasPrefix("fe80:")
            || host.hasPrefix("fc")
            || host.hasPrefix("fd") {
            return false
        }

        // Check numeric IPv4 ranges
        let octets = host.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4 && octets.allSatisfy({ (0...255).contains($0) }) {
            let a = octets[0], b = octets[1]
            if a == 0 || a == 10 || a == 127 { return false }
            if a == 169 && b == 254 { return false }
            if a == 172 && (16...31).contains(b) { return false }
            if a == 192 && b == 168 { return false }
            if a == 100 && (64...127).contains(b) { return false }
        }
        return true
    }

    // MARK: - Zero-Key Built-In Web Search (Bing RSS + DuckDuckGo Lite Fallback)

    static func searchWeb(
        query: String,
        limit: Int = 5,
        session: URLSession = .shared
    ) async throws -> [WebSearchResultItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIWebSearchError.emptyQuery }
        let clampedLimit = max(1, min(8, limit))

        // 1. Primary: Bing RSS (fast, clean XML, works reliably both inside China and globally without CAPTCHA)
        if let bingResults = try? await searchViaBingRSS(query: trimmed, limit: clampedLimit, session: session),
           !bingResults.isEmpty {
            return bingResults
        }

        // 2. Fallback: DuckDuckGo Lite HTML
        let ddgResults = try await searchViaDuckDuckGoLite(query: trimmed, limit: clampedLimit, session: session)
        return ddgResults
    }

    private static func searchViaBingRSS(
        query: String,
        limit: Int,
        session: URLSession
    ) async throws -> [WebSearchResultItem] {
        var comps = URLComponents(string: "https://www.bing.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "format", value: "rss"),
            URLQueryItem(name: "q", value: query)
        ]
        guard let url = comps.url else { throw AIWebSearchError.unsafeOrInvalidURL }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AIWebSearchError.networkFailure("Bing HTTP 异常")
        }
        let xml = String(decoding: data, as: UTF8.self)
        return parseBingRSSItems(xml, limit: limit)
    }

    static func parseBingRSSItems(_ xml: String, limit: Int) -> [WebSearchResultItem] {
        guard let itemRegex = try? NSRegularExpression(pattern: "<item>([\\s\\S]*?)</item>", options: [.caseInsensitive]) else {
            return []
        }
        let ns = xml as NSString
        let matches = itemRegex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        var results: [WebSearchResultItem] = []

        for m in matches {
            guard m.numberOfRanges > 1 else { continue }
            let block = ns.substring(with: m.range(at: 1))
            let title = cleanHTMLText(extractXMLTag("title", in: block))
            let link = decodeHTMLEntities(extractXMLTag("link", in: block)).trimmingCharacters(in: .whitespacesAndNewlines)
            let desc = cleanHTMLText(extractXMLTag("description", in: block))
            guard !title.isEmpty, !link.isEmpty,
                  let parsedURL = URL(string: link), isPublicWebURL(parsedURL) else { continue }
            results.append(WebSearchResultItem(title: title, url: link, snippet: desc))
            if results.count >= limit { break }
        }
        return results
    }

    private static func searchViaDuckDuckGoLite(
        query: String,
        limit: Int,
        session: URLSession
    ) async throws -> [WebSearchResultItem] {
        var comps = URLComponents(string: "https://lite.duckduckgo.com/lite/")!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.url else { throw AIWebSearchError.unsafeOrInvalidURL }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AIWebSearchError.networkFailure("搜索服务暂不可用")
        }
        let html = String(decoding: data, as: UTF8.self)
        return parseDuckDuckGoLiteHTML(html, limit: limit)
    }

    static func parseDuckDuckGoLiteHTML(_ html: String, limit: Int) -> [WebSearchResultItem] {
        guard let linkRegex = try? NSRegularExpression(
            pattern: "<a[^>]*class=[\"'][^\"']*result-link[^\"']*[\"'][^>]*href=[\"']([^\"']+)[\"'][^>]*>([\\s\\S]*?)</a>",
            options: [.caseInsensitive]
        ) else { return [] }
        let snippetRegex = try? NSRegularExpression(
            pattern: "<td[^>]*class=[\"'][^\"']*result-snippet[^\"']*[\"'][^>]*>([\\s\\S]*?)</td>",
            options: [.caseInsensitive]
        )

        let ns = html as NSString
        let linkMatches = linkRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        let snippetMatches = snippetRegex?.matches(in: html, range: NSRange(location: 0, length: ns.length)) ?? []

        var results: [WebSearchResultItem] = []
        for (idx, m) in linkMatches.enumerated() {
            guard m.numberOfRanges > 2 else { continue }
            var rawURL = decodeHTMLEntities(ns.substring(with: m.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawURL.hasPrefix("//") { rawURL = "https:" + rawURL }
            if let comps = URLComponents(string: rawURL),
               let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value {
                rawURL = uddg
            }
            let title = cleanHTMLText(ns.substring(with: m.range(at: 2)))
            let snippet: String
            if idx < snippetMatches.count && snippetMatches[idx].numberOfRanges > 1 {
                snippet = cleanHTMLText(ns.substring(with: snippetMatches[idx].range(at: 1)))
            } else {
                snippet = ""
            }
            guard !title.isEmpty, let url = URL(string: rawURL), isPublicWebURL(url) else { continue }
            results.append(WebSearchResultItem(title: title, url: rawURL, snippet: snippet))
            if results.count >= limit { break }
        }
        return results
    }

    // MARK: - Webpage Content Fetcher (SSRF-Safe + Clean Text Extraction)

    static func fetchWebpage(
        urlString: String,
        maxChars: Int = 7500,
        session: URLSession = .shared
    ) async throws -> FetchedWebpageResult {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), isPublicWebURL(url) else {
            throw AIWebSearchError.unsafeOrInvalidURL
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,text/plain,application/json;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")

        let (data, resp) = try await session.data(for: req)
        if let finalURL = resp.url, !isPublicWebURL(finalURL) {
            throw AIWebSearchError.unsafeOrInvalidURL
        }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw AIWebSearchError.networkFailure("HTTP \(code)")
        }

        let cappedData = data.count > 512_000 ? data.prefix(512_000) : data
        let raw = String(decoding: cappedData, as: UTF8.self)
        let title = cleanHTMLText(extractXMLTag("title", in: raw))
        let plain = extractReadableText(fromHTML: raw)

        let truncated = plain.count > maxChars
        let finalText = truncated ? String(plain.prefix(maxChars)) + "\n…（正文过长，已截断）" : plain

        return FetchedWebpageResult(
            url: resp.url?.absoluteString ?? trimmed,
            title: title.isEmpty ? (resp.url?.host ?? trimmed) : title,
            text: finalText,
            truncated: truncated
        )
    }

    // MARK: - HTML Cleaning Helpers

    static func extractReadableText(fromHTML html: String) -> String {
        var text = html
        for tag in ["script", "style", "noscript", "svg", "iframe"] {
            if let rx = try? NSRegularExpression(pattern: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", options: [.caseInsensitive]) {
                text = rx.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ")
            }
        }
        if let blockRx = try? NSRegularExpression(pattern: "</?(p|div|br|li|h[1-6]|tr|section|article|blockquote)[^>]*>", options: [.caseInsensitive]) {
            text = blockRx.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "\n")
        }
        text = cleanHTMLText(text, preserveLineBreaks: true)
        return text
    }

    private static func extractXMLTag(_ tag: String, in text: String) -> String {
        guard let rx = try? NSRegularExpression(pattern: "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>", options: [.caseInsensitive]) else {
            return ""
        }
        let ns = text as NSString
        guard let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return "" }
        var inner = ns.substring(with: m.range(at: 1))
        if inner.hasPrefix("<![CDATA[") && inner.hasSuffix("]]>") {
            inner = String(inner.dropFirst(9).dropLast(3))
        }
        return inner
    }

    static func cleanHTMLText(_ raw: String, preserveLineBreaks: Bool = false) -> String {
        var s = raw
        if let tagRx = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            s = tagRx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
        }
        s = decodeHTMLEntities(s)
        if preserveLineBreaks {
            let lines = s
                .replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .map { $0.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return lines.joined(separator: "\n")
        } else {
            return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        var s = input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        if let numRx = try? NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);", options: []) {
            let ns = s as NSString
            let matches = numRx.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let codeStr = ns.substring(with: m.range(at: 1))
                let val: UInt32? = codeStr.lowercased().hasPrefix("x")
                    ? UInt32(codeStr.dropFirst(), radix: 16)
                    : UInt32(codeStr, radix: 10)
                if let val, let scalar = UnicodeScalar(val) {
                    let replacement = String(scalar)
                    if let range = Range(m.range, in: s) {
                        s.replaceSubrange(range, with: replacement)
                    }
                }
            }
        }
        return s
    }
}
