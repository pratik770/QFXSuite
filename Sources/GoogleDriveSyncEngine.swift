import Foundation
import CryptoKit
import Security

@MainActor
final class GoogleDriveSyncEngine: ObservableObject {
    static let shared = GoogleDriveSyncEngine()

    @Published var isSyncing: Bool = false
    @Published var statusText: String = "Ready to sync"
    @Published var etaText: String = ""
    @Published var lastSyncSummary: String = "Not synced yet"
    @Published var logs: [String] = []

    private var syncTask: Task<Void, Never>?
    private let backupRootFolderName = "QFXSuite_Backup"

    // Keychain Keys
    private let kcService = "com.qfxsuite.gdrive"
    private let kcClientId = "client_id"
    private let kcClientSecret = "client_secret"
    private let kcRefreshToken = "refresh_token"

    private init() {
        if let saved = UserDefaults.standard.string(forKey: "qfx_gdrive_last_summary"), !saved.isEmpty {
            lastSyncSummary = saved
            statusText = saved
        }
    }

    // MARK: - Dynamic Local Folder Resolution
    private func resolveLocalSuiteRoot() -> (url: URL, isSecurityScoped: Bool) {
        let fm = FileManager.default
        let expectedSubfolders = ["shows", "state", "summary", "seat layout"]

        // 1. Check for any security-scoped bookmark saved in UserDefaults (e.g. external Pythonista QFXSuite folder)
        for (_, value) in UserDefaults.standard.dictionaryRepresentation() {
            if let bookmarkData = value as? Data, bookmarkData.count > 64 {
                var isStale = false
                if let resolvedURL = try? URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ) {
                    let scoped = resolvedURL.startAccessingSecurityScopedResource()
                    let hasData = expectedSubfolders.contains {
                        fm.fileExists(atPath: resolvedURL.appendingPathComponent($0).path)
                    }
                    if hasData {
                        return (resolvedURL, scoped)
                    }
                    let nested = resolvedURL.appendingPathComponent("QFXSuite", isDirectory: true)
                    let nestedHasData = expectedSubfolders.contains {
                        fm.fileExists(atPath: nested.appendingPathComponent($0).path)
                    }
                    if nestedHasData {
                        return (nested, scoped)
                    }
                    if scoped {
                        resolvedURL.stopAccessingSecurityScopedResource()
                    }
                }
            }
        }

        // 2. Check app sandbox Documents/QFXSuite
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let subSuite = docs.appendingPathComponent("QFXSuite", isDirectory: true)
        if expectedSubfolders.contains(where: { fm.fileExists(atPath: subSuite.appendingPathComponent($0).path) }) {
            return (subSuite, false)
        }

        // 3. Check app sandbox Documents directly
        if expectedSubfolders.contains(where: { fm.fileExists(atPath: docs.appendingPathComponent($0).path) }) {
            return (docs, false)
        }

