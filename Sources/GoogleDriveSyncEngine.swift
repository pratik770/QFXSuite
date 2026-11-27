import CryptoKit
import Foundation
import Security
import SwiftUI

struct DriveSyncEntry: Codable {
    var fileId: String
    var sha256: String
    var size: Int64
    var syncedAt: String
}

struct DriveSyncManifest: Codable {
    var rootFolderId: String = ""
    var folderCache: [String: String] = [:] // "seat layout/2026-11-27" -> Drive Folder ID
    var files: [String: DriveSyncEntry] = [:] // relativePath -> DriveSyncEntry
}

@MainActor
final class GoogleDriveSyncEngine: ObservableObject {
    static let shared = GoogleDriveSyncEngine()

    @Published var isSyncing = false
    @Published var statusText = "Idle"
    @Published var logs: [String] = []
    @Published var lastSyncSummary: String = UserDefaults.standard.string(forKey: "qfx_gdrive_last_sync") ?? "Never synced"

    private var cancelRequested = false

    // Keychain Keys
    private let kcClientId = "qfx_gdrive_client_id"
    private let kcClientSecret = "qfx_gdrive_client_secret"
    private let kcRefreshToken = "qfx_gdrive_refresh_token"

    var hasCredentials: Bool {
        !getClientId().isEmpty && !getClientSecret().isEmpty && !getRefreshToken().isEmpty
    }

    func getClientId() -> String { readKeychain(kcClientId) ?? "" }
    func getClientSecret() -> String { readKeychain(kcClientSecret) ?? "" }
    func getRefreshToken() -> String { readKeychain(kcRefreshToken) ?? "" }

    func saveCredentials(clientId: String, clientSecret: String, refreshToken: String) {
        saveKeychain(kcClientId, value: clientId.trimmingCharacters(in: .whitespacesAndNewlines))
        saveKeychain(kcClientSecret, value: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines))
        saveKeychain(kcRefreshToken, value: refreshToken.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func clearCredentials() {
        deleteKeychain(kcClientId)
        deleteKeychain(kcClientSecret)
        deleteKeychain(kcRefreshToken)
    }

    func cancelSync() {
        cancelRequested = true
        statusText = "Cancelling sync..."
    }

    func resetManifest() {
        let url = QFXStorage.shared.rootDir.appendingPathComponent("gdrive_sync_manifest.json")
        try? FileManager.default.removeItem(at: url)
        appendLog("🗑 Cleared local Drive sync manifest. Next sync will verify/upload all files.")
    }

    func startIncrementalSync() {
        guard !isSyncing else { return }
        guard hasCredentials else {
            statusText = "Missing Google Drive OAuth credentials."
            return
        }

        isSyncing = true
        cancelRequested = false
        logs = []
        statusText = "Authenticating with Google Drive..."

        let clientId = getClientId()
        let clientSecret = getClientSecret()
        let refreshToken = getRefreshToken()
        let rootDir = QFXStorage.shared.rootDir

        Task {
            do {
                let accessToken = try await Self.fetchAccessToken(
                    clientId: clientId,
                    clientSecret: clientSecret,
                    refreshToken: refreshToken
                )
                appendLog("✅ OAuth access token refreshed.")

                let resultMsg = try await Task.detached(priority: .userInitiated) { [weak self] () -> String in
                    let fm = FileManager.default
                    let manifestURL = rootDir.appendingPathComponent("gdrive_sync_manifest.json")
                    var manifest = Self.loadManifest(from: manifestURL)

                    // 1. Ensure top-level "QFXSuite_Backup" folder exists
                    if manifest.rootFolderId.isEmpty {
                        let rootId = try await Self.findOrCreateFolder(
                            name: "QFXSuite_Backup",
                            parentId: "root",
                            token: accessToken
                        )
                        manifest.rootFolderId = rootId
                        Self.saveManifest(manifest, to: manifestURL)
                    }

                    // 2. Collect all candidate files across the 7 QFXSuite data folders
                    let validFolders = Array(QFXConfig.exportSubdirs.values).sorted()
                    var localFiles: [(relPath: String, url: URL, size: Int64)] = []

                    for sub in validFolders {
                        let subURL = rootDir.appendingPathComponent(sub, isDirectory: true)
                        guard let enumerator = fm.enumerator(
                            at: subURL,
                            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]
                        )?.allObjects as? [URL] else { continue }

                        let basePath = rootDir.standardizedFileURL.path
                        for itemURL in enumerator {
                            let vals = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                            if vals?.isDirectory == true { continue }
                            let name = itemURL.lastPathComponent
                            if name.hasPrefix(".") { continue }

                            let itemPath = itemURL.standardizedFileURL.path
                            guard itemPath.hasPrefix(basePath) else { continue }
                            let rel = String(itemPath.dropFirst(basePath.count))
                                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                            let fSize = Int64(vals?.fileSize ?? 0)
                            localFiles.append((relPath: rel, url: itemURL, size: fSize))
                        }
                    }

                    await MainActor.run {
                        self?.appendLog("📂 Scanned \(localFiles.count) local files across \(validFolders.count) folders.")
                    }

                    var uploadedNew = 0
                    var updatedExisting = 0
                    var skippedUnchanged = 0
                    var failedCount = 0

                    for (idx, item) in localFiles.enumerated() {
                        if await MainActor.run(body: { self?.cancelRequested == true }) {
                            break
                        }

                        // Compute SHA-256 hash
                        guard let data = try? Data(contentsOf: item.url) else {
                            failedCount += 1
                            continue
                        }
                        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

                        // Skip if identical hash already synced
                        if let existing = manifest.files[item.relPath],
                           existing.sha256 == hash,
                           !existing.fileId.isEmpty {
                            skippedUnchanged += 1
                            continue
                        }

                        await MainActor.run {
                            self?.statusText = "Syncing (\(idx + 1)/\(localFiles.count)): \(item.url.lastPathComponent)"
                        }

                        do {
                            let mimeType = item.url.pathExtension.lowercased() == "json"
                                ? "application/json"
                                : (item.url.pathExtension.lowercased() == "csv" ? "text/csv" : "text/plain")

                            let nowIso = ISO8601DateFormatter().string(from: Date())

                            if let existing = manifest.files[item.relPath], !existing.fileId.isEmpty {
                                // Update modified file in place (PATCH)
                                try await Self.updateDriveFile(
                                    fileId: existing.fileId,
                                    data: data,
                                    mimeType: mimeType,
                                    token: accessToken
                                )
                                manifest.files[item.relPath] = DriveSyncEntry(
                                    fileId: existing.fileId,
                                    sha256: hash,
                                    size: item.size,
                                    syncedAt: nowIso
                                )
                                updatedExisting += 1
                                await MainActor.run {
                                    self?.appendLog("🔄 Updated: \(item.relPath)")
                                }
                            } else {
                                // Ensure parent folder hierarchy exists on Drive
                                let folderComponents = item.relPath.split(separator: "/").dropLast().map(String.init)
                                let parentId = try await Self.ensureFolderHierarchy(
                                    components: folderComponents,
                                    rootId: manifest.rootFolderId,
                                    manifest: &manifest,
                                    token: accessToken
                                )

                                let newFileId = try await Self.uploadNewDriveFile(
                                    name: item.url.lastPathComponent,
                                    parentId: parentId,
                                    data: data,
                                    mimeType: mimeType,
                                    token: accessToken
                                )
                                manifest.files[item.relPath] = DriveSyncEntry(
                                    fileId: newFileId,
                                    sha256: hash,
                                    size: item.size,
                                    syncedAt: nowIso
                                )
                                uploadedNew += 1
                                await MainActor.run {
                                    self?.appendLog("⬆️ Uploaded: \(item.relPath)")
                                }
                            }

                            // Persist manifest incrementally every 10 changes so progress is never lost
                            if (uploadedNew + updatedExisting) % 10 == 0 {
                                Self.saveManifest(manifest, to: manifestURL)
                            }
                        } catch {
                            failedCount += 1
                            await MainActor.run {
                                self?.appendLog("⚠️ Failed \(item.url.lastPathComponent): \(error.localizedDescription)")
                            }
                        }
                    }

                    Self.saveManifest(manifest, to: manifestURL)
                    let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
                    return "Synced (\(stamp)): +\(uploadedNew) new, \(updatedExisting) updated, \(skippedUnchanged) skipped" + (failedCount > 0 ? ", \(failedCount) failed" : "")
                }.value

                lastSyncSummary = resultMsg
                UserDefaults.standard.set(resultMsg, forKey: "qfx_gdrive_last_sync")
                statusText = resultMsg
                appendLog("✅ \(resultMsg)")
            } catch {
                statusText = "Sync Error: \(error.localizedDescription)"
                appendLog("❌ \(error.localizedDescription)")
            }
            isSyncing = false
        }
    }

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 400 {
            logs.removeFirst(logs.count - 400)
        }
    }

    // MARK: - Google OAuth2 & Drive REST v3 Networking
    nonisolated private static func fetchAccessToken(
        clientId: String,
        clientSecret: String,
        refreshToken: String
    ) async throws -> String {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params = [
            "client_id": clientId,
            "client_secret": clientSecret,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        let bodyString = params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
        req.httpBody = bodyString.data(using: .utf8)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "GDriveAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: errText])
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["access_token"] as? String else {
            throw NSError(domain: "GDriveAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "No access_token in response"])
        }
        return token
    }

    nonisolated private static func ensureFolderHierarchy(
        components: [String],
        rootId: String,
        manifest: inout DriveSyncManifest,
        token: String
    ) async throws -> String {
        var currentParent = rootId
        var currentPath = ""

        for part in components {
            currentPath = currentPath.isEmpty ? part : "\(currentPath)/\(part)"
            if let cachedId = manifest.folderCache[currentPath], !cachedId.isEmpty {
                currentParent = cachedId
                continue
            }
            let folderId = try await findOrCreateFolder(name: part, parentId: currentParent, token: token)
            manifest.folderCache[currentPath] = folderId
            currentParent = folderId
        }
        return currentParent
    }

    nonisolated private static func findOrCreateFolder(
        name: String,
        parentId: String,
        token: String
    ) async throws -> String {
        let escapedName = name.replacingOccurrences(of: "'", with: "\\'")
        let query = "name='\(escapedName)' and '\(parentId)' in parents and mimeType='application/vnd.google-apps.folder' and trashed=false"
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name)")
        ]

        var getReq = URLRequest(url: comps.url!)
        getReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (getData, _) = try await URLSession.shared.data(for: getReq)
        if let json = try? JSONSerialization.jsonObject(with: getData) as? [String: Any],
           let files = json["files"] as? [[String: Any]],
           let existingId = files.first?["id"] as? String {
            return existingId
        }

        // Create folder
        var createReq = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files")!)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let meta: [String: Any] = [
            "name": name,
            "mimeType": "application/vnd.google-apps.folder",
            "parents": [parentId]
        ]
        createReq.httpBody = try JSONSerialization.data(withJSONObject: meta)

        let (postData, postResp) = try await URLSession.shared.data(for: createReq)
        if let http = postResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "GDriveFolder", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Folder create failed (\(http.statusCode))"])
        }
        guard let postJson = try? JSONSerialization.jsonObject(with: postData) as? [String: Any],
              let newId = postJson["id"] as? String else {
            throw NSError(domain: "GDriveFolder", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing folder ID"])
        }
        return newId
    }

    nonisolated private static func uploadNewDriveFile(
        name: String,
        parentId: String,
        data: Data,
        mimeType: String,
        token: String
    ) async throws -> String {
        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let metaDict: [String: Any] = ["name": name, "parents": [parentId]]
        let metaData = try JSONSerialization.data(withJSONObject: metaDict)

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/json; charset=UTF-8\r\n\r\n".data(using: .utf8)!)
        body.append(metaData)
        body.append("\r\n--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (respData, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "GDriveUpload", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Upload failed (\(http.statusCode))"])
        }
        guard let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let id = json["id"] as? String else {
            throw NSError(domain: "GDriveUpload", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing uploaded file ID"])
        }
        return id
    }

    nonisolated private static func updateDriveFile(
        fileId: String,
        data: Data,
        mimeType: String,
        token: String
    ) async throws {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files/\(fileId)?uploadType=media")!)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (_, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "GDrivePatch", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Update failed (\(http.statusCode))"])
        }
    }

    nonisolated private static func loadManifest(from url: URL) -> DriveSyncManifest {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(DriveSyncManifest.self, from: data) else {
            return DriveSyncManifest()
        }
        return decoded
    }

    nonisolated private static func saveManifest(_ manifest: DriveSyncManifest, to url: URL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(manifest) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Keychain Helpers
    private func saveKeychain(_ key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        deleteKeychain(key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecValueData as String: data
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func readKeychain(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    private func deleteKeychain(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}