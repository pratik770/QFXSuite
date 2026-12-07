import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class QFXSQLiteIndex: @unchecked Sendable {
    static let shared = QFXSQLiteIndex()

    private let queue = DispatchQueue(label: "com.indradev.qfxsuite.sqlite", qos: .userInitiated)
    private var db: OpaquePointer?
    private var currentDBPath: String = ""

    private init() {}

    deinit {
        if let handle = db {
            sqlite3_close_v2(handle)
        }
    }

    // MARK: - Connection & Schema Setup (WAL Mode)
    private func openIfNeeded(dbURL: URL) -> OpaquePointer? {
        if let handle = db, currentDBPath == dbURL.path {
            return handle
        }
        if let old = db {
            sqlite3_close_v2(old)
            db = nil
        }

        try? FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbURL.path, &handle, flags, nil) == SQLITE_OK, let validDB = handle else {
            if let handle { sqlite3_close_v2(handle) }
            return nil
        }

        sqlite3_busy_timeout(validDB, 5000)
        execSQL(validDB, "PRAGMA journal_mode = WAL;")
        execSQL(validDB, "PRAGMA synchronous = NORMAL;")
        execSQL(validDB, "PRAGMA temp_store = MEMORY;")

        let createTableSQL = """
        CREATE TABLE IF NOT EXISTS shows (
            date TEXT NOT NULL,
            ss_id TEXT NOT NULL,
            cinema_id TEXT NOT NULL DEFAULT '',
            screen_id TEXT NOT NULL DEFAULT '',
            seat_layout_id TEXT NOT NULL DEFAULT '',
            is_new INTEGER NOT NULL DEFAULT 0,
            city TEXT NOT NULL DEFAULT 'Unknown',
            cinema TEXT NOT NULL DEFAULT 'Unknown',
            hall TEXT NOT NULL DEFAULT '',
            movie TEXT NOT NULL DEFAULT 'Unknown',
            format TEXT NOT NULL DEFAULT '',
            show_time TEXT NOT NULL DEFAULT '',
            capacity INTEGER NOT NULL DEFAULT 0,
            sold INTEGER NOT NULL DEFAULT 0,
            boxoffice_sold INTEGER NOT NULL DEFAULT 0,
            online_sold INTEGER NOT NULL DEFAULT 0,
            other_sold INTEGER NOT NULL DEFAULT 0,
            boxoffice_gross REAL NOT NULL DEFAULT 0.0,
            online_gross REAL NOT NULL DEFAULT 0.0,
            channel_counts_json TEXT NOT NULL DEFAULT '{}',
            channel_gross_json TEXT NOT NULL DEFAULT '{}',
            channel_breakdown TEXT NOT NULL DEFAULT '',
            has_seat_snapshot INTEGER NOT NULL DEFAULT 0,
            snapshot_saved_at TEXT NOT NULL DEFAULT '',
            ticket_prices TEXT NOT NULL DEFAULT '',
            gross_npr REAL NOT NULL DEFAULT 0.0,
            net_npr REAL NOT NULL DEFAULT 0.0,
            occupancy_pct REAL NOT NULL DEFAULT 0.0,
            discovery_url TEXT NOT NULL DEFAULT '',
            PRIMARY KEY (date, ss_id)
        );
        """
        execSQL(validDB, createTableSQL)

        ensureColumnExists(validDB, table: "shows", column: "cinema_id", definition: "TEXT NOT NULL DEFAULT ''")
        ensureColumnExists(validDB, table: "shows", column: "screen_id", definition: "TEXT NOT NULL DEFAULT ''")
        ensureColumnExists(validDB, table: "shows", column: "seat_layout_id", definition: "TEXT NOT NULL DEFAULT ''")

        execSQL(validDB, "CREATE INDEX IF NOT EXISTS idx_shows_date_city_cinema ON shows (date, city, cinema);")
        execSQL(validDB, "CREATE INDEX IF NOT EXISTS idx_shows_movie_date ON shows (movie, date);")
        execSQL(validDB, "CREATE INDEX IF NOT EXISTS idx_shows_ssid ON shows (ss_id);")
        execSQL(validDB, "CREATE INDEX IF NOT EXISTS idx_shows_ids ON shows (cinema_id, screen_id, seat_layout_id);")

        db = validDB
        currentDBPath = dbURL.path
        return validDB
    }

    private func execSQL(_ handle: OpaquePointer, _ sql: String) {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &errMsg) != SQLITE_OK {
            if let errMsg { sqlite3_free(errMsg) }
        }
    }

    private func ensureColumnExists(_ handle: OpaquePointer, table: String, column: String, definition: String) {
        var stmt: OpaquePointer?
        var exists = false
        if sqlite3_prepare_v2(handle, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cName = sqlite3_column_text(stmt, 1), String(cString: cName) == column {
                    exists = true
                    break
                }
            }
        }
        sqlite3_finalize(stmt)
        if !exists {
            execSQL(handle, "ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    // MARK: - Transactional Batch Upsert
    func upsertShows(_ records: [ShowRecord], dbURL: URL) {
        guard !records.isEmpty else { return }
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return }
            execSQL(handle, "BEGIN IMMEDIATE TRANSACTION;")

            let sql = """
            INSERT INTO shows (
                date, ss_id, cinema_id, screen_id, seat_layout_id,
                is_new, city, cinema, hall, movie, format, show_time,
                capacity, sold, boxoffice_sold, online_sold, other_sold,
                boxoffice_gross, online_gross, channel_counts_json, channel_gross_json,
                channel_breakdown, has_seat_snapshot, snapshot_saved_at,
                ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
            ) VALUES (
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?,
                ?, ?, ?,
                ?, ?, ?, ?, ?
            )
            ON CONFLICT(date, ss_id) DO UPDATE SET
                cinema_id = CASE WHEN excluded.cinema_id != '' THEN excluded.cinema_id ELSE shows.cinema_id END,
                screen_id = CASE WHEN excluded.screen_id != '' THEN excluded.screen_id ELSE shows.screen_id END,
                seat_layout_id = CASE WHEN excluded.seat_layout_id != '' THEN excluded.seat_layout_id ELSE shows.seat_layout_id END,
                is_new = excluded.is_new,
                city = excluded.city,
                cinema = excluded.cinema,
                hall = excluded.hall,
                movie = excluded.movie,
                format = CASE WHEN excluded.format != '' THEN excluded.format ELSE shows.format END,
                show_time = CASE WHEN excluded.show_time != '' THEN excluded.show_time ELSE shows.show_time END,
                capacity = MAX(excluded.capacity, shows.capacity),
                sold = excluded.sold,
                boxoffice_sold = excluded.boxoffice_sold,
                online_sold = excluded.online_sold,
                other_sold = excluded.other_sold,
                boxoffice_gross = excluded.boxoffice_gross,
                online_gross = excluded.online_gross,
                channel_counts_json = excluded.channel_counts_json,
                channel_gross_json = excluded.channel_gross_json,
                channel_breakdown = excluded.channel_breakdown,
                has_seat_snapshot = MAX(excluded.has_seat_snapshot, shows.has_seat_snapshot),
                snapshot_saved_at = CASE WHEN excluded.snapshot_saved_at != '' THEN excluded.snapshot_saved_at ELSE shows.snapshot_saved_at END,
                ticket_prices = CASE WHEN excluded.ticket_prices != '' THEN excluded.ticket_prices ELSE shows.ticket_prices END,
                gross_npr = excluded.gross_npr,
                net_npr = excluded.net_npr,
                occupancy_pct = excluded.occupancy_pct,
                discovery_url = CASE WHEN excluded.discovery_url != '' THEN excluded.discovery_url ELSE shows.discovery_url END;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
                execSQL(handle, "ROLLBACK;")
                return
            }

            let encoder = JSONEncoder()

            for r in records {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)

                let countsJSON = (try? String(data: encoder.encode(r.channel_counts), encoding: .utf8)) ?? "{}"
                let grossJSON = (try? String(data: encoder.encode(r.channel_gross), encoding: .utf8)) ?? "{}"

                bindText(statement, index: 1, value: r.date)
                bindText(statement, index: 2, value: r.ss_id)
                bindText(statement, index: 3, value: r.cinema_id)
                bindText(statement, index: 4, value: r.screen_id)
                bindText(statement, index: 5, value: r.seat_layout_id)
                sqlite3_bind_int(statement, 6, r.is_new ? 1 : 0)
                bindText(statement, index: 7, value: r.city)
                bindText(statement, index: 8, value: r.cinema)
                bindText(statement, index: 9, value: r.hall)
                bindText(statement, index: 10, value: r.movie)
                bindText(statement, index: 11, value: r.format)
                bindText(statement, index: 12, value: r.show_time)
                sqlite3_bind_int(statement, 13, Int32(r.capacity))
                sqlite3_bind_int(statement, 14, Int32(r.sold))
                sqlite3_bind_int(statement, 15, Int32(r.boxoffice_sold))
                sqlite3_bind_int(statement, 16, Int32(r.online_sold))
                sqlite3_bind_int(statement, 17, Int32(r.other_sold))
                sqlite3_bind_double(statement, 18, r.boxoffice_gross)
                sqlite3_bind_double(statement, 19, r.online_gross)
                bindText(statement, index: 20, value: countsJSON)
                bindText(statement, index: 21, value: grossJSON)
                bindText(statement, index: 22, value: r.channel_breakdown)
                sqlite3_bind_int(statement, 23, r.has_seat_snapshot ? 1 : 0)
                bindText(statement, index: 24, value: r.snapshot_saved_at)
                bindText(statement, index: 25, value: r.ticket_prices)
                sqlite3_bind_double(statement, 26, r.gross_npr)
                sqlite3_bind_double(statement, 27, r.net_npr)
                sqlite3_bind_double(statement, 28, r.occupancy_pct)
                bindText(statement, index: 29, value: r.discovery_url)

                sqlite3_step(statement)
            }

            sqlite3_finalize(statement)
            execSQL(handle, "COMMIT;")
        }
    }

    func markSnapshotsAvailable(forSSIDs ssids: Set<String>, dbURL: URL) {
        guard !ssids.isEmpty else { return }
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return }
            execSQL(handle, "BEGIN IMMEDIATE TRANSACTION;")
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "UPDATE shows SET has_seat_snapshot = 1 WHERE ss_id = ?;", -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
                for sid in ssids {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    bindText(statement, index: 1, value: sid)
                    sqlite3_step(statement)
                }
                sqlite3_finalize(statement)
            }
            execSQL(handle, "COMMIT;")
        }
    }

    // MARK: - Fast Indexed Queries (600+ Day Scale)
    func rowCount(dbURL: URL) -> Int {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return 0 }
            var stmt: OpaquePointer?
            var count = 0
            if sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM shows;", -1, &stmt, nil) == SQLITE_OK {
                if sqlite3_step(stmt) == SQLITE_ROW {
                    count = Int(sqlite3_column_int64(stmt, 0))
                }
            }
            sqlite3_finalize(stmt)
            return count
        }
    }

    func fetchDistinctDates(dbURL: URL) -> Set<String> {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return [] }
            var stmt: OpaquePointer?
            var dates = Set<String>()
            if sqlite3_prepare_v2(handle, "SELECT DISTINCT date FROM shows WHERE date != '';", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let txt = sqlite3_column_text(stmt, 0) {
                        dates.insert(String(cString: txt))
                    }
                }
            }
            sqlite3_finalize(stmt)
            return dates
        }
    }

    func fetchRecentWindowStartDate(days: Int, dbURL: URL) -> String? {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return nil }
            let sql = "SELECT date FROM (SELECT DISTINCT date FROM shows WHERE date != '' ORDER BY date DESC LIMIT ?) ORDER BY date ASC LIMIT 1;"
            var stmt: OpaquePointer?
            var result: String?
            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int(stmt, 1, Int32(max(1, days)))
                if sqlite3_step(stmt) == SQLITE_ROW, let txt = sqlite3_column_text(stmt, 0) {
                    result = String(cString: txt)
                }
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func fetchShowsSince(minDate: String, dbURL: URL) -> [ShowRecord] {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return [] }
            let sql = """
            SELECT
                date, ss_id, cinema_id, screen_id, seat_layout_id,
                is_new, city, cinema, hall, movie, format, show_time,
                capacity, sold, boxoffice_sold, online_sold, other_sold,
                boxoffice_gross, online_gross, channel_counts_json, channel_gross_json,
                channel_breakdown, has_seat_snapshot, snapshot_saved_at,
                ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
            FROM shows
            WHERE date >= ?
            ORDER BY date DESC, cinema ASC, hall ASC, show_time ASC;
            """
            var stmt: OpaquePointer?
            var results: [ShowRecord] = []
            let decoder = JSONDecoder()

            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
                bindText(statement, index: 1, value: minDate)
                while sqlite3_step(statement) == SQLITE_ROW {
                    results.append(decodeRow(statement, decoder: decoder))
                }
                sqlite3_finalize(statement)
            }
            return results
        }
    }

    func fetchShowsList(forDate date: String, dbURL: URL) -> [ShowRecord] {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return [] }
            let sql = """
            SELECT
                date, ss_id, cinema_id, screen_id, seat_layout_id,
                is_new, city, cinema, hall, movie, format, show_time,
                capacity, sold, boxoffice_sold, online_sold, other_sold,
                boxoffice_gross, online_gross, channel_counts_json, channel_gross_json,
                channel_breakdown, has_seat_snapshot, snapshot_saved_at,
                ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
            FROM shows
            WHERE date = ?
            ORDER BY cinema ASC, hall ASC, show_time ASC;
            """
            var stmt: OpaquePointer?
            var results: [ShowRecord] = []
            let decoder = JSONDecoder()

            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
                bindText(statement, index: 1, value: date)
                while sqlite3_step(statement) == SQLITE_ROW {
                    results.append(decodeRow(statement, decoder: decoder))
                }
                sqlite3_finalize(statement)
            }
            return results
        }
    }

    func searchShows(query: String, city: String, movie: String, limit: Int = 2500, dbURL: URL) -> [ShowRecord] {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return [] }
            var clauses: [String] = []
            var params: [String] = []

            if city != "ALL" && !city.isEmpty {
                clauses.append("city = ?")
                params.append(city)
            }
            if movie != "ALL" && !movie.isEmpty {
                clauses.append("movie = ?")
                params.append(movie)
            }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let pat = "%\(trimmed)%"
                clauses.append("(movie LIKE ? OR cinema LIKE ? OR hall LIKE ? OR city LIKE ? OR ss_id LIKE ? OR cinema_id LIKE ? OR show_time LIKE ? OR channel_breakdown LIKE ?)")
                for _ in 0..<8 { params.append(pat) }
            }

            let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            let sql = """
            SELECT
                date, ss_id, cinema_id, screen_id, seat_layout_id,
                is_new, city, cinema, hall, movie, format, show_time,
                capacity, sold, boxoffice_sold, online_sold, other_sold,
                boxoffice_gross, online_gross, channel_counts_json, channel_gross_json,
                channel_breakdown, has_seat_snapshot, snapshot_saved_at,
                ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
            FROM shows
            \(whereClause)
            ORDER BY date DESC, cinema ASC, hall ASC, show_time ASC
            LIMIT ?;
            """

            var stmt: OpaquePointer?
            var results: [ShowRecord] = []
            let decoder = JSONDecoder()

            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
                for (i, val) in params.enumerated() {
                    bindText(statement, index: Int32(i + 1), value: val)
                }
                sqlite3_bind_int(statement, Int32(params.count + 1), Int32(limit))
                while sqlite3_step(statement) == SQLITE_ROW {
                    results.append(decodeRow(statement, decoder: decoder))
                }
                sqlite3_finalize(statement)
            }
            return results
        }
    }

    func fetchAllShows(dbURL: URL) -> [ShowRecord] {
        queue.sync {
            guard let handle = openIfNeeded(dbURL: dbURL) else { return [] }
            let sql = """
            SELECT
                date, ss_id, cinema_id, screen_id, seat_layout_id,
                is_new, city, cinema, hall, movie, format, show_time,
                capacity, sold, boxoffice_sold, online_sold, other_sold,
                boxoffice_gross, online_gross, channel_counts_json, channel_gross_json,
                channel_breakdown, has_seat_snapshot, snapshot_saved_at,
                ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
            FROM shows
            ORDER BY date DESC, cinema ASC, hall ASC, show_time ASC;
            """
            var stmt: OpaquePointer?
            var results: [ShowRecord] = []
            let decoder = JSONDecoder()

            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
                while sqlite3_step(statement) == SQLITE_ROW {
                    results.append(decodeRow(statement, decoder: decoder))
                }
                sqlite3_finalize(statement)
            }
            return results
        }
    }

    func fetchShows(forDate date: String, dbURL: URL) -> [String: ShowRecord] {
        let list = fetchShowsList(forDate: date, dbURL: dbURL)
        var map: [String: ShowRecord] = [:]
        map.reserveCapacity(list.count)
        for item in list {
            map[item.ss_id] = item
        }
        return map
    }

    func rebuildFromStateDirectory(stateRoot: URL, seatRoot: URL, dbURL: URL) {
        let fm = FileManager.default
        var batch: [ShowRecord] = []

        if let files = try? fm.contentsOfDirectory(at: stateRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let decoder = JSONDecoder()
            for fileURL in files where fileURL.pathExtension.lowercased() == "json" {
                guard let data = try? Data(contentsOf: fileURL),
                      let dict = try? decoder.decode([String: ShowRecord].self, from: data) else { continue }
                batch.append(contentsOf: dict.values)
                if batch.count >= 2500 {
                    upsertShows(batch, dbURL: dbURL)
                    batch.removeAll(keepingCapacity: true)
                }
            }
        }

        if !batch.isEmpty {
            upsertShows(batch, dbURL: dbURL)
        }

        var snapshotSSIDs = Set<String>()
        if fm.fileExists(atPath: seatRoot.path),
           let seatEnum = fm.enumerator(at: seatRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            while let fileURL = seatEnum.nextObject() as? URL {
                guard fileURL.pathExtension.lowercased() == "json" else { continue }
                let baseName = fileURL.deletingPathExtension().lastPathComponent
                if let openP = baseName.firstIndex(of: "("),
                   let closeP = baseName[openP...].firstIndex(of: ")") {
                    let sid = String(baseName[baseName.index(after: openP)..<closeP]).trimmingCharacters(in: .whitespaces)
                    if !sid.isEmpty {
                        snapshotSSIDs.insert(sid)
                    }
                }
            }
        }
        if !snapshotSSIDs.isEmpty {
            markSnapshotsAvailable(forSSIDs: snapshotSSIDs, dbURL: dbURL)
        }
    }

    private func decodeRow(_ statement: OpaquePointer, decoder: JSONDecoder) -> ShowRecord {
        let countsStr = colText(statement, 19)
        let grossStr = colText(statement, 20)
        let chCounts = (try? decoder.decode([String: Int].self, from: Data(countsStr.utf8))) ?? [:]
        let chGross = (try? decoder.decode([String: Double].self, from: Data(grossStr.utf8))) ?? [:]

        return ShowRecord(
            date: colText(statement, 0),
            ss_id: colText(statement, 1),
            cinema_id: colText(statement, 2),
            screen_id: colText(statement, 3),
            seat_layout_id: colText(statement, 4),
            is_new: sqlite3_column_int(statement, 5) != 0,
            city: colText(statement, 6),
            cinema: colText(statement, 7),
            hall: colText(statement, 8),
            movie: colText(statement, 9),
            format: colText(statement, 10),
            show_time: colText(statement, 11),
            capacity: Int(sqlite3_column_int(statement, 12)),
            sold: Int(sqlite3_column_int(statement, 13)),
            boxoffice_sold: Int(sqlite3_column_int(statement, 14)),
            online_sold: Int(sqlite3_column_int(statement, 15)),
            other_sold: Int(sqlite3_column_int(statement, 16)),
            boxoffice_gross: sqlite3_column_double(statement, 17),
            online_gross: sqlite3_column_double(statement, 18),
            channel_counts: chCounts,
            channel_gross: chGross,
            channel_breakdown: colText(statement, 21),
            has_seat_snapshot: sqlite3_column_int(statement, 22) != 0,
            snapshot_saved_at: colText(statement, 23),
            ticket_prices: colText(statement, 24),
            gross_npr: sqlite3_column_double(statement, 25),
            net_npr: sqlite3_column_double(statement, 26),
            occupancy_pct: sqlite3_column_double(statement, 27),
            discovery_url: colText(statement, 28)
        )
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }

    private func colText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }
}