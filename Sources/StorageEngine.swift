import Foundation
import Compression

@MainActor
final class QFXStorage: ObservableObject {
    static let shared = QFXStorage()

    @Published var cachedShowsList: [ShowRecord] = []
    @Published var availableDates: Set<String> = []

    private var cachedIndexMap: [String: ShowRecord]? = nil
    private var lastIndexLoadTime: Date? = nil

    private init() {}

    var suiteRootURL: URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!.resolvingSymlinksInPath()
        let subSuite = docs.appendingPathComponent("QFXSuite", isDirectory: true)
        let subdirs = Array(QFXConfig.exportSubdirs.values)

        if subdirs.contains(where: { fm.fileExists(atPath: subSuite.appendingPathComponent($0).path) }) {
            return subSuite
        }
        if subdirs.contains(where: { fm.fileExists(atPath: docs.appendingPathComponent($0).path) }) {
            return docs
        }
        return subSuite
    }

    func ensureBaseFoldersExist() {
        let fm = FileManager.default
        let root = suiteRootURL
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for folder in QFXConfig.exportSubdirs.values {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    func exportURL(category: String, filename: String) -> URL {
        let folderName = QFXConfig.exportSubdirs[category] ?? category
        let dir = suiteRootURL.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(filename)
    }

    func seatLayoutURL(for show: ShowRecord) -> URL {
        let baseDir = suiteRootURL.appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)
        let dateSeg = QFXHelpers.sanitizeSegment(show.date, fallback: QFXHelpers.todayString())
        let citySeg = QFXHelpers.sanitizeSegment(show.city, fallback: "Unknown")
        let cinemaSeg = QFXHelpers.sanitizeSegment(show.cinema, fallback: "Unknown")
        let hallSeg = QFXHelpers.sanitizeSegment(show.hall, fallback: "Hall")
        let timeSeg = QFXHelpers.sanitizeSegment(show.show_time, fallback: "00-00", isTime: true)
        let movieSeg = QFXHelpers.sanitizeSegment(show.movie, fallback: "Movie")

        let dir = baseDir
            .appendingPathComponent(dateSeg, isDirectory: true)
            .appendingPathComponent(citySeg, isDirectory: true)
            .appendingPathComponent(cinemaSeg, isDirectory: true)
            .appendingPathComponent(hallSeg, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(timeSeg)(\(show.ss_id))_\(movieSeg).json")
    }

    func atomicWriteJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func atomicWriteText(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    func invalidateLocalIndex() {
        cachedIndexMap = nil
        lastIndexLoadTime = nil
    }

    func loadDailyState(date: String) -> [String: ShowRecord] {
        let stateURL = exportURL(category: "state", filename: "qfxb_state_\(date).json")
        guard let data = try? Data(contentsOf: stateURL),
              let dict = try? JSONDecoder().decode([String: ShowRecord].self, from: data) else {
            return [:]
        }
        return dict
    }

    func indexSeatLayoutIDs(for date: String) -> [String: URL] {
        let baseDir = suiteRootURL
            .appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)
            .appendingPathComponent(QFXHelpers.sanitizeSegment(date, fallback: date), isDirectory: true)

        var map: [String: URL] = [:]
        let fm = FileManager.default
        guard fm.fileExists(atPath: baseDir.path),
              let enumerator = fm.enumerator(at: baseDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return map
        }

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "json" else { continue }
            let name = fileURL.deletingPathExtension().lastPathComponent
            if let openParen = name.firstIndex(of: "("),
               let closeParen = name[openParen...].firstIndex(of: ")") {
                let sid = String(name[name.index(after: openParen)..<closeParen]).trimmingCharacters(in: .whitespaces)
                if !sid.isEmpty {
                    map[sid] = fileURL
                }
            }
        }
        return map
    }

    /// Indexes all cached seat layout JSON files across all dates by `ss_id`
    func allCachedSeatLayoutIDs() -> [String: URL] {
        let baseDir = suiteRootURL
            .appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)

        var map: [String: URL] = [:]
        let fm = FileManager.default
        guard fm.fileExists(atPath: baseDir.path),
              let enumerator = fm.enumerator(at: baseDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return map
        }

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "json" else { continue }
            let name = fileURL.deletingPathExtension().lastPathComponent
            if let openParen = name.firstIndex(of: "("),
               let closeParen = name[openParen...].firstIndex(of: ")") {
                let sid = String(name[name.index(after: openParen)..<closeParen]).trimmingCharacters(in: .whitespaces)
                if !sid.isEmpty {
                    map[sid] = fileURL
                }
            }
        }
        return map
    }

    func loadSeatLayoutSnapshot(for show: ShowRecord) -> SeatLayoutFile? {
        let directURL = seatLayoutURL(for: show)
        if let data = try? Data(contentsOf: directURL),
           let decoded = try? JSONDecoder().decode(SeatLayoutFile.self, from: data),
           !decoded.seat_snapshot.isEmpty {
            return decoded
        }

        let indexed = indexSeatLayoutIDs(for: show.date)
        if let fallbackURL = indexed[show.ss_id],
           let data = try? Data(contentsOf: fallbackURL),
           let decoded = try? JSONDecoder().decode(SeatLayoutFile.self, from: data),
           !decoded.seat_snapshot.isEmpty {
            return decoded
        }
        return nil
    }

    // MARK: - Persist Single Show Live Seat Refresh (Snapshot JSON + Daily State + Daily CSVs + Cache)
    func persistLiveSeatRefresh(show: ShowRecord, snapshot: [SeatItem]) async -> ShowRecord {
        var updated = show
        updated.transient_snapshot = snapshot
        updated.has_seat_snapshot = true
        if updated.snapshot_saved_at.isEmpty {
            updated.snapshot_saved_at = ISO8601DateFormatter().string(from: Date())
        }

        let targetDate = updated.date.isEmpty ? QFXHelpers.todayString() : updated.date
        updated.date = targetDate

        // 1. Write / overwrite seat layout/<date>/<city>/<cinema>/<hall>/<time>(<ss_id>)_<movie>.json
        let existingPaths = indexSeatLayoutIDs(for: targetDate)
        let targetFile = seatLayoutURL(for: updated)
        if let oldPath = existingPaths[updated.ss_id], oldPath.path != targetFile.path {
            try? FileManager.default.removeItem(at: oldPath)
        }

        let layoutPayload = SeatLayoutFile(
            ss_id: updated.ss_id,
            cinema_id: updated.cinema_id,
            screen_id: updated.screen_id,
            date: updated.date,
            city: updated.city,
            cinema: updated.cinema,
            hall: updated.hall,
            movie: updated.movie,
            format: updated.format,
            show_time: updated.show_time,
            capacity: updated.capacity,
            sold: updated.sold,
            boxoffice_sold: updated.boxoffice_sold,
            online_sold: updated.online_sold,
            gross_npr: updated.gross_npr,
            net_npr: updated.net_npr,
            channel_counts: updated.channel_counts,
            channel_breakdown: updated.channel_breakdown,
            snapshot_saved_at: updated.snapshot_saved_at,
            seat_snapshot: snapshot
        )
        try? atomicWriteJSON(layoutPayload, to: targetFile)

        // 2. Merge updated show into state/qfxb_state_<date>.json
        var dayShows = loadDailyState(date: targetDate)
        dayShows[updated.ss_id] = updated
        let stateURL = exportURL(category: "state", filename: "qfxb_state_\(targetDate).json")
        try? atomicWriteJSON(dayShows, to: stateURL)

        // 3. Regenerate daily CSV exports (shows, summary, movies, city_movie_cinema)
        regenerateDailyCSVs(targetDate: targetDate, showsDict: dayShows)

        // 4. Refresh in-memory index so Dashboard & Analytics reflect new figures immediately
        invalidateLocalIndex()
        await refreshCache(force: true)

        return updated
    }

    func regenerateDailyCSVs(targetDate: String, showsDict: [String: ShowRecord]) {
        let sortedShows = showsDict.values.sorted {
            ($0.city, $0.cinema, $0.hall, $0.show_time) < ($1.city, $1.cinema, $1.hall, $1.show_time)
        }

        // shows/qfxb_shows_<date>.csv
        var showsCSV = "date,ss_id,cinema_id,screen_id,is_new,city,cinema,hall,movie,format,show_time,ticket_prices,sold,boxoffice_sold,online_sold,channel_breakdown,capacity,occupancy_pct,gross_npr,net_npr\n"
        for r in sortedShows {
            let row = [
                r.date, r.ss_id, r.cinema_id, r.screen_id, "\(r.is_new)", csvEsc(r.city), csvEsc(r.cinema), csvEsc(r.hall),
                csvEsc(r.movie), csvEsc(r.format), csvEsc(r.show_time), csvEsc(r.ticket_prices),
                "\(r.sold)", "\(r.boxoffice_sold)", "\(r.online_sold)", csvEsc(r.channel_breakdown),
                "\(r.capacity)", "\(r.occupancy_pct)", "\(r.gross_npr)", "\(r.net_npr)"
            ].joined(separator: ",")
            showsCSV += row + "\n"
        }
        try? atomicWriteText(showsCSV, to: exportURL(category: "shows", filename: "qfxb_shows_\(targetDate).csv"))

        // summary/qfxb_summary_<date>.csv
        struct HallAgg { var shows = 0, sold = 0, bo = 0, onl = 0, cap = 0; var gross = 0.0, net = 0.0 }
        var hallStats: [String: (city: String, cinema: String, hall: String, st: HallAgg)] = [:]
        for r in sortedShows {
            let k = "\(r.city)|\(r.cinema)|\(r.hall)"
            var entry = hallStats[k, default: (r.city, r.cinema, r.hall, HallAgg())]
            entry.st.shows += 1; entry.st.sold += r.sold; entry.st.bo += r.boxoffice_sold
            entry.st.onl += r.online_sold; entry.st.cap += r.capacity; entry.st.gross += r.gross_npr; entry.st.net += r.net_npr
            hallStats[k] = entry
        }
        var summaryCSV = "Date,City,Cinema,Hall,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        for k in hallStats.keys.sorted() {
            let e = hallStats[k]!
            let occ = e.st.cap > 0 ? String(format: "%.2f", Double(e.st.sold) / Double(e.st.cap) * 100) : "0.0"
            summaryCSV += [
                targetDate, csvEsc(e.city), csvEsc(e.cinema), csvEsc(e.hall),
                "\(e.st.shows)", "\(e.st.sold)", "\(e.st.bo)", "\(e.st.onl)", "\(e.st.cap)",
                occ, String(format: "%.2f", e.st.gross), String(format: "%.2f", e.st.net)
            ].joined(separator: ",") + "\n"
        }
        try? atomicWriteText(summaryCSV, to: exportURL(category: "summary", filename: "qfxb_summary_\(targetDate).csv"))

        // movies/qfxb_movies_<date>.csv
        var movieStats: [String: HallAgg] = [:]
        for r in sortedShows {
            var st = movieStats[r.movie, default: HallAgg()]
            st.shows += 1; st.sold += r.sold; st.bo += r.boxoffice_sold; st.onl += r.online_sold
            st.cap += r.capacity; st.gross += r.gross_npr; st.net += r.net_npr
            movieStats[r.movie] = st
        }
        let rankedMovies = movieStats.sorted {
            $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.value.sold > $1.value.sold
        }
        var moviesCSV = "Date,Rank,Movie,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        for (idx, (title, mv)) in rankedMovies.enumerated() {
            let occ = mv.cap > 0 ? String(format: "%.2f", Double(mv.sold) / Double(mv.cap) * 100) : "0.0"
            moviesCSV += [
                targetDate, "\(idx + 1)", csvEsc(title),
                "\(mv.shows)", "\(mv.sold)", "\(mv.bo)", "\(mv.onl)", "\(mv.cap)",
                occ, String(format: "%.2f", mv.gross), String(format: "%.2f", mv.net)
            ].joined(separator: ",") + "\n"
        }
        try? atomicWriteText(moviesCSV, to: exportURL(category: "movies", filename: "qfxb_movies_\(targetDate).csv"))

        // city_movie_cinema/qfxb_city_movie_cinema_<date>.csv
        var cmcCSV = "Date,City,City_Total_Tickets,City_Total_Gross_NPR,Movie,Movie_City_Tickets,Movie_City_Gross_NPR,Cinema,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        let byCity = Dictionary(grouping: sortedShows) { $0.city }
        for (cityName, cityRows) in byCity.sorted(by: { $0.value.reduce(0) { $0 + $1.gross_npr } > $1.value.reduce(0) { $0 + $1.gross_npr } }) {
            let cSold = cityRows.reduce(0) { $0 + $1.sold }
            let cGross = cityRows.reduce(0.0) { $0 + $1.gross_npr }
            let byMovie = Dictionary(grouping: cityRows) { $0.movie }
            for (movieName, movieRows) in byMovie.sorted(by: { $0.value.reduce(0) { $0 + $1.gross_npr } > $1.value.reduce(0) { $0 + $1.gross_npr } }) {
                let mSold = movieRows.reduce(0) { $0 + $1.sold }
                let mGross = movieRows.reduce(0.0) { $0 + $1.gross_npr }
                let byCinema = Dictionary(grouping: movieRows) { $0.cinema }
                for (cinemaName, cinRows) in byCinema.sorted(by: { $0.value.reduce(0) { $0 + $1.gross_npr } > $1.value.reduce(0) { $0 + $1.gross_npr } }) {
                    let cinSold = cinRows.reduce(0) { $0 + $1.sold }
                    let cinBO = cinRows.reduce(0) { $0 + $1.boxoffice_sold }
                    let cinONL = cinRows.reduce(0) { $0 + $1.online_sold }
                    let cinCap = cinRows.reduce(0) { $0 + $1.capacity }
                    let cinGross = cinRows.reduce(0.0) { $0 + $1.gross_npr }
                    let cinNet = cinRows.reduce(0.0) { $0 + $1.net_npr }
                    let occ = cinCap > 0 ? String(format: "%.2f", Double(cinSold) / Double(cinCap) * 100) : "0.0"
                    cmcCSV += [
                        targetDate, csvEsc(cityName), "\(cSold)", String(format: "%.2f", cGross),
                        csvEsc(movieName), "\(mSold)", String(format: "%.2f", mGross),
                        csvEsc(cinemaName), "\(cinRows.count)", "\(cinSold)", "\(cinBO)", "\(cinONL)",
                        "\(cinCap)", occ, String(format: "%.2f", cinGross), String(format: "%.2f", cinNet)
                    ].joined(separator: ",") + "\n"
                }
            }
        }
        try? atomicWriteText(cmcCSV, to: exportURL(category: "city_movie_cinema", filename: "qfxb_city_movie_cinema_\(targetDate).csv"))
    }

    private func csvEsc(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    // MARK: - Fast Local Index Cache
    func refreshCache(force: Bool = false) async {
        if !force, let cached = cachedIndexMap, !cached.isEmpty {
            let list = Array(cached.values)
            self.cachedShowsList = list
            self.availableDates = Set(list.map(\.date))
            return
        }

        let root = suiteRootURL
        let stateSubdir = QFXConfig.exportSubdirs["state"] ?? "state"
        let seatSubdir = QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout"

        let loadedMap: [String: ShowRecord] = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var merged: [String: ShowRecord] = [:]

            var snapshotBySSID: [String: URL] = [:]
            let seatRoot = root.appendingPathComponent(seatSubdir, isDirectory: true)
            if fm.fileExists(atPath: seatRoot.path),
               let seatEnum = fm.enumerator(at: seatRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                while let fileURL = seatEnum.nextObject() as? URL {
                    guard fileURL.pathExtension.lowercased() == "json" else { continue }
                    let baseName = fileURL.deletingPathExtension().lastPathComponent
                    if let openP = baseName.firstIndex(of: "("),
                       let closeP = baseName[openP...].firstIndex(of: ")") {
                        let sid = String(baseName[baseName.index(after: openP)..<closeP]).trimmingCharacters(in: .whitespaces)
                        if !sid.isEmpty {
                            snapshotBySSID[sid] = fileURL
                        }
                    }
                }
            }

            let stateRoot = root.appendingPathComponent(stateSubdir, isDirectory: true)
            if let files = try? fm.contentsOfDirectory(at: stateRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for fileURL in files where fileURL.pathExtension.lowercased() == "json" {
                    guard let data = try? Data(contentsOf: fileURL),
                          let dict = try? JSONDecoder().decode([String: ShowRecord].self, from: data) else { continue }
                    for (sid, var rec) in dict {
                        if snapshotBySSID[sid] != nil {
                            rec.has_seat_snapshot = true
                        }
                        merged["\(rec.date)_\(sid)"] = rec
                    }
                }
            }

            return merged
        }.value

        cachedIndexMap = loadedMap
        lastIndexLoadTime = Date()
        let list = Array(loadedMap.values)
        self.cachedShowsList = list
        self.availableDates = Set(list.map(\.date))
    }

    // MARK: - File Import Helpers
    func importPickedURLs(_ urls: [URL]) async -> String {
        ensureBaseFoldersExist()
        let fm = FileManager.default
        let root = suiteRootURL
        var importedCount = 0

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let ext = url.pathExtension.lowercased()
            if ext == "zip" {
                importedCount += extractZipArchive(at: url, to: root)
            } else if ext == "json" || ext == "csv" || ext == "txt" {
                let name = url.lastPathComponent
                let destFolder: String
                if name.hasPrefix("qfxb_state_") {
                    destFolder = "state"
                } else if name.hasPrefix("qfxb_shows_") {
                    destFolder = "shows"
                } else if name.hasPrefix("qfxb_summary_") {
                    destFolder = "summary"
                } else if name.hasPrefix("qfxb_movies_") {
                    destFolder = "movies"
                } else if name.hasPrefix("qfxb_city_movie_cinema_") {
                    destFolder = "city_movie_cinema"
                } else if name.hasPrefix("qfxb_links_") {
                    destFolder = "links"
                } else {
                    destFolder = "seat layout"
                }
                let destURL = root.appendingPathComponent(destFolder, isDirectory: true).appendingPathComponent(name)
                try? fm.removeItem(at: destURL)
                if (try? fm.copyItem(at: url, to: destURL)) != nil {
                    importedCount += 1
                }
            }
        }

        invalidateLocalIndex()
        await refreshCache(force: true)
        return "Imported \(importedCount) file(s) into QFXSuite."
    }

    func importFromURL(_ urlString: String) async -> String {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return "Invalid URL."
        }
        do {
            let (tempURL, _) = try await URLSession.shared.download(from: url)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            ensureBaseFoldersExist()
            let count = extractZipArchive(at: tempURL, to: suiteRootURL)
            invalidateLocalIndex()
            await refreshCache(force: true)
            return "Downloaded and imported \(count) file(s)."
        } catch {
            return "Import failed: \(error.localizedDescription)"
        }
    }

    private func extractZipArchive(at zipURL: URL, to destRoot: URL) -> Int {
        guard let data = try? Data(contentsOf: zipURL), data.count >= 22 else { return 0 }
        let fm = FileManager.default
        let knownFolders = Set(QFXConfig.exportSubdirs.values)
        var extracted = 0

        var eocdOffset: Int? = nil
        let minScan = max(0, data.count - 65557)
        for idx in stride(from: data.count - 22, through: minScan, by: -1) {
            if data[idx] == 0x50 && data[idx + 1] == 0x4b && data[idx + 2] == 0x05 && data[idx + 3] == 0x06 {
                eocdOffset = idx
                break
            }
        }
        guard let eocd = eocdOffset else { return 0 }

        func readUInt16(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        func readUInt32(_ offset: Int) -> UInt32 {
            UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
        }

        let totalEntries = Int(readUInt16(eocd + 10))
        var cdOffset = Int(readUInt32(eocd + 16))

        for _ in 0..<totalEntries {
            guard cdOffset + 46 <= data.count,
                  readUInt32(cdOffset) == 0x02014b50 else { break }

            let method = readUInt16(cdOffset + 10)
            let compSize = Int(readUInt32(cdOffset + 20))
            let uncompSize = Int(readUInt32(cdOffset + 24))
            let nameLen = Int(readUInt16(cdOffset + 28))
            let extraLen = Int(readUInt16(cdOffset + 30))
            let commentLen = Int(readUInt16(cdOffset + 32))
            let localHeaderOffset = Int(readUInt32(cdOffset + 42))

            guard cdOffset + 46 + nameLen <= data.count else { break }
            let rawNameData = data.subdata(in: (cdOffset + 46)..<(cdOffset + 46 + nameLen))
            cdOffset += 46 + nameLen + extraLen + commentLen

            guard let rawPath = String(data: rawNameData, encoding: .utf8),
                  !rawPath.hasSuffix("/"),
                  !rawPath.contains("__MACOSX") else { continue }

            var comps = rawPath.split(separator: "/").map(String.init)
            if let firstKnownIdx = comps.firstIndex(where: { knownFolders.contains($0) }) {
                comps = Array(comps[firstKnownIdx...])
            }
            let relClean = comps.joined(separator: "/")
            guard !relClean.isEmpty else { continue }

            guard localHeaderOffset + 30 <= data.count,
                  readUInt32(localHeaderOffset) == 0x04034b50 else { continue }
            let localNameLen = Int(readUInt16(localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16(localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            guard dataStart + compSize <= data.count else { continue }

            let compressedSlice = data.subdata(in: dataStart..<(dataStart + compSize))
            let filePayload: Data?
            if method == 0 {
                filePayload = compressedSlice
            } else if method == 8, uncompSize > 0 {
                var dstBuffer = [UInt8](repeating: 0, count: uncompSize)
                let decodedCount = compressedSlice.withUnsafeBytes { srcPtr -> Int in
                    guard let baseAddr = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(&dstBuffer, uncompSize, baseAddr, compSize, nil, COMPRESSION_ZLIB)
                }
                filePayload = decodedCount > 0 ? Data(dstBuffer.prefix(decodedCount)) : nil
            } else {
                filePayload = nil
            }

            if let outData = filePayload {
                let targetFile = destRoot.appendingPathComponent(relClean)
                try? fm.createDirectory(at: targetFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? outData.write(to: targetFile, options: .atomic)) != nil {
                    extracted += 1
                }
            }
        }
        return extracted
    }
}