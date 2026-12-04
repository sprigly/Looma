import Foundation

/// Migrate only Looma's single-file snapshots directly below the configured remote prefix.
struct RemoteBackupHistory {
    let settings: AppSettings
    let secrets: LocalSecretsVault
    let session: URLSession
    let now: Date
    private var prefix: String { settings.backupPathPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
    private var dav: Bool { settings.backupProvider == .webDAV }

    private func request(_ method: String, file: String? = nil, query: [String: String] = [:], body: Data = Data()) throws -> URLRequest {
        if dav {
            guard let base = URL(string: settings.backupEndpoint), ["https", "http"].contains(base.scheme),
                  !settings.webdavUsername.isEmpty, !secrets.webdavPassword.isEmpty else {
                throw VersionedBackup.invalid("WebDAV 地址或凭据缺失")
            }
            var dir = base
            if !prefix.isEmpty { dir.appendPathComponent(prefix, isDirectory: true) }
            var req = URLRequest(url: file.map { dir.appendingPathComponent($0) } ?? dir)
            req.httpMethod = method
            req.setValue("Basic " + Data("\(settings.webdavUsername):\(secrets.webdavPassword)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
            req.httpBody = body.isEmpty ? nil : body
            return req
        }
        let r2 = settings.backupProvider == .cloudflareR2
        return try BackupService.signedS3Request(method: method,
            endpointStr: r2 ? settings.effectiveR2Endpoint : settings.backupEndpoint, bucket: settings.backupBucket,
            objectKey: file.map { prefix.isEmpty ? $0 : "\(prefix)/\($0)" },
            region: r2 ? "auto" : settings.s3Region, usePathStyle: r2 || settings.s3UsePathStyle,
            accessKeyId: secrets.backupAccessKeyId, secretKey: secrets.backupSecretKey, payload: body, now: now, query: query)
    }
    private func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw VersionedBackup.invalid("远端历史快照操作失败（\(request.httpMethod ?? "")，HTTP \(status)）。")
        }
        return (data, http)
    }

    func encryptExisting(with secret: String) async throws {
        var token: String?
        var usedTokens = Set<String>()
        repeat {
            let list: URLRequest
            if dav {
                var req = try request("PROPFIND", body: Data("<?xml version=\"1.0\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:getetag/></d:prop></d:propfind>".utf8))
                req.setValue("1", forHTTPHeaderField: "Depth")
                req.setValue("application/xml", forHTTPHeaderField: "Content-Type")
                list = req
            } else {
                var query = ["list-type": "2", "prefix": prefix.isEmpty ? "looma-snapshot-" : "\(prefix)/looma-snapshot-"]
                if let token { query["continuation-token"] = token }
                list = try request("GET", query: query)
            }
            let (bytes, response) = try await session.data(for: list)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if dav && status == 404 { return } // New collection, created by the upload.
            guard (200..<300).contains(status) else { throw VersionedBackup.invalid("无法列举远端历史快照（HTTP \(status)）。") }
            let xml = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever])
            let expected = dav ? "multistatus" : "ListBucketResult"
            guard xml.rootElement()?.localName == expected else { throw VersionedBackup.invalid("远端历史列表格式错误") }
            let expression = dav ? "//*[local-name()='response']/*[local-name()='href']" : "//*[local-name()='Contents']/*[local-name()='Key']"
            for node in try xml.nodes(forXPath: expression) {
                guard let value = node.stringValue else { continue }
                let name: String
                if dav {
                    guard let base = list.url, let child = URL(string: value, relativeTo: base)?.absoluteURL,
                          child.host == base.host,
                          child.deletingLastPathComponent().path.trimmingTrailingSlash == base.path.trimmingTrailingSlash else { continue }
                    name = child.lastPathComponent
                } else {
                    let path = prefix.isEmpty ? "" : prefix + "/"
                    guard value.hasPrefix(path) else { continue }
                    name = String(value.dropFirst(path.count))
                }
                guard name.hasPrefix("looma-snapshot-"), name.hasSuffix(".json"), !name.contains("/"), !name.contains("..") else { continue }
                try await encryptFile(name, secret: secret)
            }
            token = nil
            if !dav, try xml.nodes(forXPath: "//*[local-name()='IsTruncated']").first?.stringValue == "true" {
                guard let next = try xml.nodes(forXPath: "//*[local-name()='NextContinuationToken']").first?.stringValue,
                      !next.isEmpty, usedTokens.insert(next).inserted else { throw VersionedBackup.invalid("远端快照分页不完整") }
                token = next
            }
        } while token != nil
    }

    private func encryptFile(_ name: String, secret: String) async throws {
        let get = try request("GET", file: name)
        let (old, metadata) = try await fetch(get)
        if (try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: old))?.format == "looma-e2ee-v1" { return }
        _ = try BackupService.inspectSnapshotPayload(old)
        let encrypted = try BackupCrypto.encrypt(plaintext: old, passphrase: secret)
        guard try BackupCrypto.decrypt(envelopeData: encrypted, passphrase: secret) == old,
              let etag = metadata.value(forHTTPHeaderField: "ETag"), !etag.isEmpty, !etag.hasPrefix("W/") else {
            throw VersionedBackup.invalid("远端文件缺少可靠的版本标识，原快照已保留。")
        }
        var put = try request("PUT", file: name, body: encrypted)
        put.setValue(etag, forHTTPHeaderField: "If-Match")
        _ = try await fetch(put)
        let (verified, _) = try await fetch(get)
        guard verified == encrypted else { throw VersionedBackup.invalid("远端快照转换后回读校验失败") }
    }
}

private extension String {
    var trimmingTrailingSlash: String { hasSuffix("/") && count > 1 ? String(dropLast()) : self }
}