        if fm.fileExists(atPath: subSuite.path) {
            return (subSuite, false)
        }
        return (docs, false)
    }

    var hasCredentials: Bool {
        !getClientId().isEmpty && !getClientSecret().isEmpty && !getRefreshToken().isEmpty
    }

    func getClientId() -> String { readKeychain(account: kcClientId) }
    func getClientSecret() -> String { readKeychain(account: kcClientSecret) }
    func getRefreshToken() -> String { readKeychain(account: kcRefreshToken) }

    func saveCredentials(clientId: String, clientSecret: String, refreshToken: String) {
        saveKeychain(account: kcClientId, value: clientId.trimmingCharacters(in: .whitespacesAndNewlines))
        saveKeychain(account: kcClientSecret, value: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines))
        saveKeychain(account: kcRefreshToken, value: refreshToken.trimmingCharacters(in: .whitespacesAndNewlines))
        appendLog("✅ OAuth2 credentials saved to iOS Keychain.")
    }

    func resetManifest() {
        let resolved = resolveLocalSuiteRoot()
        defer {
            if resolved.isSecurityScoped {
                resolved.url.stopAccessingSecurityScopedResource()
            }
        }
        let url = manifestFileURL(rootURL: resolved.url)
        try? FileManager.default.removeItem(at: url)
        appendLog("🗑 Local sync manifest reset. Next sync will verify/upload all files.")
    }

    func cancelSync() {
        syncTask?.cancel()
        isSyncing = false
        etaText = ""
        statusText = "Sync cancelled"
        appendLog("🛑 Google Drive sync cancelled by user.")
    }

    func startIncrementalSync() {
        guard !isSyncing else { return }
        guard hasCredentials else {
            statusText = "Missing Google OAuth2 credentials"
            appendLog("⚠️ Please enter Client ID, Client Secret, and Refresh Token first.")
            return
        }

        isSyncing = true
        etaText = "Scanning..."
        statusText = "Scanning local files..."
        logs.removeAll()

        syncTask = Task {
            await performIncrementalSync()
        }
    }

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 400 {
            logs.removeFirst(logs.count - 400)
        }
    }

    // MARK: - Sequential Incremental Sync Pipeline
    private func performIncrementalSync() async {
        defer {
            isSyncing = false
            etaText = ""
        }

        let resolved = resolveLocalSuiteRoot()
        let rootURL = resolved.url
        defer {
            if resolved.isSecurityScoped {
                rootURL.stopAccessingSecurityScopedResource()
            }
        }

        do {
            guard FileManager.default.fileExists(atPath: rootURL.path) else {
                statusText = "No QFXSuite folder found"
                appendLog("⚠️ Folder not found at: \(rootURL.path)")
                return
            }

            appendLog("📁 Source folder: \(rootURL.lastPathComponent)")
            appendLog("🔐 Refreshing Google OAuth2 access token...")
            let accessToken = try await fetchAccessToken()

            appendLog("📂 Scanning local files & computing SHA-256 hashes...")
            var manifest = loadManifest(rootURL: rootURL)
            let localFiles = enumerateLocalFiles(rootURL: rootURL)

            if localFiles.isEmpty {
                statusText = "No data files found to sync"
                appendLog("⚠️ No .json or .csv files found in shows, state, summary, or seat layout inside \(rootURL.lastPathComponent).")
                return
            }

            var toSync: [(relPath: String, url: URL, sha256: String)] = []
            var skippedCount = 0

            for (relPath, fileURL) in localFiles {
                if Task.isCancelled { return }
                guard let data = try? Data(contentsOf: fileURL) else { continue }
                let hash = sha256Hex(data)

                if manifest[relPath] == hash {
                    skippedCount += 1
                } else {
                    toSync.append((relPath: relPath, url: fileURL, sha256: hash))
                }
            }

            if toSync.isEmpty {
                let ts = Self.timestampString()
                let msg = "Synced (\(ts)): +0 new, 0 updated, \(skippedCount) skipped"
                statusText = msg
                lastSyncSummary = msg
                UserDefaults.standard.set(msg, forKey: "qfx_gdrive_last_summary")
                appendLog("✅ All \(skippedCount) files are already up to date on Google Drive.")
                return
            }

            let backupRootId = try await findOrCreateFolder(name: backupRootFolderName, parentId: "root", token: accessToken)
            var folderCache: [String: String] = ["": backupRootId]

            let total = toSync.count
            let startTime = Date()
            var newCount = 0
            var updatedCount = 0
            var failedCount = 0

            for (index, item) in toSync.enumerated() {
                if Task.isCancelled { return }

                let step = index + 1
                let shortName = item.url.lastPathComponent
                statusText = "Syncing (\(step)/\(total)): \(shortName)"

                if step >= 2 {
                    let elapsed = Date().timeIntervalSince(startTime)
                    if elapsed > 0.5 {
                        let rate = Double(index) / elapsed
                        let remaining = max(0, total - index)
                        let etaSecs = Int((Double(remaining) / rate).rounded())
                        etaText = etaSecs >= 60 ? "ETA ~\(etaSecs / 60)m \(etaSecs % 60)s" : "ETA ~\(etaSecs)s"
                    }
                }

                do {
                    let comps = item.relPath.split(separator: "/").map(String.init)
                    let fileName = comps.last ?? shortName
                    let parentRelFolder = comps.dropLast().joined(separator: "/")

                    let parentId = try await resolveFolderHierarchy(
                        relFolderPath: parentRelFolder,
                        rootId: backupRootId,
                        cache: &folderCache,
                        token: accessToken
                    )

                    let fileData = try Data(contentsOf: item.url)
                    let mimeType = fileName.lowercased().hasSuffix(".csv") ? "text/csv" : "application/json"

                    let existingId = try await findFileId(name: fileName, parentId: parentId, token: accessToken)
                    try await uploadMultipart(
                        fileName: fileName,
                        parentId: parentId,
                        existingFileId: existingId,
                        data: fileData,
                        mimeType: mimeType,
                        token: accessToken
                    )

                    manifest[item.relPath] = item.sha256
                    if existingId == nil {
                        newCount += 1
                        appendLog("⬆️ Uploaded: \(item.relPath)")
                    } else {
                        updatedCount += 1
                        appendLog("🔄 Updated: \(item.relPath)")
                    }

                    if step % 20 == 0 {
                        saveManifest(manifest, rootURL: rootURL)
                    }
                } catch {
                    failedCount += 1
                    appendLog("❌ Failed (\(shortName)): \(error.localizedDescription)")
                }
            }

            saveManifest(manifest, rootURL: rootURL)

            let ts = Self.timestampString()
            let failSuffix = failedCount > 0 ? ", \(failedCount) failed" : ""
            let summary = "Synced (\(ts)): +\(newCount) new, \(updatedCount) updated, \(skippedCount) skipped\(failSuffix)"
            statusText = summary
            lastSyncSummary = summary
            UserDefaults.standard.set(summary, forKey: "qfx_gdrive_last_summary")
            appendLog("✅ \(summary)")
        } catch {
            statusText = "Sync error: \(error.localizedDescription)"
            appendLog("❌ Sync error: \(error.localizedDescription)")
        }
    }

    // MARK: - Local File Enumeration & Manifest
    private func enumerateLocalFiles(rootURL: URL) -> [(String, URL)] {
        let allowedRoots = ["shows", "state", "summary", "seat layout"]
        var results: [(String, URL)] = []
        let fm = FileManager.default
        let basePrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

        for folder in allowedRoots {
            let dirURL = rootURL.appendingPathComponent(folder)
            guard fm.fileExists(atPath: dirURL.path),
                  let enumerator = fm.enumerator(at: dirURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
                continue
            }

            for case let fileURL as URL in enumerator {
                guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                      vals.isRegularFile == true else { continue }
                let ext = fileURL.pathExtension.lowercased()
                guard ext == "json" || ext == "csv" else { continue }

                let relPath = fileURL.path.replacingOccurrences(of: basePrefix, with: "")
                results.append((relPath, fileURL))
            }
        }
        return results.sorted { $0.0 < $1.0 }
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func manifestFileURL(rootURL: URL) -> URL {
        rootURL.appendingPathComponent(".gdrive_sync_manifest.json")
    }

    private func loadManifest(rootURL: URL) -> [String: String] {
        let url = manifestFileURL(rootURL: rootURL)
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func saveManifest(_ manifest: [String: String], rootURL: URL) {
        let url = manifestFileURL(rootURL: rootURL)
        if let data = try? JSONEncoder().encode(manifest) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Google Drive REST API Helpers
    private enum DriveAPIError: LocalizedError {
        case authFailed(String)
        case httpError(Int, String)

        var errorDescription: String? {
            switch self {
            case .authFailed(let msg): return "Auth failed: \(msg)"
            case .httpError(let code, let body): return "HTTP \(code): \(body.prefix(120))"
            }
        }
    }

    private func fetchAccessToken() async throws -> String {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw DriveAPIError.authFailed("Invalid OAuth URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params = [
            "client_id": getClientId(),
            "client_secret": getClientSecret(),
            "refresh_token": getRefreshToken(),
            "grant_type": "refresh_token"
        ]
        req.httpBody = params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["access_token"] as? String else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw DriveAPIError.authFailed(body)
        }
        return token
    }

    private func resolveFolderHierarchy(
        relFolderPath: String,
        rootId: String,
        cache: inout [String: String],
        token: String
    ) async throws -> String {
        if let cached = cache[relFolderPath] {
            return cached
        }
        let segments = relFolderPath.split(separator: "/").map(String.init)
        var currentParentId = rootId
        var currentPath = ""

        for seg in segments {
            currentPath = currentPath.isEmpty ? seg : "\(currentPath)/\(seg)"
            if let existing = cache[currentPath] {
                currentParentId = existing
            } else {
                let id = try await findOrCreateFolder(name: seg, parentId: currentParentId, token: token)
                cache[currentPath] = id
                currentParentId = id
            }
        }
        return currentParentId
    }

    private func findOrCreateFolder(name: String, parentId: String, token: String) async throws -> String {
        if let existingId = try await findFileId(
            name: name,
            parentId: parentId,
            mimeFilter: "application/vnd.google-apps.folder",
            token: token
        ) {
            return existingId
        }

        let url = URL(string: "https://www.googleapis.com/drive/v3/files")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let meta: [String: Any] = [
            "name": name,
            "mimeType": "application/vnd.google-apps.folder",
            "parents": [parentId]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: meta)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw DriveAPIError.httpError(code, body)
        }
        return id
    }

    private func findFileId(
        name: String,
        parentId: String,
        mimeFilter: String? = nil,
        token: String
    ) async throws -> String? {
        let escapedName = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        var q = "name = '\(escapedName)' and '\(parentId)' in parents and trashed = false"
        if let mime = mimeFilter {
            q += " and mimeType = '\(mime)'"
        }

        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: q),
            URLQueryItem(name: "fields", value: "files(id)"),
            URLQueryItem(name: "pageSize", value: "1")
        ]

        var req = URLRequest(url: comps.url!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = json["files"] as? [[String: Any]] else {
            return nil
        }
        return files.first?["id"] as? String
    }

    private func uploadMultipart(
        fileName: String,
        parentId: String,
        existingFileId: String?,
        data: Data,
        mimeType: String,
        token: String
    ) async throws {
        let isUpdate = existingFileId != nil
        let urlString = isUpdate
            ? "https://www.googleapis.com/upload/drive/v3/files/\(existingFileId!)?uploadType=multipart"
            : "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart"

        var req = URLRequest(url: URL(string: urlString)!)
        req.httpMethod = isUpdate ? "PATCH" : "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let boundary = "QFXBoundary-\(UUID().uuidString)"
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var meta: [String: Any] = ["name": fileName]
        if !isUpdate {
            meta["parents"] = [parentId]
        }
        let metaData = try JSONSerialization.data(withJSONObject: meta)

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
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

        guard (200...299).contains(code) else {
            let errBody = String(data: respData, encoding: .utf8) ?? ""
            throw DriveAPIError.httpError(code, errBody)
        }
    }

    // MARK: - Keychain Helpers
    private func saveKeychain(account: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: kcService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func readKeychain(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: kcService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func timestampString() -> String {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy, HH:mm"
        return df.string(from: Date())
    }
}