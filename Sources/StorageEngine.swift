import SwiftUI
import ZIPFoundation

@MainActor
final class QFXStorage: ObservableObject {
    static let shared = QFXStorage()

    @Published private(set) var cachedShowsList: [ShowRecord] = []
    @Published private(set) var availableDates: Set<String> = []
    private var isCacheLoaded = false

    // Persistent Local Index Cache (.qfx_shows_index.json)
    // Maps state/CSV filenames to their file mtime + size + parsed records so startup & reload
    // skip re-decoding unchanged historical files and avoid enumerating 2,500+ seat layout JSONs.
    private struct IndexedSourceFile: Codable {
        let mtime: TimeInterval
        let size: Int64
        let records: [ShowRecord]
    }

    private struct LocalShowIndex: Codable {
        var version: Int = 1
        var sources: [String: IndexedSourceFile] = [:]
        var layoutIDsByDate: [String: [String]] = [:]
    }

    var rootDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var indexFileURL: URL {
        rootDir.appendingPathComponent(".qfx_shows_index.json")
    }

    func ensureBaseFoldersExist() {
        let fm = FileManager.default
        for sub in QFXConfig.exportSubdirs.values {
            try? fm.createDirectory(at: rootDir.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
        let marker = rootDir.appendingPathComponent("QFXSuite_Ready.txt")
        if !fm.fileExists(atPath: marker.path) {
            try? "Place state/, seat layout/, and shows/ folders here.".data(using: .utf8)?.write(to: marker)
        }
    }

    func exportURL(category: String, filename: String) -> URL {
        let sub = QFXConfig.exportSubdirs[category] ?? category
        let dir = rootDir.appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(filename)
    }

    func seatLayoutURL(for show: ShowRecord) -> URL {
        let dateSeg = QFXHelpers.sanitizeSegment(show.date, fallback: "Unknown_Date")
        let citySeg = QFXHelpers.sanitizeSegment(show.city, fallback: "Unknown_City")
        let cinemaSeg = QFXHelpers.sanitizeSegment(show.cinema, fallback: "Unknown_Cinema")
        let hallSeg = QFXHelpers.sanitizeSegment(show.hall, fallback: "Unknown_Hall")
        let timeSeg = QFXHelpers.sanitizeSegment(show.show_time, fallback: "Unknown_Time", isTime: true)
        let movieSeg = QFXHelpers.sanitizeSegment(show.movie, fallback: "Unknown_Movie")

        let dir = rootDir
            .appendingPathComponent("seat layout", isDirectory: true)
            .appendingPathComponent(dateSeg, isDirectory: true)
            .appendingPathComponent(citySeg, isDirectory: true)
            .appendingPathComponent(cinemaSeg, isDirectory: true)
            .appendingPathComponent(hallSeg, isDirectory: true)

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(timeSeg)(\(show.ss_id))_\(movieSeg).json")
    }

    func atomicWriteJSON<T: Encodable>(_ payload: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try data.write(to: url, options: .atomic)
    }

    func atomicWriteText(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.data(using: .utf8)?.write(to: url, options: .atomic)
    }

    func invalidateLocalIndex() {
        try? FileManager.default.removeItem(at: indexFileURL)
        isCacheLoaded = false
    }

    func indexSeatLayoutIDs(for dateStr: String) -> [String: URL] {
        var found: [String: URL] = [:]
        let dateDir = rootDir
            .appendingPathComponent("seat layout", isDirectory: true)
            .appendingPathComponent(QFXHelpers.sanitizeSegment(dateStr, fallback: "Unknown_Date"), isDirectory: true)

        guard let items = FileManager.default.enumerator(at: dateDir, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] else {
            return found
        }
        let regex = try? NSRegularExpression(pattern: #"\(([^()]+)\)_"#)
        for fileURL in items where fileURL.pathExtension.lowercased() == "json" {
            let name = fileURL.lastPathComponent
            let nsName = name as NSString
            if let match = regex?.firstMatch(in: name, range: NSRange(location: 0, length: nsName.length)),
               let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 40 {
                let ssid = nsName.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                found[ssid] = fileURL
            }
        }
        return found
    }

    func loadDailyState(date: String) -> [String: ShowRecord] {
        let candidates = [
            exportURL(category: "state", filename: "qfxb_state_\(date).json"),
            rootDir.appendingPathComponent("qfxb_state_\(date).json")
        ]
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([String: ShowRecord].self, from: data) {
                return decoded
            }
        }
        return [:]
    }

    /// Fast incremental cache refresh powered by `.qfx_shows_index.json`
    func refreshCache(force: Bool = false) async {
        if isCacheLoaded && !force { return }
        let root = self.rootDir
        let idxURL = self.indexFileURL
        let todayStr = QFXHelpers.todayString()

        let loaded: [ShowRecord] = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var diskIndex: LocalShowIndex = {
                if let data = try? Data(contentsOf: idxURL),
                   let decoded = try? JSONDecoder().decode(LocalShowIndex.self, from: data),
                   decoded.version == 1 {
                    return decoded
                }
                return LocalShowIndex()
            }()

            var indexDirty = false
            var activeSourceKeys = Set<String>()
            var records: [String: ShowRecord] = [:]

            func fileFingerprint(_ url: URL) -> (mtime: TimeInterval, size: Int64)? {
                guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mdate = vals.contentModificationDate else { return nil }
                return (mdate.timeIntervalSince1970, Int64(vals.fileSize ?? 0))
            }

            // 1. Parse state JSONs incrementally (only re-decode files whose mtime/size changed)
            let stateDirs = [
                root.appendingPathComponent("state", isDirectory: true),
                root
            ]
            for dir in stateDirs {
                guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                    where file.lastPathComponent.hasPrefix("qfxb_state_") && file.pathExtension.lowercased() == "json" {

                    let srcKey = "state:\(file.lastPathComponent)"
                    activeSourceKeys.insert(srcKey)
                    guard let fp = fileFingerprint(file) else { continue }

                    let fileRecords: [ShowRecord]
                    if let cached = diskIndex.sources[srcKey],
                       abs(cached.mtime - fp.mtime) < 0.001,
                       cached.size == fp.size {
                        fileRecords = cached.records
                    } else if let data = try? Data(contentsOf: file),
                              let dict = try? JSONDecoder().decode([String: ShowRecord].self, from: data) {
                        let fallbackDate = String(file.lastPathComponent.dropFirst(11).prefix(10))
                        var parsedList: [ShowRecord] = []
                        parsedList.reserveCapacity(dict.count)
                        for (sidKey, var item) in dict {
                            if item.date.isEmpty { item.date = fallbackDate }
                            if item.ss_id.isEmpty { item.ss_id = sidKey }
                            if item.channel_counts.isEmpty && !item.channel_breakdown.isEmpty {
                                item.channel_counts = QFXHelpers.parseChannelBreakdownString(item.channel_breakdown)
                            }
                            if item.occupancy_pct == 0 && item.capacity > 0 {
                                item.occupancy_pct = (Double(item.sold) / Double(item.capacity) * 1000).rounded() / 10
                            }
                            parsedList.append(item)
                        }
                        fileRecords = parsedList
                        diskIndex.sources[srcKey] = IndexedSourceFile(mtime: fp.mtime, size: fp.size, records: parsedList)
                        indexDirty = true
                    } else {
                        continue
                    }

                    for item in fileRecords {
                        records["\(item.date)_\(item.ss_id)"] = item
                    }
                }
            }

            // 2. Parse shows CSV fallbacks incrementally
            let csvDirs = [
                root.appendingPathComponent("shows", isDirectory: true),
                root
            ]
            for dir in csvDirs {
                guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                    where file.lastPathComponent.hasPrefix("qfxb_shows_") && file.pathExtension.lowercased() == "csv" {

                    let srcKey = "csv:\(file.lastPathComponent)"
                    activeSourceKeys.insert(srcKey)
                    guard let fp = fileFingerprint(file) else { continue }

                    let csvRows: [ShowRecord]
                    if let cached = diskIndex.sources[srcKey],
                       abs(cached.mtime - fp.mtime) < 0.001,
                       cached.size == fp.size {
                        csvRows = cached.records
                    } else if let content = try? String(contentsOf: file, encoding: .utf8) {
                        let fallbackDate = String(file.lastPathComponent.dropFirst(11).prefix(10))
                        csvRows = Self.parseShowsCSV(content, fallbackDate: fallbackDate)
                        diskIndex.sources[srcKey] = IndexedSourceFile(mtime: fp.mtime, size: fp.size, records: csvRows)
                        indexDirty = true
                    } else {
                        continue
                    }

                    for row in csvRows {
                        let key = "\(row.date)_\(row.ss_id)"
                        if records[key] == nil {
                            records[key] = row
                        }
                    }
                }
            }

            // Prune deleted state/CSV entries from index
            let staleKeys = diskIndex.sources.keys.filter { !activeSourceKeys.contains($0) }
            if !staleKeys.isEmpty {
                for k in staleKeys { diskIndex.sources.removeValue(forKey: k) }
                indexDirty = true
            }

            // 3. Index seat layout snapshot IDs by date without re-walking older completed dates
            let layoutRoot = root.appendingPathComponent("seat layout", isDirectory: true)
            var layoutIDsByDate: [String: Set<String>] = [:]
            if let dateDirs = try? fm.contentsOfDirectory(at: layoutRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
                let regex = try? NSRegularExpression(pattern: #"\(([^()]+)\)_"#)
                let presentDates = Set(dateDirs.map(\.lastPathComponent))

                for dURL in dateDirs where dURL.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                    let dStr = dURL.lastPathComponent
                    let isRecentOrToday = (dStr >= todayStr)
                    if !isRecentOrToday, let cachedIDs = diskIndex.layoutIDsByDate[dStr], !cachedIDs.isEmpty {
                        layoutIDsByDate[dStr] = Set(cachedIDs)
                        continue
                    }

                    var idSet = Set<String>()
                    if let allItems = fm.enumerator(at: dURL, includingPropertiesForKeys: nil)?.allObjects as? [URL] {
                        for fURL in allItems where fURL.pathExtension.lowercased() == "json" {
                            let name = fURL.lastPathComponent
                            let nsName = name as NSString
                            if let m = regex?.firstMatch(in: name, range: NSRange(location: 0, length: nsName.length)) {
                                idSet.insert(nsName.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces))
                            }
                        }
                    }
                    layoutIDsByDate[dStr] = idSet
                    let sortedArr = Array(idSet).sorted()
                    if diskIndex.layoutIDsByDate[dStr] != sortedArr {
                        diskIndex.layoutIDsByDate[dStr] = sortedArr
                        indexDirty = true
                    }
                }

                for cachedDate in diskIndex.layoutIDsByDate.keys where !presentDates.contains(cachedDate) {
                    diskIndex.layoutIDsByDate.removeValue(forKey: cachedDate)
                    indexDirty = true
                }
            }

            for (key, var item) in records {
                if layoutIDsByDate[item.date]?.contains(item.ss_id) == true {
                    item.has_seat_snapshot = true
                    records[key] = item
                }
            }

            if indexDirty {
                if let encoded = try? JSONEncoder().encode(diskIndex) {
                    try? encoded.write(to: idxURL, options: .atomic)
                }
            }

            return Array(records.values)
        }.value

        var dates = Set(loaded.map(\.date))
        let layoutRoot = rootDir.appendingPathComponent("seat layout", isDirectory: true)
        if let dirs = try? FileManager.default.contentsOfDirectory(atPath: layoutRoot.path) {
            for d in dirs where d.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                dates.insert(d)
            }
        }

        cachedShowsList = loaded
        availableDates = dates
        isCacheLoaded = true
    }

    nonisolated private static func parseShowsCSV(_ csvText: String, fallbackDate: String) -> [ShowRecord] {
        let lines = csvText.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count > 1 else { return [] }
        let headers = parseCSVLine(lines[0])
        let colMap = Dictionary(uniqueKeysWithValues: headers.enumerated().map { ($0.element.trimmingCharacters(in: .whitespaces), $0.offset) })

        func val(_ cols: [String], _ name: String, _ def: String = "") -> String {
            guard let idx = colMap[name], idx < cols.count else { return def }
            return cols[idx].trimmingCharacters(in: .whitespaces)
        }

        var out: [ShowRecord] = []
        for line in lines.dropFirst() {
            let cols = parseCSVLine(line)
            let d = val(cols, "date", fallbackDate)
            let sid = val(cols, "ss_id")
            if sid.isEmpty { continue }
            let cap = Int(Double(val(cols, "capacity", "0")) ?? 0)
            let sold = Int(Double(val(cols, "sold", "0")) ?? 0)
            let bo = Int(Double(val(cols, "boxoffice_sold", "0")) ?? 0)
            let onl = Int(Double(val(cols, "online_sold", "0")) ?? 0)
            let gross = Double(val(cols, "gross_npr", "0")) ?? 0
            let net = Double(val(cols, "net_npr", "0")) ?? 0
            let occ = cap > 0 ? (Double(sold) / Double(cap) * 1000).rounded() / 10 : (Double(val(cols, "occupancy_pct", "0")) ?? 0)
            let chBd = val(cols, "channel_breakdown")
            let chCounts = QFXHelpers.parseChannelBreakdownString(chBd)

            out.append(ShowRecord(
                date: d.isEmpty ? fallbackDate : d,
                ss_id: sid,
                is_new: ["true", "1", "yes"].contains(val(cols, "is_new").lowercased()),
                city: val(cols, "city", "Unknown"),
                cinema: val(cols, "cinema", "Unknown"),
                hall: val(cols, "hall"),
                movie: val(cols, "movie", "Unknown"),
                format: val(cols, "format"),
                show_time: val(cols, "show_time"),
                capacity: cap,
                sold: sold,
                boxoffice_sold: bo,
                online_sold: onl,
                other_sold: max(0, sold - bo - onl),
                boxoffice_gross: 0,
                online_gross: 0,
                channel_counts: chCounts,
                channel_gross: [:],
                channel_breakdown: chBd.isEmpty ? QFXHelpers.formatChannelBreakdown(chCounts) : chBd,
                has_seat_snapshot: false,
                snapshot_saved_at: "",
                ticket_prices: val(cols, "ticket_prices"),
                gross_npr: gross,
                net_npr: net,
                occupancy_pct: occ,
                discovery_url: ""
            ))
        }
        return out
    }

    nonisolated private static func parseCSVLine(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                if inQuotes && i + 1 < chars.count && chars[i + 1] == "\"" {
                    current.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if c == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(c)
            }
            i += 1
        }
        result.append(current)
        return result
    }

    func loadSeatSnapshot(for show: ShowRecord) -> SeatLayoutFile? {
        let direct = seatLayoutURL(for: show)
        if let data = try? Data(contentsOf: direct),
           let parsed = try? JSONDecoder().decode(SeatLayoutFile.self, from: data) {
            return parsed
        }
        let indexed = indexSeatLayoutIDs(for: show.date)
        if let fallbackURL = indexed[show.ss_id],
           let data = try? Data(contentsOf: fallbackURL),
           let parsed = try? JSONDecoder().decode(SeatLayoutFile.self, from: data) {
            return parsed
        }
        return nil
    }

    func importFromURL(_ urlString: String) async -> String {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return "Invalid URL."
        }
        do {
            let (tempFileURL, response) = try await URLSession.shared.download(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "Server returned HTTP \(http.statusCode)"
            }
            let zipDest = FileManager.default.temporaryDirectory.appendingPathComponent("qfx_dl_\(UUID().uuidString).zip")
            try? FileManager.default.removeItem(at: zipDest)
            try FileManager.default.moveItem(at: tempFileURL, to: zipDest)
            defer { try? FileManager.default.removeItem(at: zipDest) }
            return await importPickedURLs([zipDest])
        } catch {
            return "Download failed: \(error.localizedDescription)"
        }
    }

    func importPickedURLs(_ urls: [URL]) async -> String {
        let root = self.rootDir
        let summary: String = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var copiedFiles = 0
            let validSubdirs = Set(QFXConfig.exportSubdirs.values)

            for pickedURL in urls {
                let accessed = pickedURL.startAccessingSecurityScopedResource()
                defer { if accessed { pickedURL.stopAccessingSecurityScopedResource() } }

                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: pickedURL.path, isDirectory: &isDirectory) else { continue }

                if isDirectory.boolValue {
                    copiedFiles += Self.importFolderContents(from: pickedURL, intoRoot: root, validSubdirs: validSubdirs, fm: fm)
                } else if pickedURL.pathExtension.lowercased() == "zip" {
                    let tempDir = fm.temporaryDirectory.appendingPathComponent("qfx_unzip_\(UUID().uuidString)", isDirectory: true)
                    defer { try? fm.removeItem(at: tempDir) }
                    do {
                        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                        try fm.unzipItem(at: pickedURL, to: tempDir)
                        copiedFiles += Self.importFolderContents(from: tempDir, intoRoot: root, validSubdirs: validSubdirs, fm: fm)
                    } catch {
                        continue
                    }
                } else {
                    copiedFiles += Self.routeSingleFile(pickedURL, intoRoot: root, fm: fm)
                }
            }

            if copiedFiles > 0 {
                return "Imported \(copiedFiles) QFXSuite file(s)!"
            } else {
                return "No matching QFXSuite files found in selection."
            }
        }.value

        invalidateLocalIndex()
        await refreshCache(force: true)
        return summary
    }

    nonisolated private static func importFolderContents(from folderURL: URL, intoRoot root: URL, validSubdirs: Set<String>, fm: FileManager) -> Int {
        var count = 0
        let folderName = folderURL.lastPathComponent
        if validSubdirs.contains(folderName) {
            let destDir = root.appendingPathComponent(folderName, isDirectory: true)
            return Self.mergeDirectory(from: folderURL, to: destDir, fm: fm)
        }
        guard let topItems = try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return 0
        }
        for item in topItems {
            let name = item.lastPathComponent
            if name.hasPrefix(".") || name == "__MACOSX" { continue }
            let subIsDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if subIsDir {
                if validSubdirs.contains(name) {
                    let destDir = root.appendingPathComponent(name, isDirectory: true)
                    count += Self.mergeDirectory(from: item, to: destDir, fm: fm)
                } else {
                    count += Self.importFolderContents(from: item, intoRoot: root, validSubdirs: validSubdirs, fm: fm)
                }
            } else {
                count += Self.routeSingleFile(item, intoRoot: root, fm: fm)
            }
        }
        return count
    }

    nonisolated private static func routeSingleFile(_ fileURL: URL, intoRoot root: URL, fm: FileManager) -> Int {
        let name = fileURL.lastPathComponent
        let ext = fileURL.pathExtension.lowercased()
        var destDir: URL? = nil

        if name.hasPrefix("qfxb_state_") && ext == "json" {
            destDir = root.appendingPathComponent("state", isDirectory: true)
        } else if name.hasPrefix("qfxb_shows_") && ext == "csv" {
            destDir = root.appendingPathComponent("shows", isDirectory: true)
        } else if name.hasPrefix("qfxb_summary_") && ext == "csv" {
            destDir = root.appendingPathComponent("summary", isDirectory: true)
        } else if name.hasPrefix("qfxb_movies_") && ext == "csv" {
            destDir = root.appendingPathComponent("movies", isDirectory: true)
        } else if name.hasPrefix("qfxb_city_movie_cinema_") && ext == "csv" {
            destDir = root.appendingPathComponent("city_movie_cinema", isDirectory: true)
        } else if name.hasPrefix("qfxb_links_") && ext == "txt" {
            destDir = root.appendingPathComponent("links", isDirectory: true)
        } else if ext == "json", name.range(of: #"\(\d+\)_"#, options: .regularExpression) != nil,
                  let data = try? Data(contentsOf: fileURL),
                  let parsed = try? JSONDecoder().decode(SeatLayoutFile.self, from: data) {
            destDir = root
                .appendingPathComponent("seat layout", isDirectory: true)
                .appendingPathComponent(QFXHelpers.sanitizeSegment(parsed.date, fallback: "Unknown_Date"), isDirectory: true)
                .appendingPathComponent(QFXHelpers.sanitizeSegment(parsed.city, fallback: "Unknown_City"), isDirectory: true)
                .appendingPathComponent(QFXHelpers.sanitizeSegment(parsed.cinema, fallback: "Unknown_Cinema"), isDirectory: true)
                .appendingPathComponent(QFXHelpers.sanitizeSegment(parsed.hall, fallback: "Unknown_Hall"), isDirectory: true)
        }

        guard let targetFolder = destDir else { return 0 }
        try? fm.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        let targetFile = targetFolder.appendingPathComponent(name)
        try? fm.removeItem(at: targetFile)
        return (try? fm.copyItem(at: fileURL, to: targetFile)) != nil ? 1 : 0
    }

    nonisolated private static func mergeDirectory(from srcDir: URL, to dstDir: URL, fm: FileManager) -> Int {
        var count = 0
        try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        guard let allItems = fm.enumerator(at: srcDir, includingPropertiesForKeys: [.isDirectoryKey])?.allObjects as? [URL] else { return 0 }
        let basePath = srcDir.standardizedFileURL.path
        for itemURL in allItems {
            let itemPath = itemURL.standardizedFileURL.path
            guard itemPath.hasPrefix(basePath) else { continue }
            let relPath = String(itemPath.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !relPath.isEmpty else { continue }
            let targetURL = dstDir.appendingPathComponent(relPath)
            let isDir = (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try? fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
            } else {
                try? fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: targetURL)
                if (try? fm.copyItem(at: itemURL, to: targetURL)) != nil {
                    count += 1
                }
            }
        }
        return count
    }
}
