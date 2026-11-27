import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit

struct DriveSyncEntry: Codable {
    var fileId: String
    var sha256: String
    var size: Int64
    var syncedAt: String
}

struct DriveSyncManifest: Codable {
    var rootFolderId: String = ""
    var folderCache: [String: String] = [:]
    var files: [String: DriveSyncEntry] = [:]
}

private struct PendingUploadItem {
    let relPath: String
    let url: URL
    let size: Int64
    let sha256: String
    let data: Data
    let existingFileId: String?
}

@MainActor
final class GoogleDriveSyncEngine: ObservableObject {
    static let shared = GoogleDriveSyncEngine()

    @Published var isSyncing = false
    @Published var statusText = "Idle"
    @Published var etaText = ""
    @Published var logs: [String] = []
    @Published var lastSyncSummary: String = UserDefaults.standard.string(forKey: "qfx_gdrive_last_sync") ?? "Never synced"

    private var cancelRequested = false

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
        etaText = ""
    }

    func resetManifest() {
        let url = QFXStorage.shared.rootDir.appendingPathComponent("gdrive_sync_manifest.json")
        try? FileManager.default.removeItem(at: url)
        appendLog("🗑 Cleared local Drive sync manifest. Next sync will verify/upload all files.")
    }

    func keepScreenAwake(_ awake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = awake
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
        etaText = "Calculating..."
        statusText = "Authenticating with Google Drive..."
        keepScreenAwake(true)

        let clientId = getClientId()
        let clientSecret = getClientSecret()
        let refreshToken = getRefreshToken()
        let rootDir = QFXStorage.shared.rootDir
        let engine = self

        Task {
            defer {
                engine.keepScreenAwake(false)
                engine.isSyncing = false
            }

            do {
                let accessToken = try await Self.fetchAccessToken(
                    clientId: clientId,
                    clientSecret: clientSecret,
                    refreshToken: refreshToken
                )
                if ProcessInfo.processInfo.isLowPowerModeEnabled {
                    appendLog("⚠️ Low Power Mode is ON — iOS may still dim/lock screen after 30s unless Low Power Mode is turned off.")
                } else {
                    appendLog("✅ OAuth token refreshed • Screen auto-lock disabled during sync.")
                }
                statusText = "Scanning local files for changes..."

                let resultMsg = try await Task.detached(priority: .userInitiated) { () -> String in
                    let fm = FileManager.default
                    let manifestURL = rootDir.appendingPathComponent("gdrive_sync_manifest.json")
                    var manifest = Self.loadManifest(from: manifestURL)

                    if manifest.rootFolderId.isEmpty {
                        let rootId = try await Self.findOrCreateFolder(
                            name: "QFXSuite_Backup",
                            parentId: "root",
                            token: accessToken
                        )
                        manifest.rootFolderId = rootId
                        Self.saveManifest(manifest, to: manifestURL)
                    }

                    // 1. Pre-scan & diff all local files
                    let validFolders = Array(QFXConfig.exportSubdirs.values).sorted()
                    var pendingQueue: [PendingUploadItem] = []
                    var skippedUnchanged = 0
                    var failedCount = 0
                    var totalScanned = 0

                    let basePath = rootDir.standardizedFileURL.path
                    for sub in validFolders {
                        let subURL = rootDir.appendingPathComponent(sub, isDirectory: true)
                        guard let enumerator = fm.enumerator(
                            at: subURL,
                            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]
                        )?.allObjects as? [URL] else { continue }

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
                            totalScanned += 1

                            guard let data = try? Data(contentsOf: itemURL) else {
                                failedCount += 1
                                continue
                            }
                            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

                            if let existing = manifest.files[rel],
                               existing.sha256 == hash,
                               !existing.fileId.isEmpty {
                                skippedUnchanged += 1
                                continue
                            }

                            pendingQueue.append(PendingUploadItem(
                                relPath: rel,
                                url: itemURL,
                                size: fSize,
                                sha256: hash,
                                data: data,
                                existingFileId: manifest.files[rel]?.fileId
                            ))
                        }
                    }

                    let totalPending = pendingQueue.count
                    let scannedSnapshot = totalScanned
                    let skippedSnapshot = skippedUnchanged
                    await MainActor.run {
                        engine.keepScreenAwake(true)
                        engine.appendLog("📂 Scanned \(scannedSnapshot) files: \(totalPending) to upload, \(skippedSnapshot) unchanged.")
                        if totalPending == 0 {
                            engine.etaText = "0s"
                        } else {
                            let estSec = Double(totalPending) * 0.45
                            engine.etaText = "ETA ~\(Self.formatDuration(estSec))"
                        }
                    }

                    // 2. Upload queued files with rolling ETA calculation
                    var uploadedNew = 0
                    var updatedExisting = 0
                    let uploadStart = Date()

                    for (idx, item) in pendingQueue.enumerated() {
                        if await MainActor.run(body: { engine.cancelRequested }) {
                            break
                        }

                        let completedCount = idx
                        let remainingCount = totalPending - completedCount
                        let etaString: String
                        if completedCount == 0 {
                            etaString = "ETA ~\(Self.formatDuration(Double(remainingCount) * 0.45))"
                        } else {
                            let elapsed = Date().timeIntervalSince(uploadStart)
                            let avgPerItem = elapsed / Double(completedCount)
                            let remSec = avgPerItem * Double(remainingCount)
                            etaString = "ETA ~\(Self.formatDuration(remSec))"
                        }

                        await MainActor.run {
                            // Re-assert idle timer disable on each iteration so SwiftUI sheets cannot clear it
                            if !UIApplication.shared.isIdleTimerDisabled {
                                UIApplication.shared.isIdleTimerDisabled = true
                            }
                            engine.etaText = etaString
                            engine.statusText = "Syncing (\(idx + 1)/\(totalPending)) • \(etaString): \(item.url.lastPathComponent)"
                        }

                        do {
                            let mimeType = item.url.pathExtension.lowercased() == "json"
                                ? "application/json"
                                : (item.url.pathExtension.lowercased() == "csv" ? "text/csv" : "text/plain")
                            let nowIso = ISO8601DateFormatter().string(from: Date())

                            if let fileId = item.existingFileId, !fileId.isEmpty {
                                try await Self.updateDriveFile(
                                    fileId: fileId,
                                    data: item.data,
                                    mimeType: mimeType,
                                    token: accessToken
                                )
                                manifest.files[item.relPath] = DriveSyncEntry(
                                    fileId: fileId,
                                    sha256: item.sha256,
                                    size: item.size,
                                    syncedAt: nowIso
                                )
                                updatedExisting += 1
                                await MainActor.run {
                                    engine.appendLog("🔄 Updated: \(item.relPath)")
                                }
                            } else {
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
                                    data: item.data,
                                    mimeType: mimeType,
                                    token: accessToken
                                )
                                manifest.files[item.relPath] = DriveSyncEntry(
                                    fileId: newFileId,
                                    sha256: item.sha256,
                                    size: item.size,
                                    syncedAt: nowIso
                                )
                                uploadedNew += 1
                                await MainActor.run {
                                    engine.appendLog("⬆️ Uploaded: \(item.relPath)")
                                }
                            }

                            if (uploadedNew + updatedExisting) % 10 == 0 {
                                Self.saveManifest(manifest, to: manifestURL)
                            }
                        } catch {
                            failedCount += 1
                            await MainActor.run {
                                engine.appendLog("⚠️ Failed \(item.url.lastPathComponent): \(error.localizedDescription)")
                            }
                        }
                    }

                    Self.saveManifest(manifest, to: manifestURL)
                    let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
                    return "Synced (\(stamp)): +\(uploadedNew) new, \(updatedExisting) updated, \(skippedSnapshot) skipped" + (failedCount > 0 ? ", \(failedCount) failed" : "")
                }.value

                lastSyncSummary = resultMsg
                UserDefaults.standard.set(resultMsg, forKey: "qfx_gdrive_last_sync")
                statusText = resultMsg
                etaText = ""
                appendLog("✅ \(resultMsg)")
            } catch {
                statusText = "Sync Error: \(error.localizedDescription)"
                etaText = ""
                appendLog("❌ \(error.localizedDescription)")
            }
        }
    }

    nonisolated private static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return "\(hrs)h \(mins)m"
        } else if mins > 0 {
            return "\(mins)m \(secs)s"
        } else {
            return "\(secs)s"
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