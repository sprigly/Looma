import SwiftUI
import AppKit
import WebKit

// MARK: - Document Outline & Duplicate Title Helpers (Unit-Testable)

struct DocumentOutlineHeading: Identifiable, Equatable {
    let id: String
    let level: Int
    let text: String
}

enum MarkdownDocumentTitleHelper {
    /// Removes a leading `# Title` heading for preview display ONLY when it duplicates the document's
    /// editorial hero title, preventing double stacked titles while leaving the underlying `.md` untouched.
    static func strippingDuplicateLeadingH1(from markdown: String, matching title: String) -> String {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else { return markdown }

        let lineBreak = markdown.contains("\r\n") ? "\r\n" : "\n"
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        var idx = 0
        // Preserve optional leading YAML frontmatter (`---` ... `---`)
        if lines.count >= 3,
           lines[0].replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespaces) == "---" {
            let maxScan = min(lines.count, 48)
            var closing: Int? = nil
            var hasKV = false
            for j in 1..<maxScan {
                let t = lines[j].trimmingCharacters(in: .whitespaces)
                if t == "---" || t == "..." {
                    closing = j
                    break
                }
                if !t.isEmpty && !t.hasPrefix("#") && t.contains(":") {
                    hasKV = true
                }
            }
            if let end = closing, end > 1, hasKV {
                idx = end + 1
            }
        }

        // Skip leading blank lines after optional frontmatter
        while idx < lines.count && lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
            idx += 1
        }
        guard idx < lines.count else { return markdown }

        let candidate = lines[idx].trimmingCharacters(in: .whitespaces)
        if candidate.hasPrefix("# ") {
            let h1Text = String(candidate.dropFirst(2))
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
            if h1Text.caseInsensitiveCompare(normalizedTitle) == .orderedSame {
                lines.remove(at: idx)
                // Also trim one immediately following blank line so spacing stays crisp
                if idx < lines.count && lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
                    lines.remove(at: idx)
                }
                return lines.joined(separator: lineBreak)
            }
        }
        return markdown
    }

    /// Extracts H1–H3 outline headings in pure Swift (skipping frontmatter & fenced code blocks)
    /// for instant display and deterministic unit testing.
    static func extractOutlineHeadings(from markdown: String) -> [DocumentOutlineHeading] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var idx = 0
        if lines.count >= 3,
           lines[0].replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespaces) == "---" {
            let maxScan = min(lines.count, 48)
            for j in 1..<maxScan {
                let t = lines[j].trimmingCharacters(in: .whitespaces)
                if t == "---" || t == "..." {
                    idx = j + 1
                    break
                }
            }
        }

        var inFence: Character? = nil
        var result: [DocumentOutlineHeading] = []
        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if let f = inFence {
                if trimmed.count >= 3 && trimmed.allSatisfy({ $0 == f }) {
                    inFence = nil
                }
                idx += 1
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence = trimmed.first
                idx += 1
                continue
            }
            if trimmed.hasPrefix("#") {
                var level = 0
                for ch in trimmed {
                    if ch == "#" { level += 1 } else { break }
                }
                if level >= 1 && level <= 3, trimmed.count > level {
                    let afterHashes = trimmed[trimmed.index(trimmed.startIndex, offsetBy: level)...]
                    if afterHashes.first == " " || afterHashes.first == "\t" {
                        let text = String(afterHashes)
                            .trimmingCharacters(in: .whitespaces)
                            .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
                        if !text.isEmpty {
                            result.append(DocumentOutlineHeading(id: "looma-h-\(result.count)", level: level, text: text))
                        }
                    }
                }
            }
            idx += 1
        }
        return result
    }
}

// MARK: - Pure Swift Markdown Task Checkbox Toggler (Unit-Testable)

enum MarkdownTaskToggler {
    /// Toggles the Nth GFM task list item (`- [ ]` <-> `- [x]`) in `markdown`,
    /// accurately skipping YAML frontmatter and fenced code blocks so indices match
    /// the WebKit Document renderer 1:1.
    static func toggleCheckbox(in markdown: String, at targetIndex: Int) -> String? {
        guard targetIndex >= 0 else { return nil }
        let lineBreak = markdown.contains("\r\n") ? "\r\n" : "\n"
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        var idx = 0
        // 1. Skip optional leading YAML frontmatter (`---` ... `---` or `...`) matching JS extractor
        if lines.count >= 3 {
            let firstLine = lines[0].replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespaces)
            if firstLine == "---" {
                let maxScan = min(lines.count, 48)
                var closingLine: Int? = nil
                var hasKV = false
                for j in 1..<maxScan {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    if t == "---" || t == "..." {
                        closingLine = j
                        break
                    }
                    if !t.isEmpty && !t.hasPrefix("#") && t.contains(":") {
                        hasKV = true
                    }
                }
                if let end = closingLine, end > 1, hasKV {
                    idx = end + 1
                }
            }
        }

        // 2. Scan lines while tracking fenced code blocks (``` / ~~~)
        var inFenceMarker: Character? = nil
        var inFenceCount: Int = 0
        var currentTaskIndex = 0
        let taskRegex = try? NSRegularExpression(
            pattern: #"^([ \t]*(?:>[ \t]*)*[-*+][ \t]+\[)([ xX])(\](?:[ \t]+.*)?)$"#
        )

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // Strip optional blockquote markers when checking fence state
            let quoteStripped = stripLeadingQuotes(trimmed)

            if let marker = inFenceMarker {
                if isFenceClose(quoteStripped, marker: marker, minCount: inFenceCount) {
                    inFenceMarker = nil
                    inFenceCount = 0
                }
                idx += 1
                continue
            }

            if let fence = parseFenceOpen(quoteStripped) {
                inFenceMarker = fence.marker
                inFenceCount = fence.count
                idx += 1
                continue
            }

            if let regex = taskRegex {
                let nsLine = line as NSString
                let fullRange = NSRange(location: 0, length: nsLine.length)
                if let match = regex.firstMatch(in: line, range: fullRange), match.numberOfRanges == 4 {
                    if currentTaskIndex == targetIndex {
                        let prefix = nsLine.substring(with: match.range(at: 1))
                        let state = nsLine.substring(with: match.range(at: 2))
                        let suffix = nsLine.substring(with: match.range(at: 3))
                        let flipped = (state == " ") ? "x" : " "
                        lines[idx] = prefix + flipped + suffix
                        return lines.joined(separator: lineBreak)
                    }
                    currentTaskIndex += 1
                }
            }

            idx += 1
        }

        return nil
    }

    private static func stripLeadingQuotes(_ s: String) -> String {
        var cur = s
        while cur.hasPrefix(">") {
            cur = String(cur.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return cur
    }

    private static func parseFenceOpen(_ trimmed: String) -> (marker: Character, count: Int)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmed {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(count))
        if first == "`" && rest.contains("`") { return nil }
        return (first, count)
    }

    private static func isFenceClose(_ trimmed: String, marker: Character, minCount: Int) -> Bool {
        guard trimmed.count >= minCount else { return false }
        return trimmed.allSatisfy { $0 == marker }
    }
}

// MARK: - Sandbox-Safe Local Asset Scheme Handler (`looma-asset://local?path=...`)

final class LoomaLocalAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "looma-asset"

    private static let allowedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif", "heic", "avif"
    ]

    var baseDirectoryPath: String?
    private let cancelledLock = NSLock()
    private var cancelledTasks: Set<ObjectIdentifier> = []

    /// Resolves a local image reference safely.
    /// - Relative paths (`assets/screenshots/foo.png`) are resolved strictly inside `baseDirectoryPath`;
    ///   any `../` traversal outside the root is rejected.
    /// - Absolute paths (`/Users/.../img.png` or `~/...`) are permitted only for existing image files.
    static func resolveLocalAssetURL(rawPath: String, baseDirectoryPath: String?) -> URL? {
        var cleaned = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.lowercased().hasPrefix("file://") {
            if let fileURL = URL(string: cleaned), fileURL.isFileURL {
                cleaned = fileURL.path
            } else {
                cleaned = String(cleaned.dropFirst("file://".count)).removingPercentEncoding
                    ?? String(cleaned.dropFirst("file://".count))
            }
        }

        // Reject arbitrary URI schemes (http:, javascript:, data:, etc.)
        if cleaned.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil {
            return nil
        }

        let candidateURL: URL
        if cleaned.hasPrefix("~/") {
            let expanded = (cleaned as NSString).expandingTildeInPath
            candidateURL = URL(fileURLWithPath: expanded).standardizedFileURL
        } else if cleaned.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: cleaned).standardizedFileURL
        } else {
            guard let baseDir = baseDirectoryPath, !baseDir.isEmpty else { return nil }
            let baseURL = URL(fileURLWithPath: baseDir, isDirectory: true).standardizedFileURL
            let resolved = baseURL.appendingPathComponent(cleaned).standardizedFileURL
            let basePath = baseURL.path.hasSuffix("/") ? String(baseURL.path.dropLast()) : baseURL.path
            let resolvedPath = resolved.path
            // Strictly block `../` traversal outside the Looma data directory
            guard resolvedPath == basePath || resolvedPath.hasPrefix(basePath + "/") else {
                return nil
            }
            candidateURL = resolved
        }

        let ext = candidateURL.pathExtension.lowercased()
        guard allowedImageExtensions.contains(ext) else { return nil }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidateURL.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }
        return candidateURL
    }

    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "bmp": return "image/bmp"
        case "tiff", "tif": return "image/tiff"
        case "heic": return "image/heic"
        case "avif": return "image/avif"
        default: return "application/octet-stream"
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskKey = ObjectIdentifier(urlSchemeTask as AnyObject)
        cancelledLock.lock()
        cancelledTasks.remove(taskKey)
        cancelledLock.unlock()

        guard let reqURL = urlSchemeTask.request.url,
              let components = URLComponents(url: reqURL, resolvingAgainstBaseURL: false),
              let rawPath = components.queryItems?.first(where: { $0.name == "path" })?.value else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL))
            return
        }

        let baseDir = self.baseDirectoryPath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let fileURL = Self.resolveLocalAssetURL(rawPath: rawPath, baseDirectoryPath: baseDir),
                  let data = try? Data(contentsOf: fileURL) else {
                DispatchQueue.main.async {
                    guard !self.consumeIfCancelled(taskKey) else { return }
                    urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
                }
                return
            }

            let mime = Self.mimeType(for: fileURL)
            let headers = [
                "Content-Type": mime,
                "Content-Length": "\(data.count)",
                "Cache-Control": "no-cache"
            ]
            let response = HTTPURLResponse(
                url: reqURL,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) ?? URLResponse(
                url: reqURL,
                mimeType: mime,
                expectedContentLength: data.count,
                textEncodingName: nil
            )

            DispatchQueue.main.async {
                guard !self.consumeIfCancelled(taskKey) else { return }
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskKey = ObjectIdentifier(urlSchemeTask as AnyObject)
        cancelledLock.lock()
        cancelledTasks.insert(taskKey)
        cancelledLock.unlock()
    }

    private func consumeIfCancelled(_ key: ObjectIdentifier) -> Bool {
        cancelledLock.lock()
        defer { cancelledLock.unlock() }
        return cancelledTasks.remove(key) != nil
    }
}

// MARK: - Full-Spec Document Library HTML Shell

enum DocumentMarkdownShell {
    static func buildHTML() -> String {
        ##"""
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        :root {
          --accent: #3B5BDB;
          --accent-soft: rgba(59, 91, 219, 0.10);
          --accent-border: rgba(59, 91, 219, 0.24);
          --ink-primary: #1C1917;
          --ink-secondary: #57534E;
          --ink-tertiary: #8C857D;
          --surface-muted: rgba(236, 234, 226, 0.72);
          --code-bg: rgba(255, 255, 255, 0.78);
          --code-head: rgba(242, 240, 234, 0.90);
          --border-subtle: rgba(28, 25, 23, 0.10);
          --row-alt: rgba(28, 25, 23, 0.025);
          --row-hover: rgba(59, 91, 219, 0.055);
          --sage: #059669;
          --sage-soft: rgba(16, 185, 129, 0.12);
          --amber: #D97706;
          --amber-soft: rgba(245, 158, 11, 0.13);
          --danger: #DC2626;
          --tok-kw: #6D28D9;
          --tok-str: #047857;
          --tok-cmt: #94A3B8;
          --tok-num: #B45309;
          --tok-prop: #1D4ED8;
          --scrollbar-thumb: rgba(120, 113, 108, 0.30);
        }
        html.dark {
          --accent: #818CF8;
          --accent-soft: rgba(129, 140, 248, 0.15);
          --accent-border: rgba(129, 140, 248, 0.32);
          --ink-primary: #F5F5F4;
          --ink-secondary: #CBD5E1;
          --ink-tertiary: #94A3B8;
          --surface-muted: rgba(255, 255, 255, 0.075);
          --code-bg: rgba(15, 23, 42, 0.42);
          --code-head: rgba(255, 255, 255, 0.075);
          --border-subtle: rgba(255, 255, 255, 0.11);
          --row-alt: rgba(255, 255, 255, 0.032);
          --row-hover: rgba(129, 140, 248, 0.09);
          --sage: #34D399;
          --sage-soft: rgba(16, 185, 129, 0.18);
          --amber: #FBBF24;
          --amber-soft: rgba(245, 158, 11, 0.18);
          --danger: #F87171;
          --tok-kw: #C084FC;
          --tok-str: #34D399;
          --tok-cmt: #64748B;
          --tok-num: #FBBF24;
          --tok-prop: #60A5FA;
          --scrollbar-thumb: rgba(148, 163, 184, 0.32);
        }
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          width: 100%;
          height: 100%;
          background: transparent !important;
          color: var(--ink-primary);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
          font-size: 14.8px;
          line-height: 1.78;
          letter-spacing: 0.005em;
          -webkit-font-smoothing: antialiased;
          overflow: hidden;
        }
        html.serif, html.serif body {
          font-family: "Songti SC", "STSong", "Noto Serif CJK SC", Georgia, "Times New Roman", serif;
          font-size: 15.4px;
          line-height: 1.88;
        }
        html.compact, html.compact body {
          font-size: 13.8px;
          line-height: 1.70;
        }
        #scroller {
          width: 100%;
          height: 100%;
          overflow-y: auto;
          overflow-x: hidden;
          padding: 20px 44px 104px 44px;
          overscroll-behavior: contain;
        }
        html.compact #scroller {
          padding: 22px 26px 76px 26px;
        }
        #scroller::-webkit-scrollbar, .md-table-scroll::-webkit-scrollbar, .md-pre::-webkit-scrollbar {
          width: 7px;
          height: 7px;
        }
        #scroller::-webkit-scrollbar-thumb, .md-table-scroll::-webkit-scrollbar-thumb, .md-pre::-webkit-scrollbar-thumb {
          background: var(--scrollbar-thumb);
          border-radius: 999px;
        }
        #scroller::-webkit-scrollbar-track, .md-table-scroll::-webkit-scrollbar-track, .md-pre::-webkit-scrollbar-track {
          background: transparent;
        }
        #doc-container {
          max-width: var(--reading-max-width, 700px);
          margin: 0 auto;
          user-select: text;
          -webkit-user-select: text;
        }
        html.compact #doc-container {
          max-width: none;
          margin: 0;
        }

        /* Empty Document Prompt */
        .doc-empty {
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          text-align: center;
          padding: 72px 24px;
          gap: 10px;
          color: var(--ink-tertiary);
          user-select: none;
          -webkit-user-select: none;
        }
        .doc-empty-title {
          font-size: 14.5px;
          font-weight: 600;
          color: var(--ink-secondary);
        }
        .doc-empty-sub {
          font-size: 12.5px;
          color: var(--ink-tertiary);
        }
        .doc-empty-btn {
          all: unset;
          margin-top: 6px;
          cursor: pointer;
          font-size: 12.5px;
          font-weight: 600;
          color: var(--accent);
          background: var(--accent-soft);
          border: 1px solid var(--accent-border);
          padding: 6px 14px;
          border-radius: 999px;
          transition: transform 0.12s, background 0.15s;
        }
        .doc-empty-btn:hover { background: var(--accent-border); }
        .doc-empty-btn:active { transform: scale(0.97); }

        /* YAML Frontmatter Chips */
        .md-frontmatter {
          display: flex;
          flex-wrap: wrap;
          gap: 6px;
          padding: 10px 12px;
          margin-bottom: 16px;
          border-radius: 10px;
          background: var(--surface-muted);
          border: 1px solid var(--border-subtle);
        }
        .md-fm-chip {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          font-size: 11.5px;
          padding: 2px 8px;
          border-radius: 6px;
          background: var(--code-bg);
          border: 1px solid var(--border-subtle);
        }
        .md-fm-key {
          font-weight: 600;
          color: var(--ink-tertiary);
        }
        .md-fm-val {
          color: var(--ink-primary);
          font-weight: 500;
        }

        /* Editorial Document Typography (Spacious 65-75 char optimal reading measure) */
        .md-body {
          display: flex;
          flex-direction: column;
          gap: 15px;
          word-break: break-word;
          overflow-wrap: anywhere;
        }
        .md-p { margin: 0; }
        .md-h {
          margin: 18px 0 2px 0;
          font-weight: 750;
          line-height: 1.34;
          color: var(--ink-primary);
          letter-spacing: -0.015em;
        }
        .md-body > .md-h:first-child { margin-top: 0; }
        .md-h1 {
          font-size: 26px;
          padding-bottom: 12px;
          border-bottom: 1px solid var(--border-subtle);
          margin-bottom: 6px;
        }
        .md-h2 {
          font-size: 20px;
          margin-top: 26px;
          margin-bottom: 2px;
        }
        .md-h3 {
          font-size: 16.5px;
          margin-top: 20px;
        }
        .md-h4 { font-size: 14.8px; margin-top: 14px; color: var(--ink-primary); }
        .md-h5, .md-h6 { font-size: 13.5px; color: var(--ink-secondary); }
        .md-hr {
          border: none;
          border-top: 1px solid var(--border-subtle);
          margin: 18px 0;
        }
        .md-inline-code {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 12.4px;
          padding: 1.5px 6px;
          border-radius: 5px;
          background: var(--accent-soft);
          color: var(--accent);
          word-break: break-word;
        }
        html.dark .md-inline-code {
          background: rgba(255, 255, 255, 0.11);
          color: #E2E8F0;
        }
        .md-link {
          color: var(--accent);
          text-decoration: underline;
          text-decoration-color: var(--accent-border);
          text-underline-offset: 3px;
          cursor: pointer;
        }
        .md-link:hover { text-decoration-color: var(--accent); }
        mark {
          background: rgba(250, 204, 21, 0.34);
          color: inherit;
          padding: 0 4px;
          border-radius: 3px;
        }
        kbd {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 11.5px;
          padding: 1.5px 6px;
          border-radius: 5px;
          background: var(--surface-muted);
          border: 1px solid var(--border-subtle);
          box-shadow: 0 1px 0 var(--border-subtle);
        }

        /* Images & Local Attachment Figures */
        .md-figure {
          margin: 4px 0;
          padding: 10px;
          border-radius: 12px;
          background: var(--surface-muted);
          border: 1px solid var(--border-subtle);
          display: flex;
          flex-direction: column;
          gap: 8px;
        }
        .md-figure-img-wrap {
          display: flex;
          justify-content: flex-start;
        }
        .md-img {
          max-width: 100%;
          max-height: 460px;
          object-fit: contain;
          border-radius: 8px;
          border: 1px solid var(--border-subtle);
          display: block;
        }
        .md-img-inline {
          display: inline-block;
          vertical-align: middle;
          max-height: 260px;
          margin: 2px 0;
        }
        .md-figcaption {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          font-size: 12px;
          color: var(--ink-secondary);
          padding: 0 2px;
          user-select: none;
          -webkit-user-select: none;
        }
        .md-fig-label {
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
        }
        .md-img-broken {
          display: inline-flex;
          align-items: center;
          gap: 6px;
          padding: 8px 12px;
          border-radius: 8px;
          background: var(--code-bg);
          border: 1px dashed var(--border-subtle);
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 11.5px;
          color: var(--ink-tertiary);
        }

        /* Lists & Interactive Task Checkboxes */
        .md-list {
          margin: 0;
          padding-left: 24px;
          display: flex;
          flex-direction: column;
          gap: 7px;
        }
        .md-list .md-list { margin-top: 6px; }
        .md-list > li::marker {
          color: var(--accent);
          font-weight: 600;
        }
        .md-task-list {
          list-style: none;
          padding-left: 2px;
        }
        .md-task-item {
          display: flex;
          align-items: flex-start;
          gap: 9px;
        }
        .md-checkbox {
          flex-shrink: 0;
          width: 16px;
          height: 16px;
          margin-top: 4px;
          padding: 0;
          border-radius: 4.5px;
          border: 1.5px solid var(--ink-tertiary);
          background: transparent;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          font-size: 11px;
          font-weight: 800;
          color: #fff;
          transition: background 0.14s, border-color 0.14s, transform 0.1s;
        }
        .md-checkbox-interactive {
          cursor: pointer;
          user-select: none;
          -webkit-user-select: none;
        }
        .md-checkbox-interactive:hover {
          border-color: var(--accent);
          box-shadow: 0 0 0 3px var(--accent-soft);
        }
        .md-checkbox-interactive:active {
          transform: scale(0.92);
        }
        .md-checkbox.checked {
          background: var(--sage);
          border-color: var(--sage);
        }
        .md-task-item.is-done > .md-task-body {
          color: var(--ink-tertiary);
          text-decoration: line-through;
        }
        .md-task-body { flex: 1; min-width: 0; }

        /* Blockquotes & GitHub Callouts */
        .md-quote {
          margin: 2px 0;
          padding: 13px 18px;
          border-left: 3.5px solid var(--amber);
          border-radius: 0 10px 10px 0;
          background: var(--amber-soft);
          color: var(--ink-secondary);
          display: flex;
          flex-direction: column;
          gap: 8px;
        }
        .md-callout {
          border-radius: 11px;
          padding: 14px 18px;
          border-left: 3.5px solid var(--accent);
          background: var(--accent-soft);
        }
        .md-callout-title {
          font-size: 12.5px;
          font-weight: 700;
          margin-bottom: 5px;
          display: flex;
          align-items: center;
          gap: 6px;
          color: var(--accent);
        }
        .md-callout-tip { border-left-color: var(--sage); background: var(--sage-soft); }
        .md-callout-tip .md-callout-title { color: var(--sage); }
        .md-callout-warning { border-left-color: var(--amber); background: var(--amber-soft); }
        .md-callout-warning .md-callout-title { color: var(--amber); }
        .md-callout-caution { border-left-color: var(--danger); background: rgba(220, 38, 38, 0.11); }
        .md-callout-caution .md-callout-title { color: var(--danger); }

        /* Full-Spec Tables (GFM + Raw HTML colspan/rowspan) */
        .md-table-box {
          border: 1px solid var(--border-subtle);
          border-radius: 10px;
          overflow: hidden;
          background: var(--code-bg);
          margin: 2px 0;
        }
        .md-table-bar, .md-code-head {
          display: flex;
          align-items: center;
          justify-content: space-between;
          padding: 5px 12px;
          background: var(--code-head);
          border-bottom: 1px solid var(--border-subtle);
          user-select: none;
          -webkit-user-select: none;
        }
        .md-table-label, .md-code-lang {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 10.5px;
          font-weight: 600;
          color: var(--ink-tertiary);
        }
        .md-mini-btn {
          all: unset;
          cursor: pointer;
          font-size: 11px;
          font-weight: 600;
          color: var(--ink-tertiary);
          padding: 2.5px 8px;
          border-radius: 6px;
          transition: background 0.14s, color 0.14s;
        }
        .md-mini-btn:hover {
          background: var(--accent-soft);
          color: var(--accent);
        }
        .md-mini-btn.copied { color: var(--sage); }
        .md-table-scroll {
          width: 100%;
          overflow-x: auto;
          overflow-y: hidden;
        }
        .md-table, .md-table-scroll table {
          width: 100%;
          border-collapse: collapse;
          font-size: 13.5px;
          line-height: 1.62;
          table-layout: auto;
        }
        .md-table th, .md-table td, .md-table-scroll th, .md-table-scroll td {
          padding: 10px 14px;
          border-bottom: 1px solid var(--border-subtle);
          border-right: 1px solid var(--border-subtle);
          vertical-align: top;
          word-break: break-word;
          overflow-wrap: break-word;
        }
        .md-table th:last-child, .md-table td:last-child, .md-table-scroll th:last-child, .md-table-scroll td:last-child {
          border-right: none;
        }
        .md-table tr:last-child td, .md-table-scroll tbody tr:last-child td {
          border-bottom: none;
        }
        .md-table thead th, .md-table-scroll thead th {
          background: var(--surface-muted);
          color: var(--ink-primary);
          font-weight: 700;
          font-size: 12.5px;
        }
        .md-table tbody tr:nth-child(even), .md-table-scroll tbody tr:nth-child(even) {
          background: var(--row-alt);
        }
        .md-table tbody tr:hover, .md-table-scroll tbody tr:hover {
          background: var(--row-hover);
        }

        /* Code Blocks */
        .md-code-box {
          border: 1px solid var(--border-subtle);
          border-radius: 10px;
          overflow: hidden;
          background: var(--code-bg);
        }
        .md-pre {
          margin: 0;
          padding: 12px 14px;
          overflow-x: auto;
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 12.4px;
          line-height: 1.6;
          color: var(--ink-primary);
          tab-size: 2;
        }
        .tok-kw { color: var(--tok-kw); font-weight: 600; }
        .tok-str { color: var(--tok-str); }
        .tok-cmt { color: var(--tok-cmt); font-style: italic; }
        .tok-num { color: var(--tok-num); }
        .tok-prop { color: var(--tok-prop); }
        .tok-diff-add { display: inline-block; width: 100%; background: rgba(16, 185, 129, 0.16); color: var(--sage); }
        .tok-diff-del { display: inline-block; width: 100%; background: rgba(239, 68, 68, 0.16); color: var(--danger); }
        .tok-meta { color: var(--accent); font-weight: 600; }

        /* Details, Definition Lists, Footnotes, Math */
        .md-details {
          border: 1px solid var(--border-subtle);
          border-radius: 10px;
          padding: 8px 12px;
          background: var(--surface-muted);
        }
        .md-details > summary {
          cursor: pointer;
          font-weight: 600;
          color: var(--ink-primary);
          user-select: none;
        }
        .md-details-body { margin-top: 8px; }
        .md-dl { margin: 0; }
        .md-dl dt { font-weight: 700; color: var(--ink-primary); margin-top: 6px; }
        .md-dl dd { margin: 2px 0 6px 18px; color: var(--ink-secondary); }
        .md-footnotes {
          margin-top: 12px;
          padding-top: 10px;
          border-top: 1px solid var(--border-subtle);
          font-size: 12px;
          color: var(--ink-tertiary);
        }
        .md-footnotes ol { margin: 0; padding-left: 18px; }
        .md-fn-ref { color: var(--accent); font-size: 10.5px; font-weight: 700; margin-left: 2px; }
        .md-math-inline, .md-math-block {
          font-family: "STIXGeneral", "Times New Roman", Georgia, serif;
        }
        .md-math-inline {
          padding: 0 2px;
          font-size: 14.8px;
        }
        .md-math-block {
          text-align: center;
          padding: 12px 16px;
          border-radius: 10px;
          background: var(--surface-muted);
          font-size: 16px;
          overflow-x: auto;
        }
        .md-mfrac {
          display: inline-flex;
          flex-direction: column;
          align-items: center;
          vertical-align: middle;
          margin: 0 2px;
          font-size: 0.9em;
        }
        .md-mnum { border-bottom: 1px solid currentColor; padding: 0 3px 1px 3px; line-height: 1.15; }
        .md-mden { padding: 1px 3px 0 3px; line-height: 1.15; }
        .md-mrad { border-top: 1px solid currentColor; padding: 0 2px; }
        .md-mtext { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; font-size: 0.88em; }
        </style>
        </head>
        <body>
        <div id="scroller">
          <article id="doc-container">
            <div id="doc-root" class="md-body"></div>
          </article>
        </div>
        <script>
        \##(AIChatMarkdownEngine.markdownParserJS)
        </script>
        <script>
        (function() {
          const scroller = document.getElementById('scroller');
          const rootEl = document.getElementById('doc-root');
          let lastDocId = null;
          let pendingRender = null;
          let rafId = 0;

          function postHost(payload) {
            try {
              window.webkit.messageHandlers.loomaDoc.postMessage(payload);
            } catch (_) {}
          }

          function flashCopied(btn, origLabel, doneLabel) {
            btn.classList.add('copied');
            btn.textContent = doneLabel;
            clearTimeout(btn._copyTimer);
            btn._copyTimer = setTimeout(function() {
              btn.classList.remove('copied');
              btn.textContent = origLabel;
            }, 1400);
          }

          // Graceful fallback when a referenced local image no longer exists on disk
          rootEl.addEventListener('error', function(e) {
            const img = e.target;
            if (!img || img.tagName !== 'IMG' || img.dataset.fallbackApplied) return;
            img.dataset.fallbackApplied = '1';
            const fig = img.closest('.md-figure');
            const rawPath = (fig && fig.dataset.localPath) || img.getAttribute('alt') || img.getAttribute('src') || '';
            const badge = document.createElement('div');
            badge.className = 'md-img-broken';
            badge.textContent = '图片未找到：' + rawPath;
            img.replaceWith(badge);
          }, true);

          rootEl.addEventListener('click', function(e) {
            const link = e.target.closest('a.md-link');
            if (link && link.getAttribute('href')) {
              const href = link.getAttribute('href');
              e.preventDefault();
              if (href.startsWith('#')) {
                const rawSlug = decodeURIComponent(href.slice(1)).toLowerCase();
                const target = document.getElementById('h-' + rawSlug) || document.getElementById(rawSlug);
                if (target) target.scrollIntoView({ behavior: 'smooth', block: 'start' });
              } else {
                postHost({ type: 'openLink', url: href });
              }
              return;
            }

            const btn = e.target.closest('button[data-action]');
            if (!btn) return;
            const action = btn.dataset.action;

            if (action === 'toggle-task') {
              const idx = parseInt(btn.dataset.taskIndex, 10);
              if (!isNaN(idx)) {
                const checked = !btn.classList.contains('checked');
                btn.classList.toggle('checked', checked);
                btn.textContent = checked ? '✓' : '';
                btn.setAttribute('aria-checked', checked ? 'true' : 'false');
                const li = btn.closest('.md-task-item');
                if (li) li.classList.toggle('is-done', checked);
                postHost({ type: 'toggleTask', taskIndex: idx });
              }
            } else if (action === 'copy-code') {
              const box = btn.closest('.md-code-box');
              const codeEl = box && box.querySelector('code[data-raw-code]');
              const text = codeEl ? codeEl.textContent : '';
              postHost({ type: 'copyText', text: text });
              flashCopied(btn, '复制代码', '✓ 已复制');
            } else if (action === 'copy-table') {
              const box = btn.closest('.md-table-box');
              const table = box && box.querySelector('table');
              if (table) {
                const rows = Array.from(table.querySelectorAll('tr')).map(function(tr) {
                  return Array.from(tr.querySelectorAll('th, td')).map(function(td) {
                    return td.innerText.replace(/\n+/g, ' ').trim();
                  }).join('\t');
                }).join('\n');
                postHost({ type: 'copyText', text: rows });
                flashCopied(btn, '复制表格', '✓ 已复制');
              }
            } else if (action === 'open-local-image') {
              const p = btn.dataset.path;
              if (p) postHost({ type: 'openLocalImage', path: p });
            } else if (action === 'request-edit') {
              postHost({ type: 'requestEdit' });
            }
          });

          // In-app selection bubble bridge: triggers ONLY on intentional drag selection (never double-click or scroll!)
          let selTimer = 0;
          let downPos = null;
          let downTs = 0;
          let lastWheelTs = 0;
          let prevSelAtDown = '';

          scroller.addEventListener('wheel', function() {
            lastWheelTs = Date.now();
            downPos = null;
            clearTimeout(selTimer);
            postHost({ type: 'selectionCleared' });
          }, { passive: true });

          rootEl.addEventListener('mousedown', function(e) {
            if (e.button !== 0) return;
            downPos = { x: e.clientX, y: e.clientY };
            downTs = Date.now();
            const sel = window.getSelection();
            prevSelAtDown = sel ? String(sel.toString() || '').trim() : '';
          });

          rootEl.addEventListener('mouseup', function(e) {
            clearTimeout(selTimer);
            const start = downPos;
            const heldMs = Date.now() - downTs;
            downPos = null;
            if (e.detail >= 2 || !start || heldMs < 85 || (Date.now() - lastWheelTs) < 450) {
              postHost({ type: 'selectionCleared' });
              return;
            }
            const dist = Math.hypot(e.clientX - start.x, e.clientY - start.y);
            if (dist < 16) {
              postHost({ type: 'selectionCleared' });
              return;
            }
            selTimer = setTimeout(function() {
              if ((Date.now() - lastWheelTs) < 450) return;
              const sel = window.getSelection();
              const txt = sel ? String(sel.toString() || '').trim() : '';
              if (txt.length >= 2 && txt.length <= 4500 && txt !== prevSelAtDown) {
                postHost({ type: 'textSelected', text: txt });
              } else {
                postHost({ type: 'selectionCleared' });
              }
            }, 90);
          });

          window.__loomaDocSetAppearance = function(isDark, isCompact, maxWidthPx, useSerif) {
            document.documentElement.classList.toggle('dark', !!isDark);
            document.documentElement.classList.toggle('compact', !!isCompact);
            document.documentElement.classList.toggle('serif', !!useSerif);
            if (maxWidthPx && Number(maxWidthPx) >= 520) {
              document.documentElement.style.setProperty('--reading-max-width', Number(maxWidthPx) + 'px');
            }
          };

          let lastActiveHeadingId = '';
          let scrollSpyRaf = 0;

          function collectAndEmitHeadings() {
            const nodes = Array.from(rootEl.querySelectorAll('h1, h2, h3'));
            const out = [];
            nodes.forEach(function(node, idx) {
              const hid = 'looma-h-' + idx;
              node.setAttribute('data-looma-hid', hid);
              if (!node.id) node.id = hid;
              const level = parseInt(node.tagName.slice(1), 10) || 2;
              const txt = String(node.textContent || '').trim();
              if (txt) out.push({ id: hid, level: level, text: txt });
            });
            postHost({ type: 'headingsUpdated', headings: out });
            updateActiveHeadingOnScroll();
          }

          function updateActiveHeadingOnScroll() {
            scrollSpyRaf = 0;
            const nodes = Array.from(rootEl.querySelectorAll('[data-looma-hid]'));
            if (!nodes.length) return;
            const topEdge = scroller.getBoundingClientRect().top;
            let activeId = nodes[0].getAttribute('data-looma-hid') || '';
            for (let i = 0; i < nodes.length; i++) {
              const r = nodes[i].getBoundingClientRect();
              if (r.top - topEdge <= 96) {
                activeId = nodes[i].getAttribute('data-looma-hid') || activeId;
              } else {
                break;
              }
            }
            if (activeId && activeId !== lastActiveHeadingId) {
              lastActiveHeadingId = activeId;
              postHost({ type: 'activeHeadingChanged', id: activeId });
            }
          }

          scroller.addEventListener('scroll', function() {
            if (!scrollSpyRaf) {
              scrollSpyRaf = requestAnimationFrame(updateActiveHeadingOnScroll);
            }
          }, { passive: true });

          window.__loomaDocScrollToHeading = function(hid) {
            if (!hid) return;
            const el = rootEl.querySelector('[data-looma-hid="' + hid.replace(/"/g, '') + '"]');
            if (el) {
              el.scrollIntoView({ behavior: 'smooth', block: 'start' });
              lastActiveHeadingId = hid;
              postHost({ type: 'activeHeadingChanged', id: hid });
            }
          };

          function flushRender() {
            rafId = 0;
            const p = pendingRender;
            if (!p) return;
            pendingRender = null;

            const switchedDoc = (p.docId !== lastDocId);
            const prevScroll = scroller.scrollTop;
            lastDocId = p.docId;

            if (!p.markdown || !p.markdown.trim()) {
              rootEl.innerHTML = '<div class="doc-empty">'
                + '<div class="doc-empty-title">这篇文档还没有正文内容</div>'
                + '<div class="doc-empty-sub">支持完整 Markdown 语法：表格、代码块、待办清单、数学公式、提示块与本地图片</div>'
                + (p.canRequestEdit ? '<button class="doc-empty-btn" data-action="request-edit" type="button">开始编写正文</button>' : '')
                + '</div>';
              scroller.scrollTop = 0;
              postHost({ type: 'headingsUpdated', headings: [] });
              return;
            }

            rootEl.innerHTML = LoomaMarkdown.renderMarkdown(p.markdown, false, {
              allowLocalImages: true,
              interactiveTasks: !!p.interactiveTasks,
              parseFrontmatter: true,
              headingIds: true
            });

            if (switchedDoc) {
              scroller.scrollTop = 0;
              lastActiveHeadingId = '';
            } else {
              scroller.scrollTop = prevScroll;
            }
            collectAndEmitHeadings();
          }

          window.__loomaDocRender = function(docId, markdown, interactiveTasks, canRequestEdit) {
            pendingRender = {
              docId: docId || '',
              markdown: markdown || '',
              interactiveTasks: !!interactiveTasks,
              canRequestEdit: !!canRequestEdit
            };
            if (!rafId) {
              rafId = requestAnimationFrame(flushRender);
            }
          };
        })();
        </script>
        </body>
        </html>
        """##
    }
}

// MARK: - SwiftUI Bridge (`DocumentMarkdownWebView`)

private final class WeakDocumentScriptHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

private final class LoomaDocWKWebView: WKWebView {
    override var isOpaque: Bool { false }
}

struct DocumentMarkdownWebView: NSViewRepresentable {
    let markdown: String
    var documentId: UUID? = nil
    var baseDirectoryPath: String? = nil
    var isCompactPane: Bool = false
    var readingMaxWidth: Int = 700
    var useSerifFont: Bool = false
    var scrollToHeadingId: String? = nil
    var scrollTriggerToken: Int = 0
    var onToggleTask: ((Int) -> Void)? = nil
    var onRequestEdit: (() -> Void)? = nil
    var onHeadingsChanged: (([DocumentOutlineHeading]) -> Void)? = nil
    var onActiveHeadingChanged: ((String) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let schemeHandler = LoomaLocalAssetSchemeHandler()
        schemeHandler.baseDirectoryPath = resolvedBaseDirectoryPath
        cfg.setURLSchemeHandler(schemeHandler, forURLScheme: LoomaLocalAssetSchemeHandler.scheme)

        let ucc = WKUserContentController()
        ucc.add(WeakDocumentScriptHandler(delegate: context.coordinator), name: "loomaDoc")
        cfg.userContentController = ucc

        let wv = LoomaDocWKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.setValue(false, forKey: "drawsBackground")
        wv.underPageBackgroundColor = .clear
        wv.allowsMagnification = false

        context.coordinator.webView = wv
        context.coordinator.schemeHandler = schemeHandler
        context.coordinator.queueAppearance(
            isDark: colorScheme == .dark,
            isCompact: isCompactPane,
            maxWidthPx: readingMaxWidth,
            useSerif: useSerifFont
        )
        context.coordinator.queueRender(
            docId: documentId?.uuidString ?? "singleton",
            markdown: markdown,
            interactiveTasks: onToggleTask != nil,
            canRequestEdit: onRequestEdit != nil
        )
        wv.loadHTMLString(DocumentMarkdownShell.buildHTML(), baseURL: nil)
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.schemeHandler?.baseDirectoryPath = resolvedBaseDirectoryPath
        context.coordinator.queueAppearance(
            isDark: colorScheme == .dark,
            isCompact: isCompactPane,
            maxWidthPx: readingMaxWidth,
            useSerif: useSerifFont
        )
        context.coordinator.queueRender(
            docId: documentId?.uuidString ?? "singleton",
            markdown: markdown,
            interactiveTasks: onToggleTask != nil,
            canRequestEdit: onRequestEdit != nil
        )
        context.coordinator.scrollIfRequested(headingId: scrollToHeadingId, token: scrollTriggerToken)
    }

    private var resolvedBaseDirectoryPath: String {
        if let custom = baseDirectoryPath, !custom.isEmpty { return custom }
        return AppStore.shared.dataDirectoryPath
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: DocumentMarkdownWebView
        weak var webView: WKWebView?
        var schemeHandler: LoomaLocalAssetSchemeHandler?

        private var isLoaded = false
        private var lastAppearance: (Bool, Bool, Int, Bool)? = nil
        private var pendingAppearance: (Bool, Bool, Int, Bool)? = nil
        private var lastRenderKey: (String, String, Bool, Bool)? = nil
        private var pendingRender: (String, String, Bool, Bool)? = nil
        private var lastScrollToken: Int = 0

        init(parent: DocumentMarkdownWebView) {
            self.parent = parent
        }

        func queueAppearance(isDark: Bool, isCompact: Bool, maxWidthPx: Int, useSerif: Bool) {
            if let last = lastAppearance,
               last.0 == isDark && last.1 == isCompact && last.2 == maxWidthPx && last.3 == useSerif {
                return
            }
            lastAppearance = (isDark, isCompact, maxWidthPx, useSerif)
            guard isLoaded, let wv = webView else {
                pendingAppearance = (isDark, isCompact, maxWidthPx, useSerif)
                return
            }
            let js = "window.__loomaDocSetAppearance && window.__loomaDocSetAppearance(\(isDark ? "true" : "false"), \(isCompact ? "true" : "false"), \(maxWidthPx), \(useSerif ? "true" : "false"));"
            wv.evaluateJavaScript(js, completionHandler: nil)
        }

        func scrollIfRequested(headingId: String?, token: Int) {
            guard token != lastScrollToken, let headingId, !headingId.isEmpty else { return }
            lastScrollToken = token
            guard isLoaded, let wv = webView else { return }
            let js = "window.__loomaDocScrollToHeading && window.__loomaDocScrollToHeading(\(jsLiteral(headingId)));"
            wv.evaluateJavaScript(js, completionHandler: nil)
        }

        func queueRender(docId: String, markdown: String, interactiveTasks: Bool, canRequestEdit: Bool) {
            if let last = lastRenderKey,
               last.0 == docId && last.1 == markdown && last.2 == interactiveTasks && last.3 == canRequestEdit {
                return
            }
            lastRenderKey = (docId, markdown, interactiveTasks, canRequestEdit)
            guard isLoaded, let wv = webView else {
                pendingRender = (docId, markdown, interactiveTasks, canRequestEdit)
                return
            }
            evaluateRender(on: wv, docId: docId, markdown: markdown, interactiveTasks: interactiveTasks, canRequestEdit: canRequestEdit)
        }

        private func evaluateRender(
            on wv: WKWebView,
            docId: String,
            markdown: String,
            interactiveTasks: Bool,
            canRequestEdit: Bool
        ) {
            let js = "window.__loomaDocRender && window.__loomaDocRender(\(jsLiteral(docId)), \(jsLiteral(markdown)), \(interactiveTasks ? "true" : "false"), \(canRequestEdit ? "true" : "false"));"
            wv.evaluateJavaScript(js, completionHandler: nil)
        }

        private func jsLiteral(_ text: String) -> String {
            if let data = try? JSONSerialization.data(withJSONObject: [text], options: []),
               let arrStr = String(data: data, encoding: .utf8),
               arrStr.count >= 2 {
                return String(arrStr.dropFirst().dropLast())
            }
            return "\"\""
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            if let app = pendingAppearance ?? lastAppearance {
                pendingAppearance = nil
                let js = "window.__loomaDocSetAppearance && window.__loomaDocSetAppearance(\(app.0 ? "true" : "false"), \(app.1 ? "true" : "false"), \(app.2), \(app.3 ? "true" : "false"));"
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
            if let r = pendingRender ?? lastRenderKey {
                pendingRender = nil
                evaluateRender(on: webView, docId: r.0, markdown: r.1, interactiveTasks: r.2, canRequestEdit: r.3)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            switch type {
            case "copyText":
                if let text = body["text"] as? String {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            case "openLink":
                if let raw = body["url"] as? String,
                   let url = URL(string: raw),
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" || scheme == "mailto" {
                    NSWorkspace.shared.open(url)
                }
            case "openLocalImage":
                if let rawPath = body["path"] as? String,
                   let fileURL = LoomaLocalAssetSchemeHandler.resolveLocalAssetURL(
                    rawPath: rawPath,
                    baseDirectoryPath: schemeHandler?.baseDirectoryPath
                   ) {
                    NSWorkspace.shared.open(fileURL)
                }
            case "toggleTask":
                if let idx = body["taskIndex"] as? Int {
                    parent.onToggleTask?(idx)
                } else if let num = body["taskIndex"] as? NSNumber {
                    parent.onToggleTask?(num.intValue)
                }
            case "requestEdit":
                parent.onRequestEdit?()
            case "textSelected":
                if let text = body["text"] as? String, !text.isEmpty {
                    GlobalSelectionBubbleController.shared.presentInAppBubble(
                        for: text,
                        sourceApp: "拾光文档库",
                        near: NSEvent.mouseLocation
                    )
                }
            case "selectionCleared":
                GlobalSelectionBubbleController.shared.hideBubble()
            case "headingsUpdated":
                if let rawList = body["headings"] as? [[String: Any]] {
                    let parsed = rawList.compactMap { item -> DocumentOutlineHeading? in
                        guard let id = item["id"] as? String,
                              let text = item["text"] as? String else { return nil }
                        let level = (item["level"] as? Int) ?? (item["level"] as? NSNumber)?.intValue ?? 2
                        return DocumentOutlineHeading(id: id, level: level, text: text)
                    }
                    parent.onHeadingsChanged?(parsed)
                }
            case "activeHeadingChanged":
                if let hid = body["id"] as? String, !hid.isEmpty {
                    parent.onActiveHeadingChanged?(hid)
                }
            default:
                break
            }
        }
    }
}
