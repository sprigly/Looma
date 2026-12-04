import Foundation
import SwiftUI

/// Native zero-dependency Model Context Protocol (MCP) JSON-RPC 2.0 client.
/// Supports both local `stdio` MCP servers (npx/uvx/python3/node/binaries) and
/// remote Streamable HTTP / SSE MCP servers for Looma's built-in AI Copilot.
@MainActor
final class MCPClientManager: ObservableObject {
    static let shared = MCPClientManager()

    @Published var syncingServerIds: Set<UUID> = []

    private init() {}

    // MARK: - Server Lookup & Management

    func enabledServers(in store: AppStore) -> [MCPServerConfig] {
        store.settings.mcpServers.filter(\.isEnabled)
    }

    func resolveServer(namedOrId query: String, in store: AppStore) -> MCPServerConfig? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        let enabled = enabledServers(in: store)
        if let byId = enabled.first(where: { $0.id.uuidString.caseInsensitiveCompare(q) == .orderedSame }) {
            return byId
        }
        if let exact = enabled.first(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }) {
            return exact
        }
        return enabled.first(where: { $0.name.localizedCaseInsensitiveContains(q) || q.localizedCaseInsensitiveContains($0.name) })
    }

    // MARK: - Sync / Discover Tools (`initialize` + `tools/list`)

    @discardableResult
    func syncTools(for serverId: UUID, in store: AppStore) async -> (ok: Bool, message: String) {
        guard let idx = store.settings.mcpServers.firstIndex(where: { $0.id == serverId }) else {
            return (false, "未找到对应的 MCP 服务配置")
        }
        let server = store.settings.mcpServers[idx]
        syncingServerIds.insert(serverId)
        defer { syncingServerIds.remove(serverId) }

        do {
            let tools = try await Self.fetchToolsList(from: server)
            if let freshIdx = store.settings.mcpServers.firstIndex(where: { $0.id == serverId }) {
                store.settings.mcpServers[freshIdx].cachedTools = tools
                store.settings.mcpServers[freshIdx].lastSyncedAt = Date()
                store.settings.mcpServers[freshIdx].lastError = nil
                store.saveToDisk()
            }
            return (true, "「\(server.name)」连接成功，已拉取 \(tools.count) 个 MCP 工具")
        } catch {
            let msg = error.localizedDescription
            if let freshIdx = store.settings.mcpServers.firstIndex(where: { $0.id == serverId }) {
                store.settings.mcpServers[freshIdx].lastError = msg
                store.saveToDisk()
            }
            return (false, "「\(server.name)」连接失败：\(msg)")
        }
    }

    func syncAllEnabledServers(in store: AppStore) async -> (okCount: Int, failCount: Int) {
        let ids = store.settings.mcpServers.filter(\.isEnabled).map(\.id)
        var ok = 0
        var fail = 0
        for id in ids {
            let res = await syncTools(for: id, in: store)
            if res.ok { ok += 1 } else { fail += 1 }
        }
        return (ok, fail)
    }

    // MARK: - Execute Tool (`initialize` + `tools/call`)

    func callTool(
        server: MCPServerConfig,
        toolName: String,
        arguments: [String: Any]
    ) async -> (ok: Bool, text: String) {
        do {
            let output = try await Self.invokeTool(on: server, toolName: toolName, arguments: arguments)
            return (true, output)
        } catch {
            return (false, "MCP 工具调用失败（\(server.name)/\(toolName)）：\(error.localizedDescription)")
        }
    }

    // MARK: - Standard Claude / Cursor `mcpServers` JSON Importer

    static func parseMCPServersJSON(_ rawJSON: String) throws -> [MCPServerConfig] {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let rootObj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "LoomaMCP", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 格式无效，请粘贴标准的 mcpServers 配置对象"])
        }

        let mapObj: [String: Any]
        if let wrapped = rootObj["mcpServers"] as? [String: Any] {
            mapObj = wrapped
        } else if let wrapped = rootObj["servers"] as? [String: Any] {
            mapObj = wrapped
        } else {
            mapObj = rootObj
        }

        var configs: [MCPServerConfig] = []
        for key in mapObj.keys.sorted() {
            guard let item = mapObj[key] as? [String: Any] else { continue }
            if let urlStr = (item["url"] as? String ?? item["endpoint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !urlStr.isEmpty {
                var headers: [CustomHTTPHeader] = []
                if let hdrMap = item["headers"] as? [String: String] {
                    for hk in hdrMap.keys.sorted() {
                        headers.append(CustomHTTPHeader(key: hk, value: hdrMap[hk] ?? ""))
                    }
                }
                configs.append(MCPServerConfig(
                    name: key,
                    transport: .http,
                    endpointURL: urlStr,
                    headers: headers,
                    isEnabled: true
                ))
            } else if let cmd = (item["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !cmd.isEmpty {
                let args = (item["args"] as? [String]) ?? []
                let env = (item["env"] as? [String: String]) ?? [:]
                configs.append(MCPServerConfig(
                    name: key,
                    transport: .stdio,
                    command: cmd,
                    args: args,
                    env: env,
                    isEnabled: true
                ))
            }
        }

        guard !configs.isEmpty else {
            throw NSError(domain: "LoomaMCP", code: 2, userInfo: [NSLocalizedDescriptionKey: "未在 JSON 中找到包含 command 或 url 的 MCP 服务条目"])
        }
        return configs
    }

    @discardableResult
    func importFromJSON(_ rawJSON: String, into store: AppStore) -> (ok: Bool, count: Int, message: String) {
        do {
            let parsed = try Self.parseMCPServersJSON(rawJSON)
            var added = 0
            var updated = 0
            for cfg in parsed {
                if let existingIdx = store.settings.mcpServers.firstIndex(where: { $0.name.caseInsensitiveCompare(cfg.name) == .orderedSame }) {
                    var merged = cfg
                    merged.id = store.settings.mcpServers[existingIdx].id
                    store.settings.mcpServers[existingIdx] = merged
                    updated += 1
                } else {
                    store.settings.mcpServers.append(cfg)
                    added += 1
                }
            }
            store.saveToDisk(immediate: true)
            return (true, parsed.count, "已导入 \(parsed.count) 个 MCP 服务（新增 \(added)，更新 \(updated)）")
        } catch {
            return (false, 0, error.localizedDescription)
        }
    }

    // MARK: - Low-Level MCP Protocol Execution (Non-Isolated, Unit-Testable)

    nonisolated static func fetchToolsList(from server: MCPServerConfig, timeoutSeconds: Int = 20) async throws -> [MCPToolDescriptor] {
        let reqs: [[String: Any]] = [
            makeInitializeRequest(id: 1),
            makeInitializedNotification(),
            [
                "jsonrpc": "2.0",
                "id": 2,
                "method": "tools/list",
                "params": [:]
            ]
        ]

        let response = try await executeRPCSequence(server: server, requests: reqs, targetResponseId: 2, timeoutSeconds: timeoutSeconds)
        if let err = extractRPCError(response) {
            throw NSError(domain: "LoomaMCP", code: -32000, userInfo: [NSLocalizedDescriptionKey: err])
        }
        guard let result = response["result"] as? [String: Any],
              let rawTools = result["tools"] as? [[String: Any]] else {
            return []
        }

        return rawTools.compactMap { t -> MCPToolDescriptor? in
            guard let name = t["name"] as? String, !name.isEmpty else { return nil }
            let desc = (t["description"] as? String) ?? ""
            let schemaSummary = summarizeInputSchema(t["inputSchema"] as? [String: Any])
            return MCPToolDescriptor(name: name, description: desc, inputSchemaSummary: schemaSummary)
        }
    }

    nonisolated static func invokeTool(
        on server: MCPServerConfig,
        toolName: String,
        arguments: [String: Any],
        timeoutSeconds: Int = 30
    ) async throws -> String {
        let reqs: [[String: Any]] = [
            makeInitializeRequest(id: 1),
            makeInitializedNotification(),
            [
                "jsonrpc": "2.0",
                "id": 2,
                "method": "tools/call",
                "params": [
                    "name": toolName,
                    "arguments": arguments
                ]
            ]
        ]

        let response = try await executeRPCSequence(server: server, requests: reqs, targetResponseId: 2, timeoutSeconds: timeoutSeconds)
        if let err = extractRPCError(response) {
            throw NSError(domain: "LoomaMCP", code: -32001, userInfo: [NSLocalizedDescriptionKey: err])
        }
        guard let result = response["result"] as? [String: Any] else {
            return "工具执行完成（无返回体）"
        }

        let isError = (result["isError"] as? Bool) == true
        var textParts: [String] = []
        if let contentBlocks = result["content"] as? [[String: Any]] {
            for block in contentBlocks {
                if let text = block["text"] as? String, !text.isEmpty {
                    textParts.append(text)
                } else if let uri = block["uri"] as? String {
                    textParts.append("[resource: \(uri)]")
                } else if let data = try? JSONSerialization.data(withJSONObject: block),
                          let str = String(data: data, encoding: .utf8) {
                    textParts.append(str)
                }
            }
        } else if let data = try? JSONSerialization.data(withJSONObject: result),
                  let str = String(data: data, encoding: .utf8) {
            textParts.append(str)
        }

        let joined = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = joined.count > 6000 ? String(joined.prefix(6000)) + "\n…（结果已截断）" : joined
        if isError {
            throw NSError(domain: "LoomaMCP", code: -32002, userInfo: [NSLocalizedDescriptionKey: capped.isEmpty ? "MCP 工具返回错误状态" : capped])
        }
        return capped.isEmpty ? "工具执行成功" : capped
    }

    // MARK: - Transport Dispatch (`stdio` vs Streamable `http`)

    private nonisolated static func executeRPCSequence(
        server: MCPServerConfig,
        requests: [[String: Any]],
        targetResponseId: Int,
        timeoutSeconds: Int
    ) async throws -> [String: Any] {
        switch server.transport {
        case .stdio:
            return try await runStdioRPCSequence(server: server, requests: requests, targetResponseId: targetResponseId, timeoutSeconds: timeoutSeconds)
        case .http:
            return try await runHTTPRPCSequence(server: server, requests: requests, targetResponseId: targetResponseId, timeoutSeconds: timeoutSeconds)
        }
    }

    private nonisolated static func runStdioRPCSequence(
        server: MCPServerConfig,
        requests: [[String: Any]],
        targetResponseId: Int,
        timeoutSeconds: Int
    ) async throws -> [String: Any] {
        let cmd = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else {
            throw NSError(domain: "LoomaMCP", code: 10, userInfo: [NSLocalizedDescriptionKey: "未配置 stdio 启动命令"])
        }

        var payloadLines: [String] = []
        for req in requests {
            let data = try JSONSerialization.data(withJSONObject: req)
            if let line = String(data: data, encoding: .utf8) {
                payloadLines.append(line)
            }
        }
        let stdinPayload = Data((payloadLines.joined(separator: "\n") + "\n").utf8)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                if cmd.hasPrefix("/") {
                    proc.executableURL = URL(fileURLWithPath: cmd)
                    proc.arguments = server.args
                } else {
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    proc.arguments = [cmd] + server.args
                }

                // Enrich PATH for GUI-launched macOS apps so Homebrew / uv / nvm tools resolve seamlessly!
                var env = ProcessInfo.processInfo.environment
                let home = NSHomeDirectory()
                let extraPaths = [
                    "/opt/homebrew/bin",
                    "/opt/homebrew/sbin",
                    "/usr/local/bin",
                    "\(home)/.local/bin",
                    "\(home)/.cargo/bin",
                    "/usr/bin",
                    "/bin",
                    "/usr/sbin",
                    "/sbin"
                ]
                let existingPath = env["PATH"] ?? ""
                env["PATH"] = (extraPaths + existingPath.split(separator: ":").map(String.init))
                    .reduce(into: [String]()) { acc, p in if !p.isEmpty && !acc.contains(p) { acc.append(p) } }
                    .joined(separator: ":")
                for (k, v) in server.env where !k.trimmingCharacters(in: .whitespaces).isEmpty {
                    env[k] = v
                }
                proc.environment = env

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardInput = stdinPipe
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                let lock = NSLock()
                var finished = false
                var stdoutBuf = Data()
                var stderrBuf = Data()

                func complete(_ result: Result<[String: Any], Error>) {
                    lock.lock()
                    guard !finished else {
                        lock.unlock()
                        return
                    }
                    finished = true
                    lock.unlock()

                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    try? stdinPipe.fileHandleForWriting.close()
                    if proc.isRunning {
                        proc.terminate()
                    }
                    continuation.resume(with: result)
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + .seconds(max(3, timeoutSeconds)))
                timer.setEventHandler {
                    lock.lock()
                    let errStr = String(decoding: stderrBuf, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    lock.unlock()
                    let detail = errStr.isEmpty ? "MCP 服务响应超时（\(timeoutSeconds) 秒）" : "超时：\(errStr.prefix(180))"
                    complete(.failure(NSError(domain: "LoomaMCP", code: 408, userInfo: [NSLocalizedDescriptionKey: detail])))
                }
                timer.resume()

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    lock.lock()
                    if stderrBuf.count < 8192 { stderrBuf.append(chunk) }
                    lock.unlock()
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        // EOF reached
                        timer.cancel()
                        lock.lock()
                        let finalOut = stdoutBuf
                        let finalErr = String(decoding: stderrBuf, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        lock.unlock()
                        if let hit = Self.findRPCResponse(in: finalOut, matchingId: targetResponseId) {
                            complete(.success(hit))
                        } else {
                            let hint = finalErr.isEmpty ? "MCP 进程提前退出且未返回目标 JSON-RPC 响应" : String(finalErr.prefix(240))
                            complete(.failure(NSError(domain: "LoomaMCP", code: 500, userInfo: [NSLocalizedDescriptionKey: hint])))
                        }
                        return
                    }

                    lock.lock()
                    stdoutBuf.append(chunk)
                    let snapshot = stdoutBuf
                    lock.unlock()

                    if let hit = Self.findRPCResponse(in: snapshot, matchingId: targetResponseId) {
                        timer.cancel()
                        complete(.success(hit))
                    }
                }

                do {
                    try proc.run()
                    stdinPipe.fileHandleForWriting.write(stdinPayload)
                } catch {
                    timer.cancel()
                    complete(.failure(NSError(domain: "LoomaMCP", code: 11, userInfo: [NSLocalizedDescriptionKey: "启动命令失败：\(error.localizedDescription)"])))
                }
            }
        }
    }

    private nonisolated static func runHTTPRPCSequence(
        server: MCPServerConfig,
        requests: [[String: Any]],
        targetResponseId: Int,
        timeoutSeconds: Int
    ) async throws -> [String: Any] {
        let endpoint = server.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: endpoint), url.scheme?.hasPrefix("http") == true else {
            throw NSError(domain: "LoomaMCP", code: 20, userInfo: [NSLocalizedDescriptionKey: "无效的 HTTP MCP Endpoint URL"])
        }

        var sessionId: String? = nil
        var targetResponse: [String: Any]? = nil

        for reqObj in requests {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = TimeInterval(max(5, timeoutSeconds))
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            if let sid = sessionId, !sid.isEmpty {
                req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id")
            }
            for h in server.headers where !h.key.trimmingCharacters(in: .whitespaces).isEmpty {
                req.setValue(h.value, forHTTPHeaderField: h.key.trimmingCharacters(in: .whitespaces))
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: reqObj)

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { continue }
            if let returnedSid = http.value(forHTTPHeaderField: "Mcp-Session-Id"), !returnedSid.isEmpty {
                sessionId = returnedSid
            }

            let isNotification = (reqObj["id"] == nil)
            if !(200...299).contains(http.statusCode) {
                if isNotification && http.statusCode == 202 { continue }
                let snippet = String(decoding: data.prefix(240), as: UTF8.self)
                throw NSError(domain: "LoomaMCP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(snippet)"])
            }
            if isNotification { continue }

            let parsed = parseHTTPOrSSEPayload(data, matchingId: targetResponseId)
            if let reqId = reqObj["id"] as? Int, reqId == targetResponseId {
                targetResponse = parsed ?? parseAnyFirstJSONObject(data)
            }
        }

        guard let finalResp = targetResponse else {
            throw NSError(domain: "LoomaMCP", code: 21, userInfo: [NSLocalizedDescriptionKey: "远程 MCP 服务未返回有效的 JSON-RPC 响应"])
        }
        return finalResp
    }

    // MARK: - JSON-RPC Parsing Helpers

    private nonisolated static func makeInitializeRequest(id: Int) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:],
                "clientInfo": [
                    "name": "Looma",
                    "version": AppVersionInfo.semanticVersion
                ]
            ]
        ]
    }

    private nonisolated static func makeInitializedNotification() -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ]
    }

    private nonisolated static func findRPCResponse(in data: Data, matchingId targetId: Int) -> [String: Any]? {
        let text = String(decoding: data, as: UTF8.self)
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("{") else { continue }
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            if matchesRPCId(obj["id"], targetId: targetId) {
                return obj
            }
        }
        return nil
    }

    private nonisolated static func parseHTTPOrSSEPayload(_ data: Data, matchingId targetId: Int) -> [String: Any]? {
        if let direct = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if matchesRPCId(direct["id"], targetId: targetId) || direct["result"] != nil || direct["error"] != nil {
                return direct
            }
        }
        // Streamable HTTP SSE format (`data: {...}`)
        let text = String(decoding: data, as: UTF8.self)
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard let d = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            if matchesRPCId(obj["id"], targetId: targetId) {
                return obj
            }
        }
        return nil
    }

    private nonisolated static func parseAnyFirstJSONObject(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private nonisolated static func matchesRPCId(_ rawId: Any?, targetId: Int) -> Bool {
        if let n = rawId as? Int { return n == targetId }
        if let s = rawId as? String { return s == String(targetId) }
        return false
    }

    private nonisolated static func extractRPCError(_ obj: [String: Any]) -> String? {
        if let err = obj["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? "MCP 返回未知错误"
            if let code = err["code"] as? Int {
                return "[\(code)] \(msg)"
            }
            return msg
        }
        return nil
    }

    nonisolated static func summarizeInputSchema(_ schema: [String: Any]?) -> String {
        guard let schema, let props = schema["properties"] as? [String: Any], !props.isEmpty else {
            return ""
        }
        let required = Set((schema["required"] as? [String]) ?? [])
        return props.keys.sorted().prefix(6).map { key in
            let meta = props[key] as? [String: Any]
            let typeName = (meta?["type"] as? String) ?? "any"
            let reqMark = required.contains(key) ? "*" : "?"
            return "\(key)\(reqMark):\(typeName)"
        }.joined(separator: ", ")
    }
}
