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
    private let maxConcurrentUploads = 4

    // Keychain Keys
    private let kcService = "com.qfxsuite.gdrive"
    private let kcClientId = "client_id"
    private let kcClientSecret = "client_secret"
    private let kcRefreshToken = "refresh_token"

    struct ManifestRecord: Codable, Sendable {
        var sha256: String
        var fileId: String?
    }

    private struct LocalScanItem: Sendable {
        let relativePath: String
        let parentRelFolder: String
        let fileName: String
        let fileURL: URL
        let sha256: String
        let existingFileId: String?
    }

    private struct UploadOutcome: Sendable {
        let relativePath: String
        let sha256: String
        let fileId: String?
        let isNew: Bool
        let errorMessage: String?
    }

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
                    let cleanURL = resolvedURL.resolvingSymlinksInPath()
                    let hasData = expectedSubfolders.contains {
                        fm.fileExists(atPath: cleanURL.appendingPathComponent($0).path)
                    }
                    if hasData {
                        return (cleanURL, scoped)
                    }
                    let nested = cleanURL.appendingPathComponent("QFXSuite", isDirectory: true)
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
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!.resolvingSymlinksInPath()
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

    // MARK: - Core Parallel Sync Pipeline
    private func performIncrementalSync() async {
        defer {
            isSyncing = false
            etaText = ""
        }

        let resolved = resolveLocalSuiteRoot()
        let rootURL = resolved.url.resolvingSymlinksInPath()
        defer {
            if resolved.isSecurityScoped {
                resolved.url.stopAccessingSecurityScopedResource()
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

            // Purge any stale "private..." manifest keys left over from pre-symlink builds
            let cleanedManifest = manifest.filter { !$0.key.hasPrefix("private") }
            if cleanedManifest.count != manifest.count {
                manifest = cleanedManifest
                saveManifest(manifest, rootURL: rootURL)
                appendLog("🧹 Cleaned legacy path entries from local manifest.")
            }

            let localFiles = enumerateLocalFiles(rootURL: rootURL)

            if localFiles.isEmpty {
                statusText = "No data files found to sync"
                appendLog("⚠️ No .json or .csv files found in shows, state, summary, or seat layout inside \(rootURL.lastPathComponent).")
                return
            }

            // Compute SHA-256 hashes off the main actor
            let hashedFiles = await Task.detached(priority: .userInitiated) {
                localFiles.compactMap { (relPath, fileURL) -> (String, URL, String)? in
                    guard let data = try? Data(contentsOf: fileURL) else { return nil }
                    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    return (relPath, fileURL, hash)
                }
            }.value

            var changedItems: [LocalScanItem] = []
            var skippedCount = 0

            for (relPath, fileURL, hash) in hashedFiles {
                if Task.isCancelled { return }
                if let existing = manifest[relPath], existing.sha256 == hash {
                    skippedCount += 1
                    continue
                }

                let comps = relPath.split(separator: "/").map(String.init)
                let fileName = comps.last ?? fileURL.lastPathComponent
                let parentRelFolder = comps.dropLast().joined(separator: "/")

                changedItems.append(LocalScanItem(
                    relativePath: relPath,
                    parentRelFolder: parentRelFolder,
                    fileName: fileName,
                    fileURL: fileURL,
                    sha256: hash,
                    existingFileId: manifest[relPath]?.fileId
                ))
            }

            if changedItems.isEmpty {
                let ts = Self.timestampString()
                let msg = "Synced (\(ts)): +0 new, 0 updated, \(skippedCount) skipped"
                statusText = msg
                lastSyncSummary = msg
                UserDefaults.standard.set(msg, forKey: "qfx_gdrive_last_summary")
                appendLog("✅ All \(skippedCount) files are already up to date on Google Drive.")
                return
            }

            // Step 1: Bulk-index existing Drive folders in 1-2 queries, then create only missing folders
            statusText = "Indexing Drive folders..."
            appendLog("📁 Indexing Google Drive folders for \(changedItems.count) changed files...")
            let backupRootId = try await findOrCreateFolder(name: backupRootFolderName, parentId: "root", token: accessToken)
            var folderCache: [String: String] = ["": backupRootId]

            // Fetch all folders on Drive in bulk so existing folders need zero per-folder queries
            let driveFolderLookup = try await fetchAllDriveFoldersByParent(token: accessToken)
            var queue: [(path: String, id: String)] = [("", backupRootId)]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                if let children = driveFolderLookup[current.id] {
                    for (childName, childId) in children {
                        let childPath = current.path.isEmpty ? childName : "\(current.path)/\(childName)"
                        folderCache[childPath] = childId
                        queue.append((childPath, childId))
                    }
                }
            }
            appendLog("📂 Indexed \(folderCache.count) existing Drive folders.")

            let uniqueFolderPaths = Set(changedItems.map(\.parentRelFolder)).sorted { a, b in
                a.split(separator: "/").count < b.split(separator: "/").count
            }

            let missingFolders = uniqueFolderPaths.filter { !$0.isEmpty && folderCache[$0] == nil }
            if !missingFolders.isEmpty {
                appendLog("🆕 Creating \(missingFolders.count) new folder paths on Drive...")
            }

            for (idx, folderPath) in uniqueFolderPaths.enumerated() where !folderPath.isEmpty {
                if Task.isCancelled { return }
                if folderCache[folderPath] == nil {
                    statusText = "Creating folder (\(idx + 1)/\(uniqueFolderPaths.count))..."
                }
                _ = try await resolveFolderHierarchy(
                    relFolderPath: folderPath,
                    rootId: backupRootId,
                    cache: &folderCache,
                    token: accessToken
                )
            }

            // Step 2: Upload changed files with bounded 4x concurrency
            let totalToUpload = changedItems.count
            let startTime = Date()
            var completedCount = 0
            var newCount = 0
            var updatedCount = 0
            var failedCount = 0

            appendLog("🚀 Uploading \(totalToUpload) files (\(maxConcurrentUploads)x parallel)...")

            await withTaskGroup(of: UploadOutcome.self) { group in
                var nextIdx = 0

                func enqueueNext() {
                    guard nextIdx < totalToUpload, !Task.isCancelled else { return }
                    let item = changedItems[nextIdx]
                    nextIdx += 1
                    let parentId = folderCache[item.parentRelFolder] ?? backupRootId

                    group.addTask { [weak self] in
                        guard let self else {
                            return UploadOutcome(relativePath: item.relativePath, sha256: item.sha256, fileId: nil, isNew: false, errorMessage: "Deallocated")
                        }
                        return await self.processSingleFile(item: item, parentId: parentId, token: accessToken)
                    }
                }

                for _ in 0..<min(maxConcurrentUploads, totalToUpload) {
                    enqueueNext()
                }

                for await outcome in group {
                    if Task.isCancelled { break }
                    completedCount += 1

                    let elapsed = Date().timeIntervalSince(startTime)
                    if completedCount >= 2 && elapsed > 0.5 {
                        let rate = Double(completedCount) / elapsed
                        let remaining = max(0, totalToUpload - completedCount)
                        let etaSecs = Int((Double(remaining) / rate).rounded())
                        etaText = etaSecs >= 60 ? "ETA ~\(etaSecs / 60)m \(etaSecs % 60)s" : "ETA ~\(etaSecs)s"
                    }

                    if let err = outcome.errorMessage {
                        failedCount += 1
                        appendLog("❌ Failed (\(itemShortName(outcome.relativePath))): \(err)")
                    } else {
                        manifest[outcome.relativePath] = ManifestRecord(sha256: outcome.sha256, fileId: outcome.fileId)
                        if outcome.isNew {
                            newCount += 1
                            appendLog("⬆️ Uploaded: \(outcome.relativePath)")
                        } else {
                            updatedCount += 1
                            appendLog("🔄 Updated: \(outcome.relativePath)")
                        }
                    }

                    statusText = "Syncing (\(completedCount)/\(totalToUpload)): \(itemShortName(outcome.relativePath))"

                    if completedCount % 25 == 0 {
                        saveManifest(manifest, rootURL: rootURL)
                    }

                    enqueueNext()
                }
            }

            saveManifest(manifest, rootURL: rootURL)

            if Task.isCancelled { return }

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

    private func itemShortName(_ relPath: String) -> String {
        relPath.split(separator: "/").last.map(String.init) ?? relPath
    }

    // MARK: - Single File Upload / Patch Worker
    nonisolated private func processSingleFile(item: LocalScanItem, parentId: String, token: String) async -> UploadOutcome {
        do {
            let fileData = try Data(contentsOf: item.fileURL)
            let mimeType = item.fileName.lowercased().hasSuffix(".csv") ? "text/csv" : "application/json"

            // Fast path: PATCH directly if manifest already has Drive fileId
            if let knownId = item.existingFileId, !knownId.isEmpty {
                do {
                    let patchedId = try await uploadWithRetry(
                        fileName: item.fileName,
                        parentId: parentId,
                        existingFileId: knownId,
                        data: fileData,
                        mimeType: mimeType,
                        token: token
                    )
                    return UploadOutcome(relativePath: item.relativePath, sha256: item.sha256, fileId: patchedId, isNew: false, errorMessage: nil)
                } catch DriveAPIError.notFound {
                    // File was deleted on Drive; fall through to lookup/create
                }
            }

            let remoteId = try await findFileId(name: item.fileName, parentId: parentId, token: token)
            let savedId = try await uploadWithRetry(
                fileName: item.fileName,
                parentId: parentId,
                existingFileId: remoteId,
                data: fileData,
                mimeType: mimeType,
                token: token
            )
            return UploadOutcome(
                relativePath: item.relativePath,
                sha256: item.sha256,
                fileId: savedId,
                isNew: remoteId == nil,
                errorMessage: nil
            )
        } catch {
            return UploadOutcome(
                relativePath: item.relativePath,
                sha256: item.sha256,
                fileId: item.existingFileId,
                isNew: false,
                errorMessage: error.localizedDescription
            )
        }
    }

    // MARK: - Local File Enumeration & Manifest (Symlink-Safe)
    private func enumerateLocalFiles(rootURL: URL) -> [(String, URL)] {
        let allowedRoots = ["shows", "state", "summary", "seat layout"]
        var results: [(String, URL)] = []
        let fm = FileManager.default
        let resolvedRoot = rootURL.resolvingSymlinksInPath()
        let basePrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"

        for folder in allowedRoots {
            let dirURL = resolvedRoot.appendingPathComponent(folder)
            guard fm.fileExists(atPath: dirURL.path),
                  let enumerator = fm.enumerator(at: dirURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
                continue
            }

            for case let fileURL as URL in enumerator {
                guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                      vals.isRegularFile == true else { continue }
                let ext = fileURL.pathExtension.lowercased()
                guard ext == "json" || ext == "csv" else { continue }

                let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
                guard resolvedFilePath.hasPrefix(basePrefix) else { continue }
                let relPath = String(resolvedFilePath.dropFirst(basePrefix.count))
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

    private func loadManifest(rootURL: URL) -> [String: ManifestRecord] {
        let url = manifestFileURL(rootURL: rootURL)
        guard let data = try? Data(contentsOf: url) else { return [:] }

        if let decoded = try? JSONDecoder().decode([String: ManifestRecord].self, from: data) {
            return decoded
        }

        // Auto-migrate legacy [String: String] manifest format
        if let legacy = try? JSONDecoder().decode([String: String].self, from: data) {
            var migrated: [String: ManifestRecord] = [:]
            migrated.reserveCapacity(legacy.count)
            for (k, v) in legacy {
                migrated[k] = ManifestRecord(sha256: v, fileId: nil)
            }
            return migrated
        }

        return [:]
    }

    private func saveManifest(_ manifest: [String: ManifestRecord], rootURL: URL) {
        let url = manifestFileURL(rootURL: rootURL)
        if let data = try? JSONEncoder().encode(manifest) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Google Drive REST API Helpers
    private enum DriveAPIError: LocalizedError {
        case authFailed(String)
        case notFound
        case rateLimited
        case httpError(Int, String)

        var errorDescription: String? {
            switch self {
            case .authFailed(let msg): return "Auth failed: \(msg)"
            case .notFound: return "Remote file not found (404)"
            case .rateLimited: return "Google Drive rate limit (429/403)"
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

    /// Bulk-fetches all folders accessible to the app in 1-2 paginated calls (parentId -> [folderName: folderId])
    private func fetchAllDriveFoldersByParent(token: String) async throws -> [String: [String: String]] {
        var lookup: [String: [String: String]] = [:]
        var pageToken: String? = nil

        repeat {
            var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items = [
                URLQueryItem(name: "q", value: "mimeType = 'application/vnd.google-apps.folder' and trashed = false"),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,parents)"),
                URLQueryItem(name: "pageSize", value: "1000")
            ]
            if let pt = pageToken {
                items.append(URLQueryItem(name: "pageToken", value: pt))
            }
            comps.queryItems = items

            var req = URLRequest(url: comps.url!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code == 403 {
                throw DriveAPIError.rateLimited
            }
            guard code == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let files = json["files"] as? [[String: Any]] else {
                break
            }

            for file in files {
                guard let id = file["id"] as? String,
                      let name = file["name"] as? String,
                      let parents = file["parents"] as? [String] else { continue }
                for parentId in parents {
                    lookup[parentId, default: [:]][name] = id
                }
            }

            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil

        return lookup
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

    nonisolated private func findFileId(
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
        if code == 429 || code == 403 {
            throw DriveAPIError.rateLimited
        }
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = json["files"] as? [[String: Any]] else {
            return nil
        }
        return files.first?["id"] as? String
    }

    nonisolated private func uploadWithRetry(
        fileName: String,
        parentId: String,
        existingFileId: String?,
        data: Data,
        mimeType: String,
        token: String
    ) async throws -> String {
        var attempt = 0
        while true {
            do {
                return try await uploadMultipart(
                    fileName: fileName,
                    parentId: parentId,
                    existingFileId: existingFileId,
                    data: fileData,
                    mimeType: mimeType,
                    token: token
                )
            } catch DriveAPIError.rateLimited {
                attempt += 1
                if attempt > 4 { throw DriveAPIError.rateLimited }
                let backoffNs = UInt64(pow(2.0, Double(attempt))) * 500_000_000
                try await Task.sleep(nanoseconds: backoffNs)
            }
        }
    }

    nonisolated private func uploadMultipart(
        fileName: String,
        parentId: String,
        existingFileId: String?,
        data: Data,
        mimeType: String,
        token: String
    ) async throws -> String {
        let isUpdate = existingFileId != nil
        let urlString = isUpdate
            ? "https://www.googleapis.com/upload/drive/v3/files/\(existingFileId!)?uploadType=multipart&fields=id"
            : "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id"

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

        if code == 404 && isUpdate {
            throw DriveAPIError.notFound
        }
        if code == 429 || code == 403 || code == 503 {
            throw DriveAPIError.rateLimited
        }
        guard (200...299).contains(code),
              let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let returnedId = json["id"] as? String else {
            let errBody = String(data: respData, encoding: .utf8) ?? ""
            throw DriveAPIError.httpError(code, errBody)
        }
        return returnedId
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