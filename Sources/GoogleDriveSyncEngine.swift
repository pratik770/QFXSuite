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
    @Published var lastBackupTimestamp: TimeInterval = 0
    @Published var logs: [String] = []

    private var syncTask: Task<Void, Never>?
    private let backupRootFolderName = "QFXSuite_Backup"
    private let maxConcurrentTransfers = 4
    private let maxConcurrentFolderCreates = 4

    // Keychain Keys
    private let kcService = "com.qfxsuite.gdrive"
    private let kcClientId = "client_id"
    private let kcClientSecret = "client_secret"
    private let kcRefreshToken = "refresh_token"

    struct ManifestRecord: Codable, Sendable {
        var sha256: String
        var fileId: String?
        var mtime: TimeInterval?
        var size: Int64?
        var remoteModifiedTime: String?
    }

    private struct LocalScanItem: Sendable {
        let relativePath: String
        let parentRelFolder: String
        let fileName: String
        let fileURL: URL
        let sha256: String
        let mtime: TimeInterval
        let size: Int64
        let existingFileId: String?
    }

    private struct RemoteDownloadItem: Sendable {
        let relativePath: String
        let fileName: String
        let fileId: String
        let remoteModifiedTime: String
        let md5Checksum: String
        let size: Int64
    }

    private struct UploadOutcome: Sendable {
        let relativePath: String
        let sha256: String
        let mtime: TimeInterval
        let size: Int64
        let fileId: String?
        let isNew: Bool
        let errorMessage: String?
    }

    private struct DownloadOutcome: Sendable {
        let relativePath: String
        let sha256: String
        let mtime: TimeInterval
        let size: Int64
        let fileId: String
        let remoteModifiedTime: String
        let errorMessage: String?
    }

    private struct FolderCreateOutcome: Sendable {
        let path: String
        let folderId: String?
        let errorMessage: String?
    }

    private init() {
        if let saved = UserDefaults.standard.string(forKey: "qfx_gdrive_last_summary"), !saved.isEmpty {
            lastSyncSummary = saved
            statusText = saved
        }
        lastBackupTimestamp = UserDefaults.standard.double(forKey: "qfx_last_backup_ts")
    }

    // MARK: - Dynamic Local Folder Resolution
    private func resolveLocalSuiteRoot() -> (url: URL, isSecurityScoped: Bool) {
        let fm = FileManager.default
        let expectedSubfolders = ["shows", "state", "summary", "seat layout"]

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

        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!.resolvingSymlinksInPath()
        let subSuite = docs.appendingPathComponent("QFXSuite", isDirectory: true)
        if expectedSubfolders.contains(where: { fm.fileExists(atPath: subSuite.appendingPathComponent($0).path) }) {
            return (subSuite, false)
        }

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
        try? FileManager.default.removeItem(at: folderCacheFileURL(rootURL: resolved.url))
        appendLog("🗑 Local sync manifest & folder cache reset.")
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

    // MARK: - Core Two-Way Incremental Pipeline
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
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)

            appendLog("📁 Source folder: \(rootURL.lastPathComponent)")
            appendLog("🔐 Refreshing Google OAuth2 access token...")
            let accessToken = try await fetchAccessToken()

            appendLog("⚡ Fast-scanning local files via mtime/size manifest...")
            var manifest = loadManifest(rootURL: rootURL)

            let cleanedManifest = manifest.filter { !$0.key.hasPrefix("private") }
            if cleanedManifest.count != manifest.count {
                manifest = cleanedManifest
                saveManifest(manifest, rootURL: rootURL)
                appendLog("🧹 Cleaned legacy path entries from local manifest.")
            }

            let localFiles = enumerateLocalFiles(rootURL: rootURL)

            let scanResult = await Task.detached(priority: .userInitiated) {
                var toUpload: [LocalScanItem] = []
                var unchanged = 0
                var updatedManifestEntries: [String: ManifestRecord] = [:]

                for (relPath, fileURL, mtime, size) in localFiles {
                    if let existing = manifest[relPath] {
                        if let cachedMtime = existing.mtime,
                           let cachedSize = existing.size,
                           abs(cachedMtime - mtime) < 0.001,
                           cachedSize == size {
                            unchanged += 1
                            continue
                        }
                    }

                    guard let hash = Self.sha256Hex(ofFileAt: fileURL) else { continue }

                    if let existing = manifest[relPath], existing.sha256 == hash {
                        var patched = existing
                        patched.mtime = mtime
                        patched.size = size
                        updatedManifestEntries[relPath] = patched
                        unchanged += 1
                        continue
                    }

                    let comps = relPath.split(separator: "/").map(String.init)
                    let fileName = comps.last ?? fileURL.lastPathComponent
                    let parentRelFolder = comps.dropLast().joined(separator: "/")

                    toUpload.append(LocalScanItem(
                        relativePath: relPath,
                        parentRelFolder: parentRelFolder,
                        fileName: fileName,
                        fileURL: fileURL,
                        sha256: hash,
                        mtime: mtime,
                        size: size,
                        existingFileId: manifest[relPath]?.fileId
                    ))
                }
                return (toUpload, unchanged, updatedManifestEntries)
            }.value

            let changedItems = scanResult.0
            let skippedCount = scanResult.1
            for (k, v) in scanResult.2 {
                manifest[k] = v
            }
            if !scanResult.2.isEmpty {
                saveManifest(manifest, rootURL: rootURL)
            }

            // Step 1: Load persisted folder cache + bulk-index Drive folder tree
            statusText = "Indexing Drive folders..."
            appendLog("📁 Indexing Google Drive folder hierarchy...")
            let backupRootId = try await findOrCreateRootFolder(name: backupRootFolderName, token: accessToken)
            var folderCache = loadFolderCache(rootURL: rootURL, backupRootId: backupRootId)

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
            saveFolderCache(folderCache, rootURL: rootURL)

            var idToPath: [String: String] = [:]
            for (path, id) in folderCache {
                idToPath[id] = path
            }
            appendLog("📂 Indexed \(folderCache.count) Drive folders (\(skippedCount) local files unchanged).")

            // Step 2: Create missing folders level-by-level with bounded parallelism
            var newCount = 0
            var updatedCount = 0
            var failedCount = 0

            if !changedItems.isEmpty {
                var allNeededFolders = Set<String>()
                for item in changedItems where !item.parentRelFolder.isEmpty {
                    let parts = item.parentRelFolder.split(separator: "/").map(String.init)
                    var running = ""
                    for part in parts {
                        running = running.isEmpty ? part : "\(running)/\(part)"
                        allNeededFolders.insert(running)
                    }
                }

                let missingFolders = allNeededFolders.filter { folderCache[$0] == nil }
                if !missingFolders.isEmpty {
                    let byDepth = Dictionary(grouping: missingFolders) { $0.split(separator: "/").count }
                    let depths = byDepth.keys.sorted()
                    var createdTotal = 0
                    let targetMissingCount = missingFolders.count
                    let folderStart = Date()

                    appendLog("🆕 Creating \(targetMissingCount) missing Drive folders (\(maxConcurrentFolderCreates)x parallel)...")

                    for depth in depths {
                        if Task.isCancelled { return }
                        let levelPaths = (byDepth[depth] ?? []).sorted()

                        await withTaskGroup(of: FolderCreateOutcome.self) { group in
                            var nextIdx = 0

                            func enqueueFolder() {
                                guard nextIdx < levelPaths.count, !Task.isCancelled else { return }
                                let path = levelPaths[nextIdx]
                                nextIdx += 1

                                let comps = path.split(separator: "/").map(String.init)
                                let name = comps.last ?? path
                                let parentPath = comps.dropLast().joined(separator: "/")
                                guard let parentId = folderCache[parentPath] else {
                                    group.addTask {
                                        FolderCreateOutcome(path: path, folderId: nil, errorMessage: "Missing parent \(parentPath)")
                                    }
                                    return
                                }

                                group.addTask { [weak self] in
                                    guard let self else {
                                        return FolderCreateOutcome(path: path, folderId: nil, errorMessage: "Deallocated")
                                    }
                                    do {
                                        let createdId = try await self.createFolderWithRetry(
                                            name: name,
                                            parentId: parentId,
                                            token: accessToken
                                        )
                                        return FolderCreateOutcome(path: path, folderId: createdId, errorMessage: nil)
                                    } catch {
                                        return FolderCreateOutcome(path: path, folderId: nil, errorMessage: error.localizedDescription)
                                    }
                                }
                            }

                            for _ in 0..<min(maxConcurrentFolderCreates, levelPaths.count) {
                                enqueueFolder()
                            }

                            for await outcome in group {
                                if Task.isCancelled { break }
                                createdTotal += 1
                                if let fid = outcome.folderId {
                                    folderCache[outcome.path] = fid
                                    idToPath[fid] = outcome.path
                                } else {
                                    failedCount += 1
                                    appendLog("❌ Folder failed (\(outcome.path)): \(outcome.errorMessage ?? "Unknown error")")
                                }

                                let elapsed = Date().timeIntervalSince(folderStart)
                                if createdTotal >= 3 && elapsed > 0.5 {
                                    let rate = Double(createdTotal) / elapsed
                                    let rem = max(0, targetMissingCount - createdTotal)
                                    let secs = Int((Double(rem) / rate).rounded())
                                    etaText = secs >= 60 ? "Folders ETA ~\(secs / 60)m \(secs % 60)s" : "Folders ETA ~\(secs)s"
                                }
                                statusText = "Folders (\(createdTotal)/\(targetMissingCount))"
                                enqueueFolder()
                            }
                        }
                        saveFolderCache(folderCache, rootURL: rootURL)
                    }
                    saveFolderCache(folderCache, rootURL: rootURL)
                }

                let totalToUpload = changedItems.count
                let startTime = Date()
                var completedCount = 0

                appendLog("⬆️ Uploading \(totalToUpload) local changes (\(maxConcurrentTransfers)x parallel)...")

                await withTaskGroup(of: UploadOutcome.self) { group in
                    var nextIdx = 0

                    func enqueueNext() {
                        guard nextIdx < totalToUpload, !Task.isCancelled else { return }
                        let item = changedItems[nextIdx]
                        nextIdx += 1
                        let parentId = folderCache[item.parentRelFolder] ?? backupRootId

                        group.addTask { [weak self] in
                            guard let self else {
                                return UploadOutcome(relativePath: item.relativePath, sha256: item.sha256, mtime: item.mtime, size: item.size, fileId: nil, isNew: false, errorMessage: "Deallocated")
                            }
                            return await self.processSingleUpload(item: item, parentId: parentId, token: accessToken)
                        }
                    }

                    for _ in 0..<min(maxConcurrentTransfers, totalToUpload) {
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
                            appendLog("❌ Upload failed (\(itemShortName(outcome.relativePath))): \(err)")
                        } else {
                            var rec = manifest[outcome.relativePath] ?? ManifestRecord(sha256: outcome.sha256)
                            rec.sha256 = outcome.sha256
                            rec.fileId = outcome.fileId
                            rec.mtime = outcome.mtime
                            rec.size = outcome.size
                            manifest[outcome.relativePath] = rec

                            if outcome.isNew {
                                newCount += 1
                                appendLog("⬆️ Uploaded: \(outcome.relativePath)")
                            } else {
                                updatedCount += 1
                                appendLog("🔄 Updated: \(outcome.relativePath)")
                            }
                        }

                        statusText = "Uploading (\(completedCount)/\(totalToUpload)): \(itemShortName(outcome.relativePath))"
                        if completedCount % 25 == 0 {
                            saveManifest(manifest, rootURL: rootURL)
                        }
                        enqueueNext()
                    }
                }
                saveManifest(manifest, rootURL: rootURL)
            }

            if Task.isCancelled { return }

            // Step 3: Pull new or updated files from Google Drive
            statusText = "Checking Drive for remote updates..."
            appendLog("⬇️ Checking Drive for remote files not yet on this iPhone...")
            let remoteDownloads = try await findRemoteFilesToPull(
                idToPath: idToPath,
                rootURL: rootURL,
                manifest: manifest,
                token: accessToken
            )

            var pulledCount = 0
            if !remoteDownloads.isEmpty {
                let totalPull = remoteDownloads.count
                var pulledDone = 0
                appendLog("📥 Downloading \(totalPull) new/updated file(s) from Drive...")

                await withTaskGroup(of: DownloadOutcome.self) { group in
                    var nextIdx = 0

                    func enqueuePull() {
                        guard nextIdx < totalPull, !Task.isCancelled else { return }
                        let item = remoteDownloads[nextIdx]
                        nextIdx += 1
                        group.addTask { [weak self] in
                            guard let self else {
                                return DownloadOutcome(relativePath: item.relativePath, sha256: "", mtime: 0, size: 0, fileId: item.fileId, remoteModifiedTime: item.remoteModifiedTime, errorMessage: "Deallocated")
                            }
                            return await self.processSingleDownload(item: item, rootURL: rootURL, token: accessToken)
                        }
                    }

                    for _ in 0..<min(maxConcurrentTransfers, totalPull) {
                        enqueuePull()
                    }

                    for await outcome in group {
                        if Task.isCancelled { break }
                        pulledDone += 1
                        if let err = outcome.errorMessage {
                            failedCount += 1
                            appendLog("❌ Download failed (\(itemShortName(outcome.relativePath))): \(err)")
                        } else {
                            pulledCount += 1
                            manifest[outcome.relativePath] = ManifestRecord(
                                sha256: outcome.sha256,
                                fileId: outcome.fileId,
                                mtime: outcome.mtime,
                                size: outcome.size,
                                remoteModifiedTime: outcome.remoteModifiedTime
                            )
                            appendLog("⬇️ Pulled: \(outcome.relativePath)")
                        }
                        statusText = "Downloading (\(pulledDone)/\(totalPull)): \(itemShortName(outcome.relativePath))"
                        if pulledDone % 25 == 0 {
                            saveManifest(manifest, rootURL: rootURL)
                        }
                        enqueuePull()
                    }
                }
                saveManifest(manifest, rootURL: rootURL)
            }

            if newCount > 0 || updatedCount > 0 || pulledCount > 0 {
                QFXStorage.shared.invalidateLocalIndex()
                await QFXStorage.shared.refreshCache(force: true)
            }

            let nowTs = Date().timeIntervalSince1970
            lastBackupTimestamp = nowTs
            UserDefaults.standard.set(nowTs, forKey: "qfx_last_backup_ts")

            let ts = Self.timestampString()
            let failSuffix = failedCount > 0 ? ", \(failedCount) failed" : ""
            let summary = "Synced (\(ts)): +\(newCount) up, \(updatedCount) upd, +\(pulledCount) down, \(skippedCount) skip\(failSuffix)"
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

    nonisolated private static func sha256Hex(ofFileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 64 * 1024
        while true {
            let data = handle.readData(ofLength: chunkSize)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Remote Pull Discovery
    private func findRemoteFilesToPull(
        idToPath: [String: String],
        rootURL: URL,
        manifest: [String: ManifestRecord],
        token: String
    ) async throws -> [RemoteDownloadItem] {
        let allowedRoots = ["shows", "state", "summary", "seat layout"]
        var toPull: [RemoteDownloadItem] = []
        var pageToken: String? = nil
        let fm = FileManager.default

        repeat {
            var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items = [
                URLQueryItem(name: "q", value: "mimeType != 'application/vnd.google-apps.folder' and trashed = false and (name contains '.json' or name contains '.csv')"),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,parents,modifiedTime,md5Checksum,size)"),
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
                      let parents = file["parents"] as? [String],
                      let parentId = parents.first,
                      let folderRelPath = idToPath[parentId] else { continue }

                let ext = (name as NSString).pathExtension.lowercased()
                guard ext == "json" || ext == "csv" else { continue }

                let relPath = folderRelPath.isEmpty ? name : "\(folderRelPath)/\(name)"
                guard allowedRoots.contains(where: { relPath.hasPrefix($0 + "/") }) else { continue }

                let remoteMod = (file["modifiedTime"] as? String) ?? ""
                let remoteMD5 = (file["md5Checksum"] as? String) ?? ""
                let remoteSize = Int64((file["size"] as? String) ?? "0") ?? 0
                let localURL = rootURL.appendingPathComponent(relPath)
                let localExists = fm.fileExists(atPath: localURL.path)

                if let existing = manifest[relPath], localExists {
                    if !remoteMod.isEmpty, existing.remoteModifiedTime == remoteMod {
                        continue
                    }
                    if let localSize = existing.size, localSize == remoteSize, existing.fileId == id, existing.remoteModifiedTime == nil {
                        continue
                    }
                }

                toPull.append(RemoteDownloadItem(
                    relativePath: relPath,
                    fileName: name,
                    fileId: id,
                    remoteModifiedTime: remoteMod,
                    md5Checksum: remoteMD5,
                    size: remoteSize
                ))
            }

            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil

        return toPull.sorted { $0.relativePath < $1.relativePath }
    }

    // MARK: - Single File Download Worker
    nonisolated private func processSingleDownload(item: RemoteDownloadItem, rootURL: URL, token: String) async -> DownloadOutcome {
        do {
            let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(item.fileId)?alt=media")!
            var req = URLRequest(url: url)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code == 403 {
                throw DriveAPIError.rateLimited
            }
            guard (200...299).contains(code), !data.isEmpty else {
                throw DriveAPIError.httpError(code, "Download empty or failed")
            }

            let destURL = rootURL.appendingPathComponent(item.relativePath)
            try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destURL, options: .atomic)

            let hash = Self.sha256Hex(ofFileAt: destURL) ?? ""
            let vals = try? destURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
            let size = Int64(vals?.fileSize ?? data.count)

            return DownloadOutcome(
                relativePath: item.relativePath,
                sha256: hash,
                mtime: mtime,
                size: size,
                fileId: item.fileId,
                remoteModifiedTime: item.remoteModifiedTime,
                errorMessage: nil
            )
        } catch {
            return DownloadOutcome(
                relativePath: item.relativePath,
                sha256: "",
                mtime: 0,
                size: 0,
                fileId: item.fileId,
                remoteModifiedTime: item.remoteModifiedTime,
                errorMessage: error.localizedDescription
            )
        }
    }

    // MARK: - Single File Upload / Patch Worker
    nonisolated private func processSingleUpload(item: LocalScanItem, parentId: String, token: String) async -> UploadOutcome {
        do {
            let fileData = try Data(contentsOf: item.fileURL)
            let mimeType = item.fileName.lowercased().hasSuffix(".csv") ? "text/csv" : "application/json"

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
                    return UploadOutcome(relativePath: item.relativePath, sha256: item.sha256, mtime: item.mtime, size: item.size, fileId: patchedId, isNew: false, errorMessage: nil)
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
                mtime: item.mtime,
                size: item.size,
                fileId: savedId,
                isNew: remoteId == nil,
                errorMessage: nil
            )
        } catch {
            return UploadOutcome(
                relativePath: item.relativePath,
                sha256: item.sha256,
                mtime: item.mtime,
                size: item.size,
                fileId: item.existingFileId,
                isNew: false,
                errorMessage: error.localizedDescription
            )
        }
    }

    // MARK: - Local File Enumeration & Manifest
    private func enumerateLocalFiles(rootURL: URL) -> [(String, URL, TimeInterval, Int64)] {
        let allowedRoots = ["shows", "state", "summary", "seat layout"]
        var results: [(String, URL, TimeInterval, Int64)] = []
        let fm = FileManager.default
        let resolvedRoot = rootURL.resolvingSymlinksInPath()
        let basePrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"

        for folder in allowedRoots {
            let dirURL = resolvedRoot.appendingPathComponent(folder)
            guard fm.fileExists(atPath: dirURL.path),
                  let enumerator = fm.enumerator(
                    at: dirURL,
                    includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for case let fileURL as URL in enumerator {
                guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                      vals.isRegularFile == true else { continue }
                let ext = fileURL.pathExtension.lowercased()
                guard ext == "json" || ext == "csv" else { continue }

                let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
                guard resolvedFilePath.hasPrefix(basePrefix) else { continue }
                let relPath = String(resolvedFilePath.dropFirst(basePrefix.count))
                let mtime = vals.contentModificationDate?.timeIntervalSince1970 ?? 0
                let size = Int64(vals.fileSize ?? 0)
                results.append((relPath, fileURL, mtime, size))
            }
        }
        return results.sorted { $0.0 < $1.0 }
    }

    private func manifestFileURL(rootURL: URL) -> URL {
        rootURL.appendingPathComponent(".gdrive_sync_manifest.json")
    }

    private func folderCacheFileURL(rootURL: URL) -> URL {
        rootURL.appendingPathComponent(".gdrive_folder_cache.json")
    }

    private func loadFolderCache(rootURL: URL, backupRootId: String) -> [String: String] {
        var cache: [String: String] = ["": backupRootId]
        let url = folderCacheFileURL(rootURL: rootURL)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            for (k, v) in decoded where !v.isEmpty {
                cache[k] = v
            }
        }
        cache[""] = backupRootId
        return cache
    }

    private func saveFolderCache(_ cache: [String: String], rootURL: URL) {
        let url = folderCacheFileURL(rootURL: rootURL)
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadManifest(rootURL: URL) -> [String: ManifestRecord] {
        let url = manifestFileURL(rootURL: rootURL)
        guard let data = try? Data(contentsOf: url) else { return [:] }

        if let decoded = try? JSONDecoder().decode([String: ManifestRecord].self, from: data) {
            return decoded
        }

        if let legacy = try? JSONDecoder().decode([String: String].self, from: data) {
            var migrated: [String: ManifestRecord] = [:]
            migrated.reserveCapacity(legacy.count)
            for (k, v) in legacy {
                migrated[k] = ManifestRecord(sha256: v, fileId: nil, mtime: nil, size: nil, remoteModifiedTime: nil)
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

    private func findOrCreateRootFolder(name: String, token: String) async throws -> String {
        if let existingId = try await findFileId(
            name: name,
            parentId: "root",
            mimeFilter: "application/vnd.google-apps.folder",
            token: token
        ) {
            return existingId
        }
        return try await createFolderWithRetry(name: name, parentId: "root", token: token)
    }

    nonisolated private func createFolderWithRetry(name: String, parentId: String, token: String) async throws -> String {
        var attempt = 0
        while true {
            do {
                return try await createFolderDirectly(name: name, parentId: parentId, token: token)
            } catch DriveAPIError.rateLimited {
                attempt += 1
                if attempt > 5 { throw DriveAPIError.rateLimited }
                let backoffNs = UInt64(pow(2.0, Double(attempt))) * 400_000_000
                try await Task.sleep(nanoseconds: backoffNs)
            }
        }
    }

    nonisolated private func createFolderDirectly(name: String, parentId: String, token: String) async throws -> String {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files?fields=id")!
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
        if code == 429 || code == 403 || code == 503 {
            throw DriveAPIError.rateLimited
        }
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
                    data: data,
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