import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

typealias QFXSQLiteIndex = SQLiteIndexEngine

struct SQLiteRebuildReport: Sendable {
    let stateFilesFound: Int
    let seatFilesFound: Int
    let csvFilesFound: Int
    let decodedRecords: Int
    let insertedRows: Int
    let distinctDates: Int
    let sqliteError: String
    let sampleDecodeError: String
    let searchedPath: String
}

struct SQLAnalyticsQueryFilter: Sendable {
    var allowedDates: [String]? = nil // nil = ALL dates; non-empty = explicit date set
    var city: String = "ALL"
    var cinema: String = "ALL"
    var movie: String = "ALL"
    var slot: String = "ALL" // "ALL", "Morning", "Matinee", "Evening", "Night"
    var dayNumber: Int = 0 // 0 = ALL
}

struct SQLKPIResult: Sendable {
    let dayCount: Int
    let minDate: String
    let maxDate: String
    let showCount: Int
    let sold: Int
    let capacity: Int
    let grossNPR: Double
    let netNPR: Double
    let boSold: Int
    let onlSold: Int
    let otherSold: Int
    let boGross: Double
    let onlGross: Double
    // Phase 2 accuracy fields
    let pricedSold: Int
    let pricedGrossNPR: Double
    let pricePendingShows: Int
    let pricePendingSold: Int
    let cancelledShows: Int

    init(
        dayCount: Int, minDate: String, maxDate: String, showCount: Int,
        sold: Int, capacity: Int, grossNPR: Double, netNPR: Double,
        boSold: Int, onlSold: Int, otherSold: Int, boGross: Double, onlGross: Double,
        pricedSold: Int = 0, pricedGrossNPR: Double = 0,
        pricePendingShows: Int = 0, pricePendingSold: Int = 0, cancelledShows: Int = 0
    ) {
        self.dayCount = dayCount
        self.minDate = minDate
        self.maxDate = maxDate
        self.showCount = showCount
        self.sold = sold
        self.capacity = capacity
        self.grossNPR = grossNPR
        self.netNPR = netNPR
        self.boSold = boSold
        self.onlSold = onlSold
        self.otherSold = otherSold
        self.boGross = boGross
        self.onlGross = onlGross
        self.pricedSold = pricedSold
        self.pricedGrossNPR = pricedGrossNPR
        self.pricePendingShows = pricePendingShows
        self.pricePendingSold = pricePendingSold
        self.cancelledShows = cancelledShows
    }

    var occupancyPct: Double {
        capacity > 0 ? (Double(sold) / Double(capacity)) * 100.0 : 0.0
    }

    /// True paid ATP: excludes shows with sold > 0 and gross <= 0 (pending/missing prices).
    var atp: Int {
        if pricedSold > 0 {
            return Int((pricedGrossNPR / Double(pricedSold)).rounded())
        }
        return sold > 0 && grossNPR > 0 ? Int((grossNPR / Double(sold)).rounded()) : 0
    }

    var boPct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(boSold) / Double(tot)) * 100.0 : 0.0
    }

    var onlPct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(onlSold) / Double(tot)) * 100.0 : 0.0
    }
}

struct SQLRankedGroupRow: Identifiable, Sendable {
    var id: String { key }
    let key: String
    let activeDays: Int
    let shows: Int
    let sold: Int
    let cap: Int
    let gross: Double
    let net: Double
    let bo: Int
    let onl: Int
    let boGross: Double
    let onlGross: Double
    let pricedSold: Int
    let pricedGross: Double
    let pricePendingShows: Int

    init(
        key: String, activeDays: Int, shows: Int, sold: Int, cap: Int,
        gross: Double, net: Double, bo: Int, onl: Int, boGross: Double, onlGross: Double,
        pricedSold: Int = 0, pricedGross: Double = 0, pricePendingShows: Int = 0
    ) {
        self.key = key
        self.activeDays = activeDays
        self.shows = shows
        self.sold = sold
        self.cap = cap
        self.gross = gross
        self.net = net
        self.bo = bo
        self.onl = onl
        self.boGross = boGross
        self.onlGross = onlGross
        self.pricedSold = pricedSold
        self.pricedGross = pricedGross
        self.pricePendingShows = pricePendingShows
    }

    var occ: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }

    var grossPerShow: Double {
        shows > 0 ? gross / Double(shows) : 0.0
    }

    var atp: Int {
        if pricedSold > 0 {
            return Int((pricedGross / Double(pricedSold)).rounded())
        }
        return sold > 0 && gross > 0 ? Int((gross / Double(sold)).rounded()) : 0
    }

    var onlPct: Int {
        let tot = bo + onl
        return tot > 0 ? Int((Double(onl) / Double(tot) * 100.0).rounded()) : 0
    }
}

struct SQLDailySummaryRow: Identifiable, Sendable {
    var id: String { date }
    let date: String
    let shows: Int
    let sold: Int
    let cap: Int
    let gross: Double
    let net: Double
    let bo: Int
    let onl: Int
    let pricedSold: Int
    let pricedGross: Double
    let pricePendingShows: Int

    init(
        date: String, shows: Int, sold: Int, cap: Int,
        gross: Double, net: Double, bo: Int, onl: Int,
        pricedSold: Int = 0, pricedGross: Double = 0, pricePendingShows: Int = 0
    ) {
        self.date = date
        self.shows = shows
        self.sold = sold
        self.cap = cap
        self.gross = gross
        self.net = net
        self.bo = bo
        self.onl = onl
        self.pricedSold = pricedSold
        self.pricedGross = pricedGross
        self.pricePendingShows = pricePendingShows
    }

    var occupancy: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }

    var atp: Int {
        if pricedSold > 0 {
            return Int((pricedGross / Double(pricedSold)).rounded())
        }
        return sold > 0 && gross > 0 ? Int((gross / Double(sold)).rounded()) : 0
    }

    var boPct: Int {
        let tot = bo + onl
        return tot > 0 ? Int((Double(bo) / Double(tot) * 100.0).rounded()) : 0
    }

    var onlPct: Int {
        let tot = bo + onl
        return tot > 0 ? (100 - boPct) : 0
    }
}

enum SQLGroupDimension: String, Sendable {
    case movie = "movie"
    case cinema = "cinema"
    case city = "city"
    case slot = "slot_label"
}

enum SQLSortColumn: String, Sendable {
    case gross = "gross_sum DESC"
    case tickets = "sold_sum DESC"
    case occupancy = "occ_val DESC"
    case atp = "atp_val DESC"
    case shows = "show_cnt DESC"
    case onlineShare = "onl_share DESC"
}

enum DailySalesSeriesMode: String, CaseIterable, Identifiable, Sendable {
    case total = "Total Sales"
    case byMovie = "By Movie"
    case byCinema = "By Cinema"

    var id: String { rawValue }
}

struct DailySalesSeriesPoint: Identifiable, Sendable {
    var id: String { "\(date)|\(series)" }
    let date: String
    let series: String
    let gross: Double
    let sold: Int
    let shows: Int
}

final class SQLiteIndexEngine: @unchecked Sendable {
    static let shared = SQLiteIndexEngine()

    private let queue = DispatchQueue(label: "com.qfx.sqlite.engine", qos: .userInitiated)
    private var db: OpaquePointer?
    private let dbURL: URL

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!.resolvingSymlinksInPath()
        let subSuite = docs.appendingPathComponent("QFXSuite", isDirectory: true)
        let subdirs = Array(QFXConfig.exportSubdirs.values)

