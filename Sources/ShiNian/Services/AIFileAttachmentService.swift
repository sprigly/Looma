import Foundation
import AppKit
import PDFKit
import UniformTypeIdentifiers

// MARK: - Mounted File Attachment Model

struct MountedFileAttachment: Identifiable, Equatable {
    let id: UUID
    let fileName: String
    let fileExtension: String
    let fileSizeBytes: Int
    /// Portable relative path under `<dataDirectory>/ai_sessions/attachments/<bucket>/...`
    let relativePath: String
    let summaryBadge: String
    let extractedText: String
    let pageCount: Int?
    let isTruncated: Bool

    init(
        id: UUID = UUID(),
        fileName: String,
        fileExtension: String,
        fileSizeBytes: Int,
        relativePath: String,
        summaryBadge: String,
        extractedText: String,
        pageCount: Int? = nil,
        isTruncated: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.fileSizeBytes = fileSizeBytes
        self.relativePath = relativePath
        self.summaryBadge = summaryBadge
        self.extractedText = extractedText
        self.pageCount = pageCount
        self.isTruncated = isTruncated
    }

    var badgeTag: String {
        let ext = fileExtension.uppercased()
        if ext.isEmpty { return "FILE" }
        return String(ext.prefix(4))
    }

    var isPDF: Bool { fileExtension.lowercased() == "pdf" }
    var isCode: Bool {
        let codeExts: Set<String> = [
            "swift", "py", "js", "ts", "tsx", "jsx", "go", "rs", "c", "cpp", "cc", "h", "hpp",
            "java", "kt", "rb", "php", "sql", "sh", "zsh", "bash", "css", "scss", "html", "xml",
            "json", "yaml", "yml", "toml", "ini"
        ]
        return codeExts.contains(fileExtension.lowercased())
    }
}

// MARK: - Dedicated AI File & Attachment Manager (Strictly Isolated under ai_sessions/attachments/)

enum AIFileAttachmentService {
    static let maxSingleFileBytes = 32 * 1024 * 1024 // 32 MiB
    static let maxExtractedChars = 24_000

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "gif", "bmp", "tiff", "tif", "avif"
    ]

    private static let richDocumentExtensions: Set<String> = [
        "rtf", "rtfd", "doc", "docx", "odt", "html", "htm"
    ]

    private static let plainTextExtensions: Set<String> = [
        "md", "markdown", "txt", "csv", "tsv", "json", "jsonl", "yaml", "yml", "xml",
        "log", "toml", "ini", "cfg", "conf", "properties", "plist", "svg",
        "swift", "py", "js", "ts", "tsx", "jsx", "mjs", "cjs", "go", "rs",
        "c", "cpp", "cc", "cxx", "h", "hpp", "m", "mm", "java", "kt", "kts",
        "rb", "php", "sql", "sh", "zsh", "bash", "fish", "css", "scss", "less",
        "vue", "svelte", "graphql", "proto", "dockerfile", "makefile", "gitignore"
    ]

    static func isImageFile(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    static func attachmentsRootURL(in dataDirectoryPath: String) -> URL {
        URL(fileURLWithPath: dataDirectoryPath, isDirectory: true)
            .appendingPathComponent("ai_sessions", isDirectory: true)
            .appendingPathComponent("attachments", isDirectory: true)
    }

    static func bucketName(for sessionId: UUID?) -> String {
        sessionId?.uuidString ?? "temp"
    }

    static func bucketDirectoryURL(in dataDirectoryPath: String, sessionId: UUID?) -> URL {
        attachmentsRootURL(in: dataDirectoryPath)
            .appendingPathComponent(bucketName(for: sessionId), isDirectory: true)
    }

    static func sanitizeFileName(_ rawName: String) -> String {
        let base = (rawName as NSString).lastPathComponent
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\0")
        var cleaned = base.components(separatedBy: forbidden).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: ".")
        }
        if cleaned.isEmpty || cleaned == "." {
            cleaned = "attachment"
        }
        if cleaned.count > 84 {
            let ext = (cleaned as NSString).pathExtension
            let stem = (cleaned as NSString).deletingPathExtension
            if !ext.isEmpty && ext.count <= 10 {
                cleaned = String(stem.prefix(70)) + "." + ext
            } else {
                cleaned = String(cleaned.prefix(84))
            }
        }
        return cleaned
    }

    static func formattedFileSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", max(1, kb)) }
        return String(format: "%.1f MB", kb / 1024.0)
    }

    /// Copies a user-selected file cleanly into `<dataDir>/ai_sessions/attachments/<sessionId|temp>/`
    /// and extracts offline readable text (PDFKit / NSAttributedString / UTF-8).
    static func importAndExtractFile(
        from sourceURL: URL,
        dataDirectoryPath: String,
        sessionId: UUID?
    ) throws -> MountedFileAttachment {
        let fm = FileManager.default
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let attrs = try fm.attributesOfItem(atPath: sourceURL.path)
        let sizeBytes = (attrs[.size] as? NSNumber)?.intValue ?? 0
        if sizeBytes > maxSingleFileBytes {
            throw NSError(
                domain: "LoomaAIFileAttachment",
                code: 413,
                userInfo: [NSLocalizedDescriptionKey: "单个文件超过 32 MB 上限（当前 \(formattedFileSize(sizeBytes))）"]
            )
        }

        let bucket = bucketName(for: sessionId)
        let bucketDir = bucketDirectoryURL(in: dataDirectoryPath, sessionId: sessionId)
        try fm.createDirectory(at: bucketDir, withIntermediateDirectories: true)

        let cleanName = sanitizeFileName(sourceURL.lastPathComponent)
        let prefix = Self.shortTimestampPrefix()
        let storedFileName = "\(prefix)-\(cleanName)"
        let destURL = bucketDir.appendingPathComponent(storedFileName)
        if fm.fileExists(atPath: destURL.path) {
            try? fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        let relativePath = "ai_sessions/attachments/\(bucket)/\(storedFileName)"
        let ext = destURL.pathExtension.lowercased()
        let extraction = extractReadableContent(from: destURL, extensionLower: ext)

        let sizeLabel = formattedFileSize(sizeBytes)
        let summaryBadge: String
        if let pages = extraction.pageCount, pages > 0 {
            summaryBadge = "\(sizeLabel) · \(pages) 页"
        } else if !extraction.text.isEmpty {
            summaryBadge = "\(sizeLabel) · \(extraction.kindLabel)"
        } else {
            summaryBadge = "\(sizeLabel) · 已归档"
        }

        return MountedFileAttachment(
            fileName: cleanName,
            fileExtension: ext,
            fileSizeBytes: sizeBytes,
            relativePath: relativePath,
            summaryBadge: summaryBadge,
            extractedText: extraction.text,
            pageCount: extraction.pageCount,
            isTruncated: extraction.isTruncated
        )
    }

    /// Archives an AI-attached image PNG cleanly inside `<dataDir>/ai_sessions/attachments/<sessionId|temp>/`.
    @discardableResult
    static func archiveImagePNG(
        _ pngData: Data,
        label: String,
        dataDirectoryPath: String,
        sessionId: UUID?
    ) -> String? {
        guard !dataDirectoryPath.isEmpty, pngData.count <= maxSingleFileBytes else { return nil }
        let fm = FileManager.default
        let bucket = bucketName(for: sessionId)
        let bucketDir = bucketDirectoryURL(in: dataDirectoryPath, sessionId: sessionId)
        do {
            try fm.createDirectory(at: bucketDir, withIntermediateDirectories: true)
            let safeStem = sanitizeFileName(label.isEmpty ? "image" : label)
                .replacingOccurrences(of: " ", with: "_")
            let stemNoExt = (safeStem as NSString).deletingPathExtension
            let storedName = "\(shortTimestampPrefix())-\(stemNoExt.isEmpty ? "image" : stemNoExt).png"
            let destURL = bucketDir.appendingPathComponent(storedName)
            try pngData.write(to: destURL, options: .atomic)
            return "ai_sessions/attachments/\(bucket)/\(storedName)"
        } catch {
            return nil
        }
    }

    /// Moves attachments from `ai_sessions/attachments/temp/` into `ai_sessions/attachments/<sessionId>/`
    /// when a temporary chat is promoted to a permanent session.
    static func migrateTempAttachments(to sessionId: UUID, in dataDirectoryPath: String) {
        guard !dataDirectoryPath.isEmpty else { return }
        let fm = FileManager.default
        let tempDir = bucketDirectoryURL(in: dataDirectoryPath, sessionId: nil)
        guard fm.fileExists(atPath: tempDir.path),
              let items = try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil),
              !items.isEmpty else {
            return
        }
        let targetDir = bucketDirectoryURL(in: dataDirectoryPath, sessionId: sessionId)
        try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        for item in items {
            let dest = targetDir.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                try? fm.removeItem(at: dest)
            }
            try? fm.moveItem(at: item, to: dest)
        }
        try? fm.removeItem(at: tempDir)
    }

    /// Removes the isolated attachment directory for a deleted session or cleared temporary chat.
    static func deleteBucketAttachments(sessionId: UUID?, in dataDirectoryPath: String) {
        guard !dataDirectoryPath.isEmpty else { return }
        let dir = bucketDirectoryURL(in: dataDirectoryPath, sessionId: sessionId)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Deletes a single archived file if the user removes an unsubmitted attachment chip before sending.
    static func deleteArchivedRelativeFile(_ relativePath: String, in dataDirectoryPath: String) {
        guard !dataDirectoryPath.isEmpty,
              relativePath.hasPrefix("ai_sessions/attachments/"),
              !relativePath.contains("..") else { return }
        let root = attachmentsRootURL(in: dataDirectoryPath).standardizedFileURL
        let full = URL(fileURLWithPath: dataDirectoryPath, isDirectory: true)
            .appendingPathComponent(relativePath)
            .standardizedFileURL
        guard full.path.hasPrefix(root.path + "/") else { return }
        try? FileManager.default.removeItem(at: full)
    }

    // MARK: - Offline Native Text Extraction

    private struct ExtractionOutput {
        let text: String
        let pageCount: Int?
        let kindLabel: String
        let isTruncated: Bool
    }

    private static func extractReadableContent(from url: URL, extensionLower ext: String) -> ExtractionOutput {
        // 1. PDF via built-in PDFKit
        if ext == "pdf" {
            if let doc = PDFDocument(url: url) {
                let totalPages = doc.pageCount
                var chunks: [String] = []
                var runningLen = 0
                var truncated = false
                for p in 0..<totalPages {
                    guard let page = doc.page(at: p),
                          let str = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !str.isEmpty else { continue }
                    let block = totalPages > 1 ? "【第 \(p + 1) 页】\n\(str)" : str
                    if runningLen + block.count > maxExtractedChars {
                        let remain = max(0, maxExtractedChars - runningLen)
                        if remain > 0 {
                            chunks.append(String(block.prefix(remain)))
                        }
                        truncated = true
                        break
                    }
                    chunks.append(block)
                    runningLen += block.count + 2
                }
                let joined = chunks.joined(separator: "\n\n")
                return ExtractionOutput(text: joined, pageCount: totalPages, kindLabel: "PDF", isTruncated: truncated)
            }
            return ExtractionOutput(text: "", pageCount: nil, kindLabel: "PDF", isTruncated: false)
        }

        // 2. Rich Documents (RTF / DOCX / DOC / HTML) via AppKit NSAttributedString
        if richDocumentExtensions.contains(ext) {
            if let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
                let raw = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
                let (capped, truncated) = capText(raw)
                return ExtractionOutput(text: capped, pageCount: nil, kindLabel: ext.uppercased(), isTruncated: truncated)
            }
        }

        // 3. Plain Text / Markdown / Code / CSV / JSON (UTF-8 with fallback encodings)
        if plainTextExtensions.contains(ext) || looksLikeTextFile(url) {
            if let data = try? Data(contentsOf: url) {
                let decoded = decodeTextData(data)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let (capped, truncated) = capText(decoded)
                let label: String
                switch ext {
                case "md", "markdown": label = "Markdown"
                case "txt", "log": label = "纯文本"
                case "csv", "tsv": label = "表格数据"
                case "json", "jsonl": label = "JSON"
                case "swift": label = "Swift"
                case "py": label = "Python"
                case "js", "ts", "tsx", "jsx": label = ext.uppercased()
                default: label = ext.isEmpty ? "文本" : ext.uppercased()
                }
                return ExtractionOutput(text: capped, pageCount: nil, kindLabel: label, isTruncated: truncated)
            }
        }

        return ExtractionOutput(text: "", pageCount: nil, kindLabel: ext.isEmpty ? "文件" : ext.uppercased(), isTruncated: false)
    }

    private static func capText(_ raw: String) -> (String, Bool) {
        if raw.count <= maxExtractedChars {
            return (raw, false)
        }
        return (String(raw.prefix(maxExtractedChars)) + "\n…（正文较长，已截断保留前 \(maxExtractedChars) 字）", true)
    }

    private static func looksLikeTextFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let sample = (try? handle.read(upToCount: 2048)) ?? Data()
        guard !sample.isEmpty else { return true }
        // Binary files almost always contain NUL bytes in their header
        return !sample.contains(0)
    }

    private static func decodeTextData(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let gb = String(data: data, encoding: gb18030) { return gb }
        return String(data: data, encoding: .isoLatin1)
    }

    private static func shortTimestampPrefix() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let shortId = UUID().uuidString.prefix(6).lowercased()
        return "\(f.string(from: Date()))-\(shortId)"
    }

    // MARK: - Native File & Image Open Panels

    @MainActor
    static func pickFilesForAI(completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加到 AI 对话"
        panel.message = "选择 PDF、Markdown、文本、表格、代码或图片文件（统一归档至 AI 专属附件目录）"
        var types: [UTType] = [
            .pdf, .plainText, .sourceCode, .commaSeparatedText, .tabSeparatedText,
            .json, .xml, .html, .rtf, .image, .data
        ]
        if let md = UTType(filenameExtension: "md") { types.insert(md, at: 1) }
        if let docx = UTType(filenameExtension: "docx") { types.insert(docx, at: 2) }
        panel.allowedContentTypes = types

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { resp in
            guard resp == .OK else { return }
            completion(panel.urls)
        }
    }

    @MainActor
    static func pickImagesForAI(completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加图片到对话"
        panel.message = "选择一张或多张图片发送给 AI（自动适配视觉多模态与离线 OCR）"
        panel.allowedContentTypes = [.image, .png, .jpeg, .gif, .tiff, .bmp]
        if let webp = UTType(filenameExtension: "webp") { panel.allowedContentTypes.append(webp) }
        if let heic = UTType(filenameExtension: "heic") { panel.allowedContentTypes.append(heic) }

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { resp in
            guard resp == .OK else { return }
            completion(panel.urls)
        }
    }
}