        let rootDir: URL
        if subdirs.contains(where: { fm.fileExists(atPath: subSuite.appendingPathComponent($0).path) }) {
            rootDir = subSuite
        } else if subdirs.contains(where: { fm.fileExists(atPath: docs.appendingPathComponent($0).path) }) {
            rootDir = docs
        } else {
            rootDir = subSuite
        }
        try? fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
        self.dbURL = rootDir.appendingPathComponent("qfx_index.sqlite")
        queue.sync {
            self.openAndMigrate(recreateIfCorrupt: true)
        }
    }

    deinit {
        if let db = db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Database Setup, Integrity Check, Schema Migration & Indexes

    private func openAndMigrate(recreateIfCorrupt: Bool) {
        if let existing = db {
            sqlite3_close_v2(existing)
            db = nil
        }

        try? FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            if recreateIfCorrupt {
                deleteDatabaseFiles()
                _ = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
            }
        }

        guard let db = db else { return }
        sqlite3_busy_timeout(db, 5000)

        if recreateIfCorrupt && !checkDatabaseIntegrity() {
            sqlite3_close_v2(db)
            self.db = nil
            deleteDatabaseFiles()
            if sqlite3_open_v2(dbURL.path, &self.db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
               let freshDB = self.db {
                sqlite3_busy_timeout(freshDB, 5000)
            }
        }

        execSQL("PRAGMA journal_mode = WAL;")
        execSQL("PRAGMA synchronous = NORMAL;")
        execSQL("PRAGMA temp_store = MEMORY;")
        execSQL("PRAGMA cache_size = -16000;")

        createShowsTableAndIndexes()
        migrateShowsTableIfNeeded()
    }

    private func checkDatabaseIntegrity() -> Bool {
        guard let db = db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check;", -1, &stmt, nil) == SQLITE_OK else {
            sqlite3_finalize(stmt)
            return false
        }
        var ok = false
        if sqlite3_step(stmt) == SQLITE_ROW {
            ok = columnText(stmt, 0).lowercased() == "ok"
        }
        sqlite3_finalize(stmt)
        return ok
    }

    private func deleteDatabaseFiles() {
        let fm = FileManager.default
        let paths = [
            dbURL.path,
            dbURL.path + "-wal",
            dbURL.path + "-shm",
            dbURL.path + "-journal"
        ]
        for p in paths {
            try? fm.removeItem(atPath: p)
        }
    }

    private func lastErrorString() -> String {
        guard let db = db, let cStr = sqlite3_errmsg(db) else { return "db_nil" }
        return String(cString: cStr)
    }

    private func createShowsTableAndIndexes() {
        let createTableSQL = """
        CREATE TABLE IF NOT EXISTS shows (
            ss_id TEXT PRIMARY KEY UNIQUE,
            date TEXT NOT NULL,
            city TEXT NOT NULL,
            cinema TEXT NOT NULL,
            hall TEXT NOT NULL,
            movie TEXT NOT NULL,
            show_time TEXT NOT NULL,
            slot_label TEXT NOT NULL DEFAULT 'Evening',
            movie_day_num INTEGER NOT NULL DEFAULT 1,
            capacity INTEGER NOT NULL DEFAULT 0,
            sold INTEGER NOT NULL DEFAULT 0,
            boxoffice_sold INTEGER NOT NULL DEFAULT 0,
            online_sold INTEGER NOT NULL DEFAULT 0,
            other_sold INTEGER NOT NULL DEFAULT 0,
            gross_npr REAL NOT NULL DEFAULT 0,
            net_npr REAL NOT NULL DEFAULT 0,
            boxoffice_gross REAL NOT NULL DEFAULT 0,
            online_gross REAL NOT NULL DEFAULT 0,
            occupancy_pct REAL NOT NULL DEFAULT 0,
            ticket_prices TEXT NOT NULL DEFAULT '',
            channel_breakdown TEXT NOT NULL DEFAULT '',
            channel_counts_json TEXT NOT NULL DEFAULT '{}',
            channel_gross_json TEXT NOT NULL DEFAULT '{}',
            has_seat_snapshot INTEGER NOT NULL DEFAULT 0,
            snapshot_saved_at TEXT NOT NULL DEFAULT '',
            cinema_id TEXT NOT NULL DEFAULT '',
            screen_id TEXT NOT NULL DEFAULT '',
            seat_layout_id TEXT NOT NULL DEFAULT ''
        );
        """
        execSQL(createTableSQL)

        execSQL("CREATE UNIQUE INDEX IF NOT EXISTS idx_shows_ss_id_unique ON shows(ss_id);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_date_city_cinema ON shows(date, city, cinema);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_city_cinema_date ON shows(city, cinema, date);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_date_gross_sold ON shows(date, gross_npr, sold, capacity);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_movie_date ON shows(movie, date);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_cinema_date ON shows(cinema, date);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_city_date ON shows(city, date);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_slot ON shows(slot_label, date);")
        execSQL("CREATE INDEX IF NOT EXISTS idx_shows_day_num ON shows(movie_day_num, date);")
    }

    private func hasPrimaryKeyOrUniqueOnSSID() -> Bool {
        guard let db = db else { return false }

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(shows);", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let colName = columnText(stmt, 1).lowercased()
                let pkFlag = Int(sqlite3_column_int(stmt, 5))
                if colName == "ss_id" && pkFlag > 0 {
                    sqlite3_finalize(stmt)
                    return true
                }
            }
        }
        sqlite3_finalize(stmt)

        var idxStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA index_list(shows);", -1, &idxStmt, nil) == SQLITE_OK {
            while sqlite3_step(idxStmt) == SQLITE_ROW {
                let idxName = columnText(idxStmt, 1)
                let isUnique = Int(sqlite3_column_int(idxStmt, 2)) != 0
                if isUnique && !idxName.isEmpty {
                    var infoStmt: OpaquePointer?
                    let escaped = idxName.replacingOccurrences(of: "\"", with: "\"\"")
                    if sqlite3_prepare_v2(db, "PRAGMA index_info(\"\(escaped)\");", -1, &infoStmt, nil) == SQLITE_OK {
                        var cols: [String] = []
                        while sqlite3_step(infoStmt) == SQLITE_ROW {
                            cols.append(columnText(infoStmt, 2).lowercased())
                        }
                        if cols == ["ss_id"] {
                            sqlite3_finalize(infoStmt)
                            sqlite3_finalize(idxStmt)
                            return true
                        }
                    }
                    sqlite3_finalize(infoStmt)
                }
            }
        }
        sqlite3_finalize(idxStmt)

        return false
    }

    private func recreateShowsTableCleanly() {
        execSQL("DROP TABLE IF EXISTS shows;")
        createShowsTableAndIndexes()
    }

    private func migrateShowsTableIfNeeded() {
        guard let db = db else { return }

        if !hasPrimaryKeyOrUniqueOnSSID() {
            recreateShowsTableCleanly()
            return
        }

        var existingCols = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(shows);", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let colName = columnText(stmt, 1).lowercased()
                if !colName.isEmpty {
                    existingCols.insert(colName)
                }
            }
        }
        sqlite3_finalize(stmt)

        let requiredColumns: [(name: String, definition: String)] = [
            ("slot_label", "TEXT NOT NULL DEFAULT 'Evening'"),
            ("movie_day_num", "INTEGER NOT NULL DEFAULT 1"),
            ("capacity", "INTEGER NOT NULL DEFAULT 0"),
            ("sold", "INTEGER NOT NULL DEFAULT 0"),
            ("boxoffice_sold", "INTEGER NOT NULL DEFAULT 0"),
            ("online_sold", "INTEGER NOT NULL DEFAULT 0"),
            ("other_sold", "INTEGER NOT NULL DEFAULT 0"),
            ("gross_npr", "REAL NOT NULL DEFAULT 0"),
            ("net_npr", "REAL NOT NULL DEFAULT 0"),
            ("boxoffice_gross", "REAL NOT NULL DEFAULT 0"),
            ("online_gross", "REAL NOT NULL DEFAULT 0"),
            ("occupancy_pct", "REAL NOT NULL DEFAULT 0"),
            ("ticket_prices", "TEXT NOT NULL DEFAULT ''"),
            ("channel_breakdown", "TEXT NOT NULL DEFAULT ''"),
            ("channel_counts_json", "TEXT NOT NULL DEFAULT '{}'"),
            ("channel_gross_json", "TEXT NOT NULL DEFAULT '{}'"),
            ("has_seat_snapshot", "INTEGER NOT NULL DEFAULT 0"),
            ("snapshot_saved_at", "TEXT NOT NULL DEFAULT ''"),
            ("cinema_id", "TEXT NOT NULL DEFAULT ''"),
            ("screen_id", "TEXT NOT NULL DEFAULT ''"),
            ("seat_layout_id", "TEXT NOT NULL DEFAULT ''")
        ]

        var migrationFailed = false
        for col in requiredColumns where !existingCols.contains(col.name) {
            if !execSQL("ALTER TABLE shows ADD COLUMN \(col.name) \(col.definition);") {
                migrationFailed = true
                break
            }
        }

        if migrationFailed {
            recreateShowsTableCleanly()
        }
    }

    @discardableResult
    private func execSQL(_ sql: String) -> Bool {
        guard let db = db else { return false }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if let errMsg = errMsg {
            sqlite3_free(errMsg)
        }
        return rc == SQLITE_OK
    }

    // MARK: - Synchronous Bridge Methods Used by QFXStorage (StorageEngine.swift)

    func upsertShows(_ shows: [ShowRecord], dbURL: URL? = nil) {
        guard !shows.isEmpty else { return }
        queue.sync {
            _ = upsertShowsInternal(shows)
        }
    }

    func rowCount(dbURL: URL? = nil) -> Int {
        queue.sync { rowCountSync() }
    }

    private func rowCountSync() -> Int {
        guard let db = db else { return 0 }
        var stmt: OpaquePointer?
        var count = 0
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM shows;", -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        sqlite3_finalize(stmt)
        return count
    }

    func fetchDistinctDates(dbURL: URL? = nil) -> Set<String> {
        queue.sync { fetchDistinctDatesSync() }
    }

    private func fetchDistinctDatesSync() -> Set<String> {
        guard let db = db else { return [] }
        var stmt: OpaquePointer?
        var dates = Set<String>()
        if sqlite3_prepare_v2(db, "SELECT DISTINCT date FROM shows WHERE date != '';", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let d = columnText(stmt, 0)
                if !d.isEmpty { dates.insert(d) }
            }
        }
        sqlite3_finalize(stmt)
        return dates
    }

    func fetchRecentWindowStartDate(days: Int, dbURL: URL? = nil) -> String? {
        queue.sync {
            guard let db = db, days > 0 else { return nil }
            var stmt: OpaquePointer?
            var result: String? = nil
            let sql = "SELECT date FROM (SELECT DISTINCT date FROM shows WHERE date != '' ORDER BY date DESC LIMIT ?) ORDER BY date ASC LIMIT 1;"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int(stmt, 1, Int32(days))
                if sqlite3_step(stmt) == SQLITE_ROW {
                    let d = columnText(stmt, 0)
                    if !d.isEmpty { result = d }
                }
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func fetchAllShows(dbURL: URL? = nil) -> [ShowRecord] {
        queue.sync { fetchShowsSync(whereSQL: "", bindings: [], limit: 250_000) }
    }

    func fetchShowsSince(minDate: String, dbURL: URL? = nil) -> [ShowRecord] {
        queue.sync { fetchShowsSync(whereSQL: "WHERE date >= ?", bindings: [.text(minDate)], limit: 250_000) }
    }

    func fetchShowsList(forDate date: String, dbURL: URL? = nil) -> [ShowRecord] {
        queue.sync { fetchShowsSync(whereSQL: "WHERE date = ?", bindings: [.text(date)], limit: 5_000) }
    }

    func fetchShows(forDate date: String, dbURL: URL? = nil) -> [String: ShowRecord] {
        let list = fetchShowsList(forDate: date, dbURL: dbURL)
        var map: [String: ShowRecord] = [:]
        map.reserveCapacity(list.count)
        for item in list {
            map[item.ss_id] = item
        }
        return map
    }

    func searchShows(query: String, city: String, movie: String, limit: Int = 2500, dbURL: URL? = nil) -> [ShowRecord] {
        queue.sync {
            var clauses: [String] = []
            var bindings: [SQLBindValue] = []

            if city != "ALL" && !city.isEmpty {
                clauses.append("city = ?")
                bindings.append(.text(city))
            }
            if movie != "ALL" && !movie.isEmpty {
                clauses.append("movie = ?")
                bindings.append(.text(movie))
            }
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                let pattern = "%\(q)%"
                clauses.append("(movie LIKE ? OR cinema LIKE ? OR hall LIKE ? OR city LIKE ? OR ss_id LIKE ? OR cinema_id LIKE ? OR show_time LIKE ? OR channel_breakdown LIKE ?)")
                for _ in 0..<8 {
                    bindings.append(.text(pattern))
                }
            }

            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            return fetchShowsSync(whereSQL: whereSQL, bindings: bindings, limit: limit)
        }
    }

    @discardableResult
    func rebuildFromStateDirectory(stateRoot: URL, seatRoot: URL, dbURL: URL? = nil) -> SQLiteRebuildReport {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!.resolvingSymlinksInPath()

        let candidateRoots: [URL] = [
            stateRoot.deletingLastPathComponent(),
            docs.appendingPathComponent("QFXSuite", isDirectory: true),
            docs
        ]

        var seenStateDirs = Set<String>()
        var jsonFiles: [URL] = []
        for root in candidateRoots {
            let dir = root.appendingPathComponent(QFXConfig.exportSubdirs["state"] ?? "state", isDirectory: true)
            let std = dir.standardizedFileURL.path
            guard !seenStateDirs.contains(std) else { continue }
            seenStateDirs.insert(std)

            if fm.fileExists(atPath: dir.path),
               let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for f in files where f.pathExtension.lowercased() == "json" {
                    jsonFiles.append(f)
                }
            }
        }
        jsonFiles.sort { $0.lastPathComponent < $1.lastPathComponent }

        let decoder = JSONDecoder()

        return queue.sync {
            if !checkDatabaseIntegrity() {
                if let existing = db {
                    sqlite3_close_v2(existing)
                    db = nil
                }
                deleteDatabaseFiles()
                openAndMigrate(recreateIfCorrupt: false)
            } else if !hasPrimaryKeyOrUniqueOnSSID() {
                recreateShowsTableCleanly()
            } else {
                migrateShowsTableIfNeeded()
                if !execSQL("DELETE FROM shows;") {
                    recreateShowsTableCleanly()
                }
            }

            var batch: [ShowRecord] = []
            batch.reserveCapacity(3000)
            var totalParsed = 0
            var sampleDecodeError = ""
            var lastSQLError = ""

            for fileURL in jsonFiles {
                autoreleasepool {
                    guard let data = try? Data(contentsOf: fileURL, options: .alwaysMapped) else { return }

                    var records: [ShowRecord] = []
                    do {
                        let dict = try decoder.decode([String: ShowRecord].self, from: data)
                        records = Array(dict.values)
                    } catch let dictErr {
                        if let arr = try? decoder.decode([ShowRecord].self, from: data) {
                            records = arr
                        } else if sampleDecodeError.isEmpty {
                            sampleDecodeError = "\(fileURL.lastPathComponent): \(dictErr.localizedDescription)"
                        }
                    }

                    for record in records where !record.ss_id.isEmpty {
                        let norm = QFXStorage.normalizeVenuePair(rawCinema: record.cinema, rawCity: record.city)
                        var copy = record
                        copy.cinema = norm.cinema
                        copy.city = norm.city
                        batch.append(copy)
                        totalParsed += 1
                    }
                }
                if batch.count >= 3000 {
                    if let err = upsertShowsInternal(batch), lastSQLError.isEmpty {
                        lastSQLError = err
                    }
                    batch.removeAll(keepingCapacity: true)
                }
            }

            var seatFilesFound = 0
            if totalParsed == 0 {
                var seenSeatDirs = Set<String>()
                for root in candidateRoots {
                    let sDir = root.appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)
                    let stdSeatPath = sDir.standardizedFileURL.path
                    guard !seenSeatDirs.contains(stdSeatPath), fm.fileExists(atPath: sDir.path) else { continue }
                    seenSeatDirs.insert(stdSeatPath)

                    if let enumerator = fm.enumerator(at: sDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                        while let itemURL = enumerator.nextObject() as? URL {
                            guard itemURL.pathExtension.lowercased() == "json" else { continue }
                            seatFilesFound += 1
                            autoreleasepool {
                                guard let data = try? Data(contentsOf: itemURL, options: .alwaysMapped),
                                      let sf = try? decoder.decode(SeatLayoutFile.self, from: data),
                                      !sf.ss_id.isEmpty, !sf.date.isEmpty else { return }

                                let norm = QFXStorage.normalizeVenuePair(rawCinema: sf.cinema, rawCity: sf.city)
                                let other = max(0, sf.sold - sf.boxoffice_sold - sf.online_sold)
                                let occ = sf.capacity > 0 ? (Double(sf.sold) / Double(sf.capacity) * 1000).rounded() / 10 : 0
                                let rec = ShowRecord(
                                    date: sf.date,
                                    ss_id: sf.ss_id,
                                    cinema_id: sf.cinema_id,
                                    screen_id: sf.screen_id,
                                    seat_layout_id: sf.seat_layout_id,
                                    is_new: false,
                                    city: norm.city,
                                    cinema: norm.cinema,
                                    hall: sf.hall,
                                    movie: sf.movie,
                                    format: sf.format,
                                    show_time: sf.show_time,
                                    capacity: sf.capacity,
                                    sold: sf.sold,
                                    boxoffice_sold: sf.boxoffice_sold,
                                    online_sold: sf.online_sold,
                                    other_sold: other,
                                    boxoffice_gross: 0,
                                    online_gross: 0,
                                    channel_counts: sf.channel_counts,
                                    channel_gross: [:],
                                    channel_breakdown: sf.channel_breakdown,
                                    has_seat_snapshot: true,
                                    snapshot_saved_at: sf.snapshot_saved_at,
                                    ticket_prices: sf.tier_prices.map { "\($0.key): \(Int($0.value))" }.joined(separator: ", "),
                                    gross_npr: sf.gross_npr,
                                    net_npr: sf.net_npr,
                                    occupancy_pct: occ,
                                    discovery_url: "\(QFXConfig.seatLayoutURL)/\(sf.ss_id)"
                                )
                                batch.append(rec)
                                totalParsed += 1
                            }
                            if batch.count >= 3000 {
                                if let err = upsertShowsInternal(batch), lastSQLError.isEmpty {
                                    lastSQLError = err
                                }
                                batch.removeAll(keepingCapacity: true)
                            }
                        }
                    }
                }
            }

            var csvFilesFound = 0
            if totalParsed == 0 {
                var seenShowsDirs = Set<String>()
                for root in candidateRoots {
                    let showsDir = root.appendingPathComponent(QFXConfig.exportSubdirs["shows"] ?? "shows", isDirectory: true)
                    let stdShowsPath = showsDir.standardizedFileURL.path
                    guard !seenShowsDirs.contains(stdShowsPath), fm.fileExists(atPath: showsDir.path) else { continue }
                    seenShowsDirs.insert(stdShowsPath)

                    if let files = try? fm.contentsOfDirectory(at: showsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for csvURL in files where csvURL.pathExtension.lowercased() == "csv" {
                            csvFilesFound += 1
                            autoreleasepool {
                                guard let text = try? String(contentsOf: csvURL, encoding: .utf8) else { return }
                                let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                                guard lines.count > 1 else { return }
                                let headers = Self.parseCSVLine(lines[0])
                                let colIdx = Dictionary(uniqueKeysWithValues: headers.enumerated().map { ($0.element.trimmingCharacters(in: .whitespaces), $0.offset) })

                                func val(_ cols: [String], _ key: String, fallback: String = "") -> String {
                                    guard let i = colIdx[key], i < cols.count else { return fallback }
                                    return cols[i].trimmingCharacters(in: .whitespaces)
                                }

                                for line in lines.dropFirst() {
                                    let cols = Self.parseCSVLine(line)
                                    let ssId = val(cols, "ss_id")
                                    let dateStr = val(cols, "date")
                                    guard !ssId.isEmpty, !dateStr.isEmpty else { continue }

                                    let norm = QFXStorage.normalizeVenuePair(rawCinema: val(cols, "cinema"), rawCity: val(cols, "city"))
                                    let sold = Int(val(cols, "sold")) ?? 0
                                    let bo = Int(val(cols, "boxoffice_sold")) ?? 0
                                    let onl = Int(val(cols, "online_sold")) ?? 0
                                    let cap = Int(val(cols, "capacity")) ?? 0
                                    let gross = Double(val(cols, "gross_npr")) ?? 0
                                    let net = Double(val(cols, "net_npr")) ?? 0
                                    let occ = Double(val(cols, "occupancy_pct")) ?? 0

                                    let rec = ShowRecord(
                                        date: dateStr,
                                        ss_id: ssId,
                                        cinema_id: val(cols, "cinema_id"),
                                        screen_id: val(cols, "screen_id"),
                                        seat_layout_id: val(cols, "seat_layout_id"),
                                        is_new: false,
                                        city: norm.city,
                                        cinema: norm.cinema,
                                        hall: val(cols, "hall"),
                                        movie: val(cols, "movie"),
                                        format: val(cols, "format"),
                                        show_time: val(cols, "show_time"),
                                        capacity: cap,
                                        sold: sold,
                                        boxoffice_sold: bo,
                                        online_sold: onl,
                                        other_sold: max(0, sold - bo - onl),
                                        boxoffice_gross: 0,
                                        online_gross: 0,
                                        channel_counts: [:],
                                        channel_gross: [:],
                                        channel_breakdown: val(cols, "channel_breakdown"),
                                        has_seat_snapshot: false,
                                        snapshot_saved_at: "",
                                        ticket_prices: val(cols, "ticket_prices"),
                                        gross_npr: gross,
                                        net_npr: net,
                                        occupancy_pct: occ,
                                        discovery_url: ""
                                    )
                                    batch.append(rec)
                                    totalParsed += 1
                                }
                            }
                            if batch.count >= 3000 {
                                if let err = upsertShowsInternal(batch), lastSQLError.isEmpty {
                                    lastSQLError = err
                                }
                                batch.removeAll(keepingCapacity: true)
                            }
                        }
                    }
                }
            }

            if !batch.isEmpty {
                if let err = upsertShowsInternal(batch), lastSQLError.isEmpty {
                    lastSQLError = err
                }
            }

            execSQL("ANALYZE;")
            execSQL("PRAGMA wal_checkpoint(TRUNCATE);")

            let finalRows = rowCountSync()
            let finalDates = fetchDistinctDatesSync().count
            return SQLiteRebuildReport(
                stateFilesFound: jsonFiles.count,
                seatFilesFound: seatFilesFound,
                csvFilesFound: csvFilesFound,
                decodedRecords: totalParsed,
                insertedRows: finalRows,
                distinctDates: finalDates,
                sqliteError: lastSQLError,
                sampleDecodeError: sampleDecodeError,
                searchedPath: stateRoot.path
            )
        }
    }

    private static func parseCSVLine(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes && i + 1 < chars.count && chars[i + 1] == "\"" {
                    current.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        result.append(current)
        return result
    }

    // MARK: - Async Batch Ingestion

    func upsertShows(_ shows: [ShowRecord]) async {
        guard !shows.isEmpty else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [weak self] in
                _ = self?.upsertShowsInternal(shows)
                continuation.resume()
            }
        }
    }

    @discardableResult
    private func upsertShowsInternal(_ shows: [ShowRecord]) -> String? {
        guard let db = db else { return "SQLite handle is nil" }
        guard !shows.isEmpty else { return nil }

        execSQL("BEGIN IMMEDIATE TRANSACTION;")

        // Phase 2 pricing safety: never overwrite a known positive gross/net with 0 from a pending snapshot.
        let sql = """
        INSERT INTO shows (
            ss_id, date, city, cinema, hall, movie, show_time, slot_label,
            capacity, sold, boxoffice_sold, online_sold, other_sold,
            gross_npr, net_npr, boxoffice_gross, online_gross, occupancy_pct,
            ticket_prices, channel_breakdown, channel_counts_json, channel_gross_json,
            has_seat_snapshot, snapshot_saved_at, cinema_id, screen_id, seat_layout_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(ss_id) DO UPDATE SET
            date = excluded.date,
            city = excluded.city,
            cinema = excluded.cinema,
            hall = excluded.hall,
            movie = excluded.movie,
            show_time = excluded.show_time,
            slot_label = excluded.slot_label,
            capacity = MAX(shows.capacity, excluded.capacity),
            sold = CASE WHEN excluded.has_seat_snapshot = 1 THEN excluded.sold ELSE MAX(shows.sold, excluded.sold) END,
            boxoffice_sold = CASE WHEN excluded.has_seat_snapshot = 1 THEN excluded.boxoffice_sold ELSE MAX(shows.boxoffice_sold, excluded.boxoffice_sold) END,
            online_sold = CASE WHEN excluded.has_seat_snapshot = 1 THEN excluded.online_sold ELSE MAX(shows.online_sold, excluded.online_sold) END,
            other_sold = CASE WHEN excluded.has_seat_snapshot = 1 THEN excluded.other_sold ELSE MAX(shows.other_sold, excluded.other_sold) END,
            gross_npr = CASE
                WHEN excluded.gross_npr > 0 THEN excluded.gross_npr
                WHEN shows.gross_npr > 0 THEN shows.gross_npr
                ELSE 0
            END,
            net_npr = CASE
                WHEN excluded.net_npr > 0 THEN excluded.net_npr
                WHEN shows.net_npr > 0 THEN shows.net_npr
                ELSE 0
            END,
            boxoffice_gross = CASE
                WHEN excluded.boxoffice_gross > 0 THEN excluded.boxoffice_gross
                WHEN shows.boxoffice_gross > 0 THEN shows.boxoffice_gross
                ELSE 0
            END,
            online_gross = CASE
                WHEN excluded.online_gross > 0 THEN excluded.online_gross
                WHEN shows.online_gross > 0 THEN shows.online_gross
                ELSE 0
            END,
            occupancy_pct = CASE WHEN excluded.has_seat_snapshot = 1 THEN excluded.occupancy_pct ELSE MAX(shows.occupancy_pct, excluded.occupancy_pct) END,
            ticket_prices = CASE WHEN excluded.ticket_prices != '' THEN excluded.ticket_prices ELSE shows.ticket_prices END,
            channel_breakdown = CASE WHEN excluded.channel_breakdown != '' THEN excluded.channel_breakdown ELSE shows.channel_breakdown END,
            channel_counts_json = CASE WHEN excluded.channel_counts_json != '{}' THEN excluded.channel_counts_json ELSE shows.channel_counts_json END,
            channel_gross_json = CASE WHEN excluded.channel_gross_json != '{}' THEN excluded.channel_gross_json ELSE shows.channel_gross_json END,
            has_seat_snapshot = MAX(shows.has_seat_snapshot, excluded.has_seat_snapshot),
            snapshot_saved_at = CASE WHEN excluded.snapshot_saved_at != '' THEN excluded.snapshot_saved_at ELSE shows.snapshot_saved_at END,
            cinema_id = CASE WHEN excluded.cinema_id != '' THEN excluded.cinema_id ELSE shows.cinema_id END,
            screen_id = CASE WHEN excluded.screen_id != '' THEN excluded.screen_id ELSE shows.screen_id END,
            seat_layout_id = CASE WHEN excluded.seat_layout_id != '' THEN excluded.seat_layout_id ELSE shows.seat_layout_id END;
        """

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            let err = lastErrorString()
            execSQL("ROLLBACK;")
            recreateShowsTableCleanly()
            execSQL("BEGIN IMMEDIATE TRANSACTION;")
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                let err2 = lastErrorString()
                execSQL("ROLLBACK;")
                return "prepare failed: \(err) / \(err2)"
            }
        }

        let encoder = JSONEncoder()
        var affectedMovies = Set<String>()
        var stepError: String? = nil

        for s in shows {
            let cleanMovie = s.movie.trimmingCharacters(in: .whitespacesAndNewlines)
            let slot = Self.classifySlot(timeStr: s.show_time)
            if !cleanMovie.isEmpty { affectedMovies.insert(cleanMovie) }

            let countsJSON = (try? String(data: encoder.encode(s.channel_counts), encoding: .utf8)) ?? "{}"
            let grossJSON = (try? String(data: encoder.encode(s.channel_gross), encoding: .utf8)) ?? "{}"

            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)

            bindText(stmt, index: 1, value: s.ss_id)
            bindText(stmt, index: 2, value: s.date)
            bindText(stmt, index: 3, value: s.city)
            bindText(stmt, index: 4, value: s.cinema)
            bindText(stmt, index: 5, value: s.hall)
            bindText(stmt, index: 6, value: cleanMovie)
            bindText(stmt, index: 7, value: s.show_time)
            bindText(stmt, index: 8, value: slot)

            sqlite3_bind_int(stmt, 9, Int32(s.capacity))
            sqlite3_bind_int(stmt, 10, Int32(s.sold))
            sqlite3_bind_int(stmt, 11, Int32(s.boxoffice_sold))
            sqlite3_bind_int(stmt, 12, Int32(s.online_sold))
            sqlite3_bind_int(stmt, 13, Int32(s.other_sold))

            sqlite3_bind_double(stmt, 14, s.gross_npr)
            sqlite3_bind_double(stmt, 15, s.net_npr)
            sqlite3_bind_double(stmt, 16, s.boxoffice_gross)
            sqlite3_bind_double(stmt, 17, s.online_gross)
            sqlite3_bind_double(stmt, 18, s.occupancy_pct)

            bindText(stmt, index: 19, value: s.ticket_prices)
            bindText(stmt, index: 20, value: s.channel_breakdown)
            bindText(stmt, index: 21, value: countsJSON)
            bindText(stmt, index: 22, value: grossJSON)

            sqlite3_bind_int(stmt, 23, s.has_seat_snapshot ? 1 : 0)
            bindText(stmt, index: 24, value: s.snapshot_saved_at)
            bindText(stmt, index: 25, value: s.cinema_id)
            bindText(stmt, index: 26, value: s.screen_id)
            bindText(stmt, index: 27, value: s.seat_layout_id)

            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE && stepError == nil {
                stepError = "step rc=\(rc): \(lastErrorString())"
            }
        }

        sqlite3_finalize(stmt)
        recomputeMovieDayIndices(for: Array(affectedMovies))
        if !execSQL("COMMIT;") && stepError == nil {
            stepError = "commit failed: \(lastErrorString())"
        }
        return stepError
    }

    private func recomputeMovieDayIndices(for movies: [String]) {
        guard let db = db, !movies.isEmpty else { return }
        let fetchSQL = "SELECT DISTINCT date FROM shows WHERE movie = ? ORDER BY date ASC;"
        let updateSQL = "UPDATE shows SET movie_day_num = ? WHERE movie = ? AND date = ?;"

        var fetchStmt: OpaquePointer?
        var updateStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, fetchSQL, -1, &fetchStmt, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, updateSQL, -1, &updateStmt, nil) == SQLITE_OK else {
            sqlite3_finalize(fetchStmt)
            sqlite3_finalize(updateStmt)
            return
        }

        for movie in movies {
            sqlite3_reset(fetchStmt)
            sqlite3_clear_bindings(fetchStmt)
            bindText(fetchStmt, index: 1, value: movie)

            var dates: [String] = []
            while sqlite3_step(fetchStmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(fetchStmt, 0) {
                    dates.append(String(cString: cStr))
                }
            }

            for (idx, d) in dates.enumerated() {
                sqlite3_reset(updateStmt)
                sqlite3_clear_bindings(updateStmt)
                sqlite3_bind_int(updateStmt, 1, Int32(idx + 1))
                bindText(updateStmt, index: 2, value: movie)
                bindText(updateStmt, index: 3, value: d)
                sqlite3_step(updateStmt)
            }
        }

        sqlite3_finalize(fetchStmt)
        sqlite3_finalize(updateStmt)
    }

    // MARK: - Direct SQL Analytics Queries (Accurate Paid ATP)

    func queryKPI(filter: SQLAnalyticsQueryFilter) async -> SQLKPIResult {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                let empty = SQLKPIResult(
                    dayCount: 0, minDate: "", maxDate: "", showCount: 0,
                    sold: 0, capacity: 0, grossNPR: 0, netNPR: 0,
                    boSold: 0, onlSold: 0, otherSold: 0, boGross: 0, onlGross: 0
                )
                guard let self = self, let db = self.db else {
                    continuation.resume(returning: empty)
                    return
                }

                let (whereClause, bindings) = self.buildWhereClause(filter: filter)
                let sql = """
                SELECT
                    COUNT(DISTINCT date),
                    COALESCE(MIN(date), ''),
                    COALESCE(MAX(date), ''),
                    COUNT(*),
                    COALESCE(SUM(sold), 0),
                    COALESCE(SUM(capacity), 0),
                    COALESCE(SUM(gross_npr), 0.0),
                    COALESCE(SUM(net_npr), 0.0),
                    COALESCE(SUM(boxoffice_sold), 0),
                    COALESCE(SUM(online_sold), 0),
                    COALESCE(SUM(other_sold), 0),
                    COALESCE(SUM(boxoffice_gross), 0.0),
                    COALESCE(SUM(online_gross), 0.0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN sold ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN gross_npr ELSE 0.0 END), 0.0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr <= 0 THEN 1 ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr <= 0 THEN sold ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN capacity <= 0 THEN 1 ELSE 0 END), 0)
                FROM shows
                \(whereClause);
                """

                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    continuation.resume(returning: empty)
                    return
                }

                self.applyBindings(bindings, to: stmt)

                var result = empty
                if sqlite3_step(stmt) == SQLITE_ROW {
                    result = SQLKPIResult(
                        dayCount: Int(sqlite3_column_int(stmt, 0)),
                        minDate: self.columnText(stmt, 1),
                        maxDate: self.columnText(stmt, 2),
                        showCount: Int(sqlite3_column_int(stmt, 3)),
                        sold: Int(sqlite3_column_int64(stmt, 4)),
                        capacity: Int(sqlite3_column_int64(stmt, 5)),
                        grossNPR: sqlite3_column_double(stmt, 6),
                        netNPR: sqlite3_column_double(stmt, 7),
                        boSold: Int(sqlite3_column_int64(stmt, 8)),
                        onlSold: Int(sqlite3_column_int64(stmt, 9)),
                        otherSold: Int(sqlite3_column_int64(stmt, 10)),
                        boGross: sqlite3_column_double(stmt, 11),
                        onlGross: sqlite3_column_double(stmt, 12),
                        pricedSold: Int(sqlite3_column_int64(stmt, 13)),
                        pricedGrossNPR: sqlite3_column_double(stmt, 14),
                        pricePendingShows: Int(sqlite3_column_int64(stmt, 15)),
                        pricePendingSold: Int(sqlite3_column_int64(stmt, 16)),
                        cancelledShows: Int(sqlite3_column_int64(stmt, 17))
                    )
                }

                sqlite3_finalize(stmt)
                continuation.resume(returning: result)
            }
        }
    }

    func queryGroupBy(
        dimension: SQLGroupDimension,
        filter: SQLAnalyticsQueryFilter,
        sort: SQLSortColumn,
        limit: Int = 50,
        offset: Int = 0
    ) async -> [SQLRankedGroupRow] {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(returning: [])
                    return
                }

                let col = dimension.rawValue
                let (whereClause, bindings) = self.buildWhereClause(filter: filter, extraNonEmptyColumn: col)
                let sql = """
                SELECT
                    \(col) AS grp_key,
                    COUNT(DISTINCT date) AS active_days,
                    COUNT(*) AS show_cnt,
                    COALESCE(SUM(sold), 0) AS sold_sum,
                    COALESCE(SUM(capacity), 0) AS cap_sum,
                    COALESCE(SUM(gross_npr), 0.0) AS gross_sum,
                    COALESCE(SUM(net_npr), 0.0) AS net_sum,
                    COALESCE(SUM(boxoffice_sold), 0) AS bo_sum,
                    COALESCE(SUM(online_sold), 0) AS onl_sum,
                    COALESCE(SUM(boxoffice_gross), 0.0) AS bo_gross_sum,
                    COALESCE(SUM(online_gross), 0.0) AS onl_gross_sum,
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN sold ELSE 0 END), 0) AS priced_sold_sum,
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN gross_npr ELSE 0.0 END), 0.0) AS priced_gross_sum,
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr <= 0 THEN 1 ELSE 0 END), 0) AS pending_cnt,
                    CASE WHEN COALESCE(SUM(capacity), 0) > 0
                        THEN (CAST(SUM(sold) AS REAL) / SUM(capacity)) * 100.0
                        ELSE 0.0 END AS occ_val,
                    CASE WHEN COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN sold ELSE 0 END), 0) > 0
                        THEN SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN gross_npr ELSE 0.0 END) / SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN sold ELSE 0 END)
                        ELSE 0.0 END AS atp_val,
                    CASE WHEN (COALESCE(SUM(boxoffice_sold), 0) + COALESCE(SUM(online_sold), 0)) > 0
                        THEN CAST(SUM(online_sold) AS REAL) / (SUM(boxoffice_sold) + SUM(online_sold))
                        ELSE 0.0 END AS onl_share
                FROM shows
                \(whereClause)
                GROUP BY \(col)
                ORDER BY \(sort.rawValue), gross_sum DESC
                LIMIT ? OFFSET ?;
                """

                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    continuation.resume(returning: [])
                    return
                }

                let nextIdx = self.applyBindings(bindings, to: stmt)
                sqlite3_bind_int(stmt, nextIdx, Int32(limit))
                sqlite3_bind_int(stmt, nextIdx + 1, Int32(offset))

                var rows: [SQLRankedGroupRow] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    rows.append(SQLRankedGroupRow(
                        key: self.columnText(stmt, 0),
                        activeDays: Int(sqlite3_column_int(stmt, 1)),
                        shows: Int(sqlite3_column_int(stmt, 2)),
                        sold: Int(sqlite3_column_int64(stmt, 3)),
                        cap: Int(sqlite3_column_int64(stmt, 4)),
                        gross: sqlite3_column_double(stmt, 5),
                        net: sqlite3_column_double(stmt, 6),
                        bo: Int(sqlite3_column_int64(stmt, 7)),
                        onl: Int(sqlite3_column_int64(stmt, 8)),
                        boGross: sqlite3_column_double(stmt, 9),
                        onlGross: sqlite3_column_double(stmt, 10),
                        pricedSold: Int(sqlite3_column_int64(stmt, 11)),
                        pricedGross: sqlite3_column_double(stmt, 12),
                        pricePendingShows: Int(sqlite3_column_int64(stmt, 13))
                    ))
                }

                sqlite3_finalize(stmt)
                continuation.resume(returning: rows)
            }
        }
    }

    func queryDailySummaries(filter: SQLAnalyticsQueryFilter) async -> [String: SQLDailySummaryRow] {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(returning: [:])
                    return
                }

                var dateAgnosticFilter = filter
                dateAgnosticFilter.allowedDates = nil
                let (whereClause, bindings) = self.buildWhereClause(filter: dateAgnosticFilter, extraNonEmptyColumn: "date")

                let sql = """
                SELECT
                    date,
                    COUNT(*) AS show_cnt,
                    COALESCE(SUM(sold), 0),
                    COALESCE(SUM(capacity), 0),
                    COALESCE(SUM(gross_npr), 0.0),
                    COALESCE(SUM(net_npr), 0.0),
                    COALESCE(SUM(boxoffice_sold), 0),
                    COALESCE(SUM(online_sold), 0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN sold ELSE 0 END), 0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr > 0 THEN gross_npr ELSE 0.0 END), 0.0),
                    COALESCE(SUM(CASE WHEN sold > 0 AND gross_npr <= 0 THEN 1 ELSE 0 END), 0)
                FROM shows
                \(whereClause)
                GROUP BY date
                ORDER BY date ASC;
                """

                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    continuation.resume(returning: [:])
                    return
                }

                self.applyBindings(bindings, to: stmt)

                var map: [String: SQLDailySummaryRow] = [:]
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let d = self.columnText(stmt, 0)
                    map[d] = SQLDailySummaryRow(
                        date: d,
                        shows: Int(sqlite3_column_int(stmt, 1)),
                        sold: Int(sqlite3_column_int64(stmt, 2)),
                        cap: Int(sqlite3_column_int64(stmt, 3)),
                        gross: sqlite3_column_double(stmt, 4),
                        net: sqlite3_column_double(stmt, 5),
                        bo: Int(sqlite3_column_int64(stmt, 6)),
                        onl: Int(sqlite3_column_int64(stmt, 7)),
                        pricedSold: Int(sqlite3_column_int64(stmt, 8)),
                        pricedGross: sqlite3_column_double(stmt, 9),
                        pricePendingShows: Int(sqlite3_column_int64(stmt, 10))
                    )
                }

                sqlite3_finalize(stmt)
                continuation.resume(returning: map)
            }
        }
    }

    func queryDailySalesSeries(
        filter: SQLAnalyticsQueryFilter,
        mode: DailySalesSeriesMode,
        maxSeries: Int = 5
    ) async -> [DailySalesSeriesPoint] {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(returning: [])
                    return
                }

                let (whereClause, bindings) = self.buildWhereClause(filter: filter, extraNonEmptyColumn: "date")
                let seriesExpr: String = {
                    switch mode {
                    case .total: return "'Total Sales'"
                    case .byMovie: return "movie"
                    case .byCinema: return "cinema"
                    }
                }()

                let sql = """
                SELECT
                    date,
                    \(seriesExpr) AS grp,
                    COALESCE(SUM(gross_npr), 0.0) AS gross_sum,
                    COALESCE(SUM(sold), 0) AS sold_sum,
                    COUNT(*) AS show_cnt
                FROM shows
                \(whereClause)
                GROUP BY date, grp
                ORDER BY date ASC, gross_sum DESC;
                """

                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    continuation.resume(returning: [])
                    return
                }

                self.applyBindings(bindings, to: stmt)

                var rawRows: [DailySalesSeriesPoint] = []
                var totalsBySeries: [String: Double] = [:]

                while sqlite3_step(stmt) == SQLITE_ROW {
                    let d = self.columnText(stmt, 0)
                    let grp = self.columnText(stmt, 1)
                    let label = grp.isEmpty ? "Unknown" : grp
                    let g = sqlite3_column_double(stmt, 2)
                    let s = Int(sqlite3_column_int64(stmt, 3))
                    let cnt = Int(sqlite3_column_int(stmt, 4))

                    rawRows.append(DailySalesSeriesPoint(
                        date: d,
                        series: label,
                        gross: g,
                        sold: s,
                        shows: cnt
                    ))
                    totalsBySeries[label, default: 0] += g
                }
                sqlite3_finalize(stmt)

                if mode == .total || totalsBySeries.count <= maxSeries {
                    continuation.resume(returning: rawRows)
                    return
                }

                let topNames = Set(
                    totalsBySeries.sorted { $0.value > $1.value }
                        .prefix(maxSeries)
                        .map(\.key)
                )

                var mergedByDate: [String: (gross: Double, sold: Int, shows: Int)] = [:]
                var kept: [DailySalesSeriesPoint] = []

                for row in rawRows {
                    if topNames.contains(row.series) {
                        kept.append(row)
                    } else {
                        var cur = mergedByDate[row.date] ?? (0, 0, 0)
                        cur.gross += row.gross
                        cur.sold += row.sold
                        cur.shows += row.shows
                        mergedByDate[row.date] = cur
                    }
                }

                for (d, agg) in mergedByDate.sorted(by: { $0.key < $1.key }) {
                    kept.append(DailySalesSeriesPoint(
                        date: d,
                        series: "Others",
                        gross: agg.gross,
                        sold: agg.sold,
                        shows: agg.shows
                    ))
                }

                continuation.resume(returning: kept.sorted {
                    if $0.date != $1.date { return $0.date < $1.date }
                    return $0.gross > $1.gross
                })
            }
        }
    }

    func queryShows(
        date: String? = nil,
        city: String = "ALL",
        cinema: String = "ALL",
        movie: String = "ALL",
        limit: Int? = nil
    ) async -> [ShowRecord] {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: [])
                    return
                }

                var filter = SQLAnalyticsQueryFilter()
                if let d = date, d != "ALL", !d.isEmpty {
                    filter.allowedDates = [d]
                }
                filter.city = city
                filter.cinema = cinema
                filter.movie = movie

                let (whereClause, bindings) = self.buildWhereClause(filter: filter)
                let rows = self.fetchShowsSync(whereSQL: whereClause, bindings: bindings, limit: limit)
                continuation.resume(returning: rows)
            }
        }
    }

    private func fetchShowsSync(whereSQL: String, bindings: [SQLBindValue], limit: Int?) -> [ShowRecord] {
        guard let db = db else { return [] }
        let hasLimit = (limit ?? 0) > 0
        let limitClause = hasLimit ? "\n LIMIT ?;" : ";"
        let sql = """
        SELECT
            ss_id, date, city, cinema, hall, movie, show_time,
            capacity, sold, boxoffice_sold, online_sold, other_sold,
            gross_npr, net_npr, boxoffice_gross, online_gross, occupancy_pct,
            ticket_prices, channel_breakdown, channel_counts_json, channel_gross_json,
            has_seat_snapshot, snapshot_saved_at, cinema_id, screen_id, seat_layout_id
        FROM shows
        \(whereSQL)
        ORDER BY date DESC, cinema ASC, hall ASC, show_time ASC\(limitClause)
        """

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            migrateShowsTableIfNeeded()
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return []
            }
        }

        let nextIdx = applyBindings(bindings, to: stmt)
        if hasLimit, let lim = limit {
            sqlite3_bind_int(stmt, nextIdx, Int32(lim))
        }

        let decoder = JSONDecoder()
        var records: [ShowRecord] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            let countsStr = columnText(stmt, 19)
            let grossStr = columnText(stmt, 20)
            let counts = (try? decoder.decode([String: Int].self, from: Data(countsStr.utf8))) ?? [:]
            let grossMap = (try? decoder.decode([String: Double].self, from: Data(grossStr.utf8))) ?? [:]

            records.append(ShowRecord(
                date: columnText(stmt, 1),
                ss_id: columnText(stmt, 0),
                cinema_id: columnText(stmt, 23),
                screen_id: columnText(stmt, 24),
                seat_layout_id: columnText(stmt, 25),
                is_new: false,
                city: columnText(stmt, 2),
                cinema: columnText(stmt, 3),
                hall: columnText(stmt, 4),
                movie: columnText(stmt, 5),
                format: "",
                show_time: columnText(stmt, 6),
                capacity: Int(sqlite3_column_int(stmt, 7)),
                sold: Int(sqlite3_column_int(stmt, 8)),
                boxoffice_sold: Int(sqlite3_column_int(stmt, 9)),
                online_sold: Int(sqlite3_column_int(stmt, 10)),
                other_sold: Int(sqlite3_column_int(stmt, 11)),
                boxoffice_gross: sqlite3_column_double(stmt, 14),
                online_gross: sqlite3_column_double(stmt, 15),
                channel_counts: counts,
                channel_gross: grossMap,
                channel_breakdown: columnText(stmt, 18),
                has_seat_snapshot: sqlite3_column_int(stmt, 21) == 1,
                snapshot_saved_at: columnText(stmt, 22),
                ticket_prices: columnText(stmt, 17),
                gross_npr: sqlite3_column_double(stmt, 12),
                net_npr: sqlite3_column_double(stmt, 13),
                occupancy_pct: sqlite3_column_double(stmt, 16),
                discovery_url: ""
            ))
        }

        sqlite3_finalize(stmt)
        return records
    }

    func queryDistinctValues() async -> (dates: [String], cities: [String], cinemasByCity: [String: [String]]) {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(returning: ([], [], [:]))
                    return
                }

                var dates: [String] = []
                var stmtD: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT DISTINCT date FROM shows WHERE date != '' ORDER BY date DESC;", -1, &stmtD, nil) == SQLITE_OK {
                    while sqlite3_step(stmtD) == SQLITE_ROW {
                        dates.append(self.columnText(stmtD, 0))
                    }
                }
                sqlite3_finalize(stmtD)

                var citiesSet = Set<String>()
                var cinemasByCity: [String: Set<String>] = [:]
                var stmtC: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT DISTINCT city, cinema FROM shows WHERE city != '' AND cinema != '';", -1, &stmtC, nil) == SQLITE_OK {
                    while sqlite3_step(stmtC) == SQLITE_ROW {
                        let c = self.columnText(stmtC, 0)
                        let cin = self.columnText(stmtC, 1)
                        citiesSet.insert(c)
                        cinemasByCity[c, default: []].insert(cin)
                    }
                }
                sqlite3_finalize(stmtC)

                let sortedMap = cinemasByCity.mapValues { Array($0).sorted() }
                continuation.resume(returning: (dates, Array(citiesSet).sorted(), sortedMap))
            }
        }
    }

    // MARK: - SQL Binding & Filter Helpers

    private enum SQLBindValue {
        case text(String)
        case int(Int)
    }

    private func buildWhereClause(
        filter: SQLAnalyticsQueryFilter,
        extraNonEmptyColumn: String? = nil
    ) -> (String, [SQLBindValue]) {
        var clauses: [String] = []
        var bindings: [SQLBindValue] = []

        if let col = extraNonEmptyColumn {
            clauses.append("\(col) != ''")
        }

        if let dates = filter.allowedDates {
            if dates.isEmpty {
                clauses.append("1 = 0")
            } else if dates.count == 1 {
                clauses.append("date = ?")
                bindings.append(.text(dates[0]))
            } else {
                let placeholders = Array(repeating: "?", count: dates.count).joined(separator: ", ")
                clauses.append("date IN (\(placeholders))")
                for d in dates {
                    bindings.append(.text(d))
                }
            }
        }

        if filter.city != "ALL" && !filter.city.isEmpty {
            clauses.append("city = ?")
            bindings.append(.text(filter.city))
        }

        if filter.cinema != "ALL" && !filter.cinema.isEmpty {
            clauses.append("cinema = ?")
            bindings.append(.text(filter.cinema))
        }

        if filter.movie != "ALL" && !filter.movie.isEmpty {
            clauses.append("movie = ?")
            bindings.append(.text(filter.movie))
        }

        if filter.slot != "ALL" && !filter.slot.isEmpty {
            clauses.append("slot_label = ?")
            bindings.append(.text(filter.slot))
        }

        if filter.dayNumber > 0 {
            clauses.append("movie_day_num = ?")
            bindings.append(.int(filter.dayNumber))
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        return (whereSQL, bindings)
    }

    @discardableResult
    private func applyBindings(_ bindings: [SQLBindValue], to stmt: OpaquePointer?) -> Int32 {
        var idx: Int32 = 1
        for b in bindings {
            switch b {
            case .text(let str):
                bindText(stmt, index: idx, value: str)
            case .int(let num):
                sqlite3_bind_int(stmt, idx, Int32(num))
            }
            idx += 1
        }
        return idx
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private static func classifySlot(timeStr: String) -> String {
        let mins = QFXHelpers.parseTimeMinutes(timeStr)
        if mins < 12 * 60 { return "Morning" }
        if mins < 16 * 60 { return "Matinee" }
        if mins < 20 * 60 { return "Evening" }
        return "Night"
    }
}