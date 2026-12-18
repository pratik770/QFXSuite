import Foundation
import Compression

struct CanonicalCinema: Codable, Hashable {
    let cinema_id: String
    let name: String
    let city: String
}

struct PortArchiveStats: Sendable {
    let scannedFiles: Int
    let importedShows: Int
    let skippedDuplicates: Int
    let distinctDates: Int
    let newBlueprints: Int
    let elapsedSeconds: Double
}

@MainActor
final class QFXStorage: ObservableObject {
    static let shared = QFXStorage()

    /// Number of most-recent days held in RAM at startup so 600+ days never exceed iOS memory limits.
    static let inMemoryWindowDays = 1000

    @Published var cachedShowsList: [ShowRecord] = []
    @Published var availableDates: Set<String> = []
    @Published var totalIndexedShowCount: Int = 0
    @Published var windowStartDate: String = ""

    private var isMemoryLoaded = false
    private var cinemaMasterMap: [String: CanonicalCinema] = [:]
    private var nameToCinemaIdMap: [String: String] = [:]
    private var onDemandDateCache: [String: [ShowRecord]] = [:]

    private init() {
        loadCinemaDirectoryFromDisk()
    }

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

    var sqliteDBURL: URL {
        suiteRootURL.appendingPathComponent("qfx_index.sqlite")
    }

    private var cinemaMasterURL: URL {
        suiteRootURL.appendingPathComponent("cinemas_master.json")
    }

    // MARK: - Authoritative Venue & City Normalization Table (Aligned with QFX Website's 9 Cities)
    nonisolated static let canonicalVenueRules: [String: (cinema: String, city: String)] = [
        // Kathmandu Valley -> All grouped under "Kathmandu" to match qfxcinemas.com
        "qfx civil": ("Civil Mall", "Kathmandu"),
        "civil mall": ("Civil Mall", "Kathmandu"),
        "qfx civil mall": ("Civil Mall", "Kathmandu"),

        "qfx labim": ("Labim Mall", "Kathmandu"),
        "labim mall": ("Labim Mall", "Kathmandu"),
        "qfx labim mall": ("Labim Mall", "Kathmandu"),

        "qfx chhaya": ("Chhaya Center", "Kathmandu"),
        "chhaya center": ("Chhaya Center", "Kathmandu"),
        "qfx chhaya center": ("Chhaya Center", "Kathmandu"),

        "qfx durbar": ("Durbar Cinemax", "Kathmandu"),
        "durbar cinemax": ("Durbar Cinemax", "Kathmandu"),
        "qfx durbar cinemax": ("Durbar Cinemax", "Kathmandu"),

        "qfx rising": ("Rising Mall", "Kathmandu"),
        "rising mall": ("Rising Mall", "Kathmandu"),
        "qfx rising mall": ("Rising Mall", "Kathmandu"),

        "qfx city square": ("City Square Mall", "Kathmandu"),
        "city square mall": ("City Square Mall", "Kathmandu"),
        "qfx city square mall": ("City Square Mall", "Kathmandu"),

        "bhaktapur": ("QFX Bhaktapur", "Kathmandu"),
        "qfx bhaktapur": ("QFX Bhaktapur", "Kathmandu"),
        "bhatbhateni bhaktapur": ("QFX Bhaktapur", "Kathmandu"),

        "guna cinema": ("Guna Cinema", "Kathmandu"),
        "qfx guna": ("Guna Cinema", "Kathmandu"),
        "qfx guna cinema": ("Guna Cinema", "Kathmandu"),

        // Outside Kathmandu Valley (8 Cities)
        "jalma": ("Jalma", "Narayangarh"),
        "qfx jalma": ("Jalma", "Narayangarh"),

        "cg mall": ("CG Mall", "Narayangarh"),
        "cg landmark": ("CG Mall", "Narayangarh"),
        "qfx cg landmark": ("CG Mall", "Narayangarh"),

        "trade mall": ("Trade Mall", "Pokhara"),
        "qfx trade mall": ("Trade Mall", "Pokhara"),

        "skyline mall": ("Skyline Mall", "Birgunj"),
        "qfx skyline mall": ("Skyline Mall", "Birgunj"),

        "butwal": ("Bhatbhateni Butwal", "Butwal"),
        "qfx butwal": ("Bhatbhateni Butwal", "Butwal"),
        "bhatbhateni butwal": ("Bhatbhateni Butwal", "Butwal"),

        "bageshwori": ("Bageshwori", "Nepalgunj"),
        "qfx bageshwori": ("Bageshwori", "Nepalgunj"),

        "one stop": ("One Stop Mall", "Birtamode"),
        "one stop mall": ("One Stop Mall", "Birtamode"),
        "qfx one stop": ("One Stop Mall", "Birtamode"),

        "damauli": ("Apex Mall", "Damauli"),
        "apex mall": ("Apex Mall", "Damauli"),
        "qfx damauli": ("Apex Mall", "Damauli"),

        "cineflix": ("Cineflix", "Itahari"),
        "qfx cineflix": ("Cineflix", "Itahari"),

        "biratnagar": ("QFX Biratnagar", "Biratnagar"),
        "qfx biratnagar": ("QFX Biratnagar", "Biratnagar"),

        "cineplex": ("Cineplex", "Pokhara"),
        "qfx cineplex": ("Cineplex", "Pokhara")
    ]

    nonisolated static func normalizeAliasKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    nonisolated static func normalizeVenuePair(rawCinema: String, rawCity: String) -> (cinema: String, city: String) {
        let cleanName = rawCinema.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCity = rawCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let normKey = normalizeAliasKey(cleanName)
        let strippedKey = normKey.replacingOccurrences(of: "qfx ", with: "").trimmingCharacters(in: .whitespaces)
        if let rule = canonicalVenueRules[normKey] ?? canonicalVenueRules[strippedKey] {
            return rule
        }
        return (
            cleanName.isEmpty ? "Unknown" : cleanName,
            cleanCity.isEmpty ? "Unknown" : cleanCity
        )
    }

    private func loadCinemaDirectoryFromDisk() {
        guard let data = try? Data(contentsOf: cinemaMasterURL),
              let saved = try? JSONDecoder().decode([String: CanonicalCinema].self, from: data) else {
            return
        }
        cinemaMasterMap = saved
        rebuildReverseAliasMap()
    }

    private func rebuildReverseAliasMap() {
        var rev: [String: String] = [:]
        for (cid, entry) in cinemaMasterMap {
            let normFull = Self.normalizeAliasKey(entry.name)
            if !normFull.isEmpty {
                rev[normFull] = cid
            }
            let stripped = normFull.replacingOccurrences(of: "qfx ", with: "").trimmingCharacters(in: .whitespaces)
            if !stripped.isEmpty {
                rev[stripped] = cid
            }
        }
        nameToCinemaIdMap = rev
    }

    func updateCinemaDirectory(_ entries: [CanonicalCinema]) {
        guard !entries.isEmpty else { return }
        var changed = false
        for item in entries {
            let cid = item.cinema_id.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawCity = item.city.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cid.isEmpty, !rawName.isEmpty else { continue }

            let key = Self.normalizeAliasKey(rawName)
            let canonicalPair = Self.canonicalVenueRules[key]
            let finalName = canonicalPair?.cinema ?? rawName
            let finalCity = canonicalPair?.city ?? (rawCity.isEmpty ? (cinemaMasterMap[cid]?.city ?? "Unknown") : rawCity)

            let updated = CanonicalCinema(cinema_id: cid, name: finalName, city: finalCity)
            if cinemaMasterMap[cid] != updated {
                cinemaMasterMap[cid] = updated
                changed = true
            }
        }
        if changed {
            rebuildReverseAliasMap()
            try? atomicWriteJSON(cinemaMasterMap, to: cinemaMasterURL)
        }
    }

    func canonicalCinema(cinemaId: String, rawCinema: String, rawCity: String) -> (cinemaId: String, cinema: String, city: String) {
        let cleanCid = cinemaId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = rawCinema.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCity = rawCity.trimmingCharacters(in: .whitespacesAndNewlines)

        let normNameKey = Self.normalizeAliasKey(cleanName)
        let strippedNameKey = normNameKey.replacingOccurrences(of: "qfx ", with: "").trimmingCharacters(in: .whitespaces)

        if let rule = Self.canonicalVenueRules[normNameKey] ?? Self.canonicalVenueRules[strippedNameKey] {
            let ruleKey = Self.normalizeAliasKey(rule.cinema)
            let inferredCid = !cleanCid.isEmpty
                ? cleanCid
                : (nameToCinemaIdMap[ruleKey] ?? nameToCinemaIdMap[normNameKey] ?? nameToCinemaIdMap[strippedNameKey] ?? "")
            return (inferredCid, rule.cinema, rule.city)
        }

        if !cleanCid.isEmpty, let master = cinemaMasterMap[cleanCid] {
            let masterKey = Self.normalizeAliasKey(master.name)
            if let rule = Self.canonicalVenueRules[masterKey] {
                return (cleanCid, rule.cinema, rule.city)
            }
            let cityOut = (!master.city.isEmpty && master.city != "Unknown")
                ? master.city
                : (cleanCity.isEmpty ? "Unknown" : cleanCity)
            return (cleanCid, master.name, cityOut)
        }

        if let matchedCid = nameToCinemaIdMap[normNameKey] ?? nameToCinemaIdMap[strippedNameKey],
           let master = cinemaMasterMap[matchedCid] {
            let cityOut = (!master.city.isEmpty && master.city != "Unknown")
                ? master.city
                : (cleanCity.isEmpty ? "Unknown" : cleanCity)
            return (matchedCid, master.name, cityOut)
        }

        return (
            cleanCid,
            cleanName.isEmpty ? "Unknown" : cleanName,
            cleanCity.isEmpty ? "Unknown" : cleanCity
        )
    }

    func normalizeShowRecord(_ record: ShowRecord) -> ShowRecord {
        var copy = record
        let resolved = canonicalCinema(
            cinemaId: record.cinema_id,
            rawCinema: record.cinema,
            rawCity: record.city
        )
        copy.cinema_id = resolved.cinemaId
        copy.cinema = resolved.cinema
        copy.city = resolved.city
        return copy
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
        let fm = FileManager.default
        let folderName = QFXConfig.exportSubdirs[category] ?? category
        let dir = suiteRootURL.appendingPathComponent(folderName, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(filename)
    }

    func seatLayoutURL(for show: ShowRecord) -> URL {
        let fm = FileManager.default
        let normalized = normalizeShowRecord(show)
        let baseDir = suiteRootURL.appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)
        let dateSeg = QFXHelpers.sanitizeSegment(normalized.date, fallback: QFXHelpers.todayString())
        let citySeg = QFXHelpers.sanitizeSegment(normalized.city, fallback: "Unknown")
        let cinemaSeg = QFXHelpers.sanitizeSegment(normalized.cinema, fallback: "Unknown")
        let hallSeg = QFXHelpers.sanitizeSegment(normalized.hall, fallback: "Hall")
        let timeSeg = QFXHelpers.sanitizeSegment(normalized.show_time, fallback: "00-00", isTime: true)
        let movieSeg = QFXHelpers.sanitizeSegment(normalized.movie, fallback: "Movie")

        let dir = baseDir
            .appendingPathComponent(dateSeg, isDirectory: true)
            .appendingPathComponent(citySeg, isDirectory: true)
            .appendingPathComponent(cinemaSeg, isDirectory: true)
            .appendingPathComponent(hallSeg, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(timeSeg)(\(normalized.ss_id))_\(movieSeg).json")
    }

    // MARK: - Pure Geometry Hall Blueprint + Tier-Level Show Pricing
    func resolvedLayoutKey(for show: ShowRecord) -> String? {
        let slid = show.seat_layout_id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !slid.isEmpty {
            return "sl_\(QFXHelpers.sanitizeSegment(slid, fallback: slid))"
        }
        let cid = show.cinema_id.trimmingCharacters(in: .whitespacesAndNewlines)
        let sid = show.screen_id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cid.isEmpty && !sid.isEmpty {
            return "c\(QFXHelpers.sanitizeSegment(cid, fallback: cid))_s\(QFXHelpers.sanitizeSegment(sid, fallback: sid))"
        }
        return nil
    }

    func hallBlueprintURL(layoutKey: String) -> URL {
        exportURL(category: "hall_layouts", filename: "layout_\(layoutKey).json")
    }

    func buildDeduplicatedSeatLayoutFile(for show: ShowRecord, snapshot: [SeatItem]) -> SeatLayoutFile {
        let normShow = normalizeShowRecord(show)
        var priceFreqByTier: [String: [Double: Int]] = [:]
        var netFreqByTier: [String: [Double: Int]] = [:]

        for item in snapshot {
            if item.price > 0 {
                priceFreqByTier[item.tier, default: [:]][item.price, default: 0] += 1
            }
            if item.net > 0 {
                netFreqByTier[item.tier, default: [:]][item.net, default: 0] += 1
            }
        }

        var showTierPrices: [String: Double] = [:]
        for (tier, counts) in priceFreqByTier {
            if let best = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key })?.key {
                showTierPrices[tier] = best
            }
        }

        var showTierNets: [String: Double] = [:]
        for (tier, counts) in netFreqByTier {
            if let best = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key })?.key {
                showTierNets[tier] = best
            }
        }

        guard let layoutKey = resolvedLayoutKey(for: normShow), !snapshot.isEmpty else {
            return SeatLayoutFile(
                ss_id: normShow.ss_id,
                cinema_id: normShow.cinema_id,
                screen_id: normShow.screen_id,
                seat_layout_id: normShow.seat_layout_id,
                layout_ref: "",
                date: normShow.date,
                city: normShow.city,
                cinema: normShow.cinema,
                hall: normShow.hall,
                movie: normShow.movie,
                format: normShow.format,
                show_time: normShow.show_time,
                capacity: normShow.capacity,
                sold: normShow.sold,
                boxoffice_sold: normShow.boxoffice_sold,
                online_sold: normShow.online_sold,
                gross_npr: normShow.gross_npr,
                net_npr: normShow.net_npr,
                tier_prices: showTierPrices,
                tier_nets: showTierNets,
                channel_counts: normShow.channel_counts,
                channel_breakdown: normShow.channel_breakdown,
                snapshot_saved_at: normShow.snapshot_saved_at,
                seat_states: [],
                seat_snapshot: snapshot
            )
        }

        let bpURL = hallBlueprintURL(layoutKey: layoutKey)
        var shouldWriteBlueprint = true
        if let existingData = try? Data(contentsOf: bpURL),
           let existingBP = try? JSONDecoder().decode(HallLayoutBlueprint.self, from: existingData),
           existingBP.capacity == snapshot.count {
            shouldWriteBlueprint = false
        }

        if shouldWriteBlueprint {
            let templates = snapshot.map { item in
                HallSeatTemplate(
                    seat: item.seat,
                    row: item.row,
                    col: item.col,
                    tier: item.tier
                )
            }
            let blueprint = HallLayoutBlueprint(
                layout_key: layoutKey,
                seat_layout_id: normShow.seat_layout_id,
                cinema_id: normShow.cinema_id,
                screen_id: normShow.screen_id,
                city: normShow.city,
                cinema: normShow.cinema,
                hall: normShow.hall,
                capacity: snapshot.count,
                updated_at: normShow.snapshot_saved_at.isEmpty ? ISO8601DateFormatter().string(from: Date()) : normShow.snapshot_saved_at,
                seats: templates
            )
            try? atomicWriteJSON(blueprint, to: bpURL)
        }

        var compactStates: [CompactSeatState] = []
        for item in snapshot {
            let tierDefaultPrice = showTierPrices[item.tier] ?? 0
            let tierDefaultNet = showTierNets[item.tier] ?? 0
            let priceDiffers = abs(tierDefaultPrice - item.price) > 0.01
            let netDiffers = abs(tierDefaultNet - item.net) > 0.01

            if item.sold || item.hold || priceDiffers || netDiffers {
                compactStates.append(CompactSeatState(
                    seat: item.seat,
                    sold: item.sold,
                    hold: item.hold,
                    status: item.status,
                    channel: item.channel,
                    channel_id: item.channel_id,
                    group: item.group,
                    price: priceDiffers ? item.price : nil,
                    net: netDiffers ? item.net : nil
                ))
            }
        }

        return SeatLayoutFile(
            ss_id: normShow.ss_id,
            cinema_id: normShow.cinema_id,
            screen_id: normShow.screen_id,
            seat_layout_id: normShow.seat_layout_id,
            layout_ref: layoutKey,
            date: normShow.date,
            city: normShow.city,
            cinema: normShow.cinema,
            hall: normShow.hall,
            movie: normShow.movie,
            format: normShow.format,
            show_time: normShow.show_time,
            capacity: normShow.capacity,
            sold: normShow.sold,
            boxoffice_sold: normShow.boxoffice_sold,
            online_sold: normShow.online_sold,
            gross_npr: normShow.gross_npr,
            net_npr: normShow.net_npr,
            tier_prices: showTierPrices,
            tier_nets: showTierNets,
            channel_counts: normShow.channel_counts,
            channel_breakdown: normShow.channel_breakdown,
            snapshot_saved_at: normShow.snapshot_saved_at,
            seat_states: compactStates,
            seat_snapshot: []
        )
    }

    func hydrateSeats(from file: SeatLayoutFile) -> [SeatItem] {
        if !file.seat_snapshot.isEmpty {
            return file.seat_snapshot
        }

        let key: String = {
            if !file.layout_ref.isEmpty { return file.layout_ref }
            if !file.seat_layout_id.isEmpty {
                return "sl_\(QFXHelpers.sanitizeSegment(file.seat_layout_id, fallback: file.seat_layout_id))"
            }
            if !file.cinema_id.isEmpty && !file.screen_id.isEmpty {
                return "c\(QFXHelpers.sanitizeSegment(file.cinema_id, fallback: file.cinema_id))_s\(QFXHelpers.sanitizeSegment(file.screen_id, fallback: file.screen_id))"
            }
            return ""
        }()

        guard !key.isEmpty,
              let bpData = try? Data(contentsOf: hallBlueprintURL(layoutKey: key)),
              let blueprint = try? JSONDecoder().decode(HallLayoutBlueprint.self, from: bpData) else {
            return []
        }

        var stateBySeat: [String: CompactSeatState] = [:]
        stateBySeat.reserveCapacity(file.seat_states.count)
        for st in file.seat_states {
            stateBySeat[st.seat] = st
        }

        return blueprint.seats.map { tmpl in
            let basePrice = file.tier_prices[tmpl.tier] ?? 0
            let baseNet = file.tier_nets[tmpl.tier] ?? 0

            if let st = stateBySeat[tmpl.seat] {
                return SeatItem(
                    seat: tmpl.seat,
                    row: tmpl.row,
                    col: tmpl.col,
                    tier: tmpl.tier,
                    price: st.price ?? basePrice,
                    net: st.net ?? baseNet,
                    sold: st.sold,
                    hold: st.hold,
                    status: st.status,
                    channel: st.channel,
                    channel_id: st.channel_id,
                    group: st.group
                )
            } else {
                return SeatItem(
                    seat: tmpl.seat,
                    row: tmpl.row,
                    col: tmpl.col,
                    tier: tmpl.tier,
                    price: basePrice,
                    net: baseNet,
                    sold: false,
                    hold: false,
                    status: "0",
                    channel: "",
                    channel_id: nil,
                    group: "AVAILABLE"
                )
            }
        }
    }

    func atomicWriteJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)

        if let dict = value as? [String: ShowRecord] {
            let dbURL = sqliteDBURL
            let records = Array(dict.values)
            Task.detached(priority: .utility) {
                QFXSQLiteIndex.shared.upsertShows(records, dbURL: dbURL)
            }
        }
    }

    func atomicWriteText(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    func invalidateLocalIndex() {
        isMemoryLoaded = false
        onDemandDateCache.removeAll()
    }

    func loadDailyState(date: String) -> [String: ShowRecord] {
        let stateURL = exportURL(category: "state", filename: "qfxb_state_\(date).json")
        if let data = try? Data(contentsOf: stateURL),
           let dict = try? JSONDecoder().decode([String: ShowRecord].self, from: data),
           !dict.isEmpty {
            return dict.mapValues { normalizeShowRecord($0) }
        }
        return QFXSQLiteIndex.shared.fetchShows(forDate: date, dbURL: sqliteDBURL)
            .mapValues { normalizeShowRecord($0) }
    }

    // MARK: - On-Demand SQLite Access for Historical Dates Beyond the RAM Window
    func showsForDateOnDemand(_ date: String) -> [ShowRecord] {
        if !windowStartDate.isEmpty && date >= windowStartDate {
            return cachedShowsList.filter { $0.date == date }
        }
        if let cached = onDemandDateCache[date] {
            return cached
        }
        let fetched = QFXSQLiteIndex.shared.fetchShowsList(forDate: date, dbURL: sqliteDBURL)
            .map { normalizeShowRecord($0) }
        onDemandDateCache[date] = fetched
        if onDemandDateCache.count > 20, let oldestKey = onDemandDateCache.keys.first(where: { $0 != date }) {
            onDemandDateCache.removeValue(forKey: oldestKey)
        }
        return fetched
    }

    func searchShowsOnDemand(query: String, city: String, movie: String, limit: Int = 2500) -> [ShowRecord] {
        QFXSQLiteIndex.shared.searchShows(query: query, city: city, movie: movie, limit: limit, dbURL: sqliteDBURL)
            .map { normalizeShowRecord($0) }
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

    func loadSeatLayoutSnapshot(for show: ShowRecord) -> (file: SeatLayoutFile, seats: [SeatItem])? {
        let directURL = seatLayoutURL(for: show)
        if let data = try? Data(contentsOf: directURL),
           let decoded = try? JSONDecoder().decode(SeatLayoutFile.self, from: data) {
            let hydrated = hydrateSeats(from: decoded)
            if !hydrated.isEmpty {
                return (decoded, hydrated)
            }
        }

        let indexed = indexSeatLayoutIDs(for: show.date)
        if let fallbackURL = indexed[show.ss_id],
           let data = try? Data(contentsOf: fallbackURL),
           let decoded = try? JSONDecoder().decode(SeatLayoutFile.self, from: data) {
            let hydrated = hydrateSeats(from: decoded)
            if !hydrated.isEmpty {
                return (decoded, hydrated)
            }
        }
        return nil
    }

    func persistLiveSeatRefresh(show: ShowRecord, snapshot: [SeatItem]) async -> ShowRecord {
        var updated = normalizeShowRecord(show)
        updated.transient_snapshot = snapshot
        updated.has_seat_snapshot = true
        if updated.snapshot_saved_at.isEmpty {
            updated.snapshot_saved_at = ISO8601DateFormatter().string(from: Date())
        }

        let targetDate = updated.date.isEmpty ? QFXHelpers.todayString() : updated.date
        updated.date = targetDate

        let existingPaths = indexSeatLayoutIDs(for: targetDate)
        let targetFile = seatLayoutURL(for: updated)
        if let oldPath = existingPaths[updated.ss_id], oldPath.path != targetFile.path {
            try? FileManager.default.removeItem(at: oldPath)
        }

        let layoutPayload = buildDeduplicatedSeatLayoutFile(for: updated, snapshot: snapshot)
        try? atomicWriteJSON(layoutPayload, to: targetFile)

        var dayShows = loadDailyState(date: targetDate)
        dayShows[updated.ss_id] = updated
        let stateURL = exportURL(category: "state", filename: "qfxb_state_\(targetDate).json")
        try? atomicWriteJSON(dayShows, to: stateURL)

        let dbURL = sqliteDBURL
        await Task.detached(priority: .userInitiated) {
            QFXSQLiteIndex.shared.upsertShows([updated], dbURL: dbURL)
        }.value

        regenerateDailyCSVs(targetDate: targetDate, showsDict: dayShows)

        onDemandDateCache.removeValue(forKey: targetDate)
        isMemoryLoaded = false
        await refreshCache(force: true, rebuildSQLite: false)

        return updated
    }

    func regenerateDailyCSVs(targetDate: String, showsDict: [String: ShowRecord]) {
        let sortedShows = showsDict.values
            .map { normalizeShowRecord($0) }
            .sorted { ($0.city, $0.cinema, $0.hall, $0.show_time) < ($1.city, $1.cinema, $1.hall, $1.show_time) }

        var showsCSV = "date,ss_id,cinema_id,screen_id,seat_layout_id,is_new,city,cinema,hall,movie,format,show_time,ticket_prices,sold,boxoffice_sold,online_sold,channel_breakdown,capacity,occupancy_pct,gross_npr,net_npr\n"
        for r in sortedShows {
            let row = [
                r.date, r.ss_id, r.cinema_id, r.screen_id, r.seat_layout_id, "\(r.is_new)", csvEsc(r.city), csvEsc(r.cinema), csvEsc(r.hall),
                csvEsc(r.movie), csvEsc(r.format), csvEsc(r.show_time), csvEsc(r.ticket_prices),
                "\(r.sold)", "\(r.boxoffice_sold)", "\(r.online_sold)", csvEsc(r.channel_breakdown),
                "\(r.capacity)", "\(r.occupancy_pct)", "\(r.gross_npr)", "\(r.net_npr)"
            ].joined(separator: ",")
            showsCSV += row + "\n"
        }
        try? atomicWriteText(showsCSV, to: exportURL(category: "shows", filename: "qfxb_shows_\(targetDate).csv"))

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

    @discardableResult
    func rebuildSQLiteIndex() async -> SQLiteRebuildReport {
        let root = suiteRootURL
        let dbURL = sqliteDBURL
        let stateRoot = root.appendingPathComponent(QFXConfig.exportSubdirs["state"] ?? "state", isDirectory: true)
        let seatRoot = root.appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)

        let report = await Task.detached(priority: .userInitiated) {
            QFXSQLiteIndex.shared.rebuildFromStateDirectory(stateRoot: stateRoot, seatRoot: seatRoot, dbURL: dbURL)
        }.value

        isMemoryLoaded = false
        onDemandDateCache.removeAll()
        await refreshCache(force: true, rebuildSQLite: false)
        return report
    }

    func refreshCache(force: Bool = false, rebuildSQLite: Bool = false) async {
        if !force && !rebuildSQLite && isMemoryLoaded && !cachedShowsList.isEmpty {
            return
        }

        let root = suiteRootURL
        let dbURL = sqliteDBURL
        let stateRoot = root.appendingPathComponent(QFXConfig.exportSubdirs["state"] ?? "state", isDirectory: true)
        let seatRoot = root.appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)
        let windowDays = Self.inMemoryWindowDays

        let result: (windowRecords: [ShowRecord], allDates: Set<String>, totalCount: Int, winStart: String) = await Task.detached(priority: .userInitiated) {
            let sqlEngine = QFXSQLiteIndex.shared
            var existingRows = sqlEngine.rowCount(dbURL: dbURL)

            if rebuildSQLite || existingRows == 0 {
                sqlEngine.rebuildFromStateDirectory(stateRoot: stateRoot, seatRoot: seatRoot, dbURL: dbURL)
                existingRows = sqlEngine.rowCount(dbURL: dbURL)
            }

            var allDates = sqlEngine.fetchDistinctDates(dbURL: dbURL)
            var totalCount = existingRows

            if totalCount == 0 || allDates.isEmpty {
                try? await Task.sleep(nanoseconds: 250_000_000)
                totalCount = sqlEngine.rowCount(dbURL: dbURL)
                allDates = sqlEngine.fetchDistinctDates(dbURL: dbURL)
            }

            let winStart = sqlEngine.fetchRecentWindowStartDate(days: windowDays, dbURL: dbURL) ?? ""
            let windowRecords = winStart.isEmpty
                ? sqlEngine.fetchAllShows(dbURL: dbURL)
                : sqlEngine.fetchShowsSince(minDate: winStart, dbURL: dbURL)

            return (windowRecords, allDates, totalCount, winStart)
        }.value

        var discoveredMasters: [CanonicalCinema] = []
        for r in result.windowRecords where !r.cinema_id.isEmpty {
            let cleanName = r.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanName.isEmpty && cleanName != "Unknown" {
                discoveredMasters.append(CanonicalCinema(cinema_id: r.cinema_id, name: cleanName, city: r.city))
            }
        }
        if !discoveredMasters.isEmpty {
            updateCinemaDirectory(discoveredMasters)
        }

        var normalizedList: [ShowRecord] = []
        var changedRecords: [ShowRecord] = []
        normalizedList.reserveCapacity(result.windowRecords.count)

        for item in result.windowRecords {
            let norm = normalizeShowRecord(item)
            normalizedList.append(norm)
            if norm.cinema != item.cinema || norm.city != item.city || norm.cinema_id != item.cinema_id {
                changedRecords.append(norm)
            }
        }

        if !changedRecords.isEmpty {
            let toUpdate = changedRecords
            Task.detached(priority: .utility) {
                QFXSQLiteIndex.shared.upsertShows(toUpdate, dbURL: dbURL)
            }
        }

        self.onDemandDateCache.removeAll()
        self.cachedShowsList = normalizedList
        self.availableDates = result.allDates
        self.totalIndexedShowCount = result.totalCount
        self.windowStartDate = result.winStart
        self.isMemoryLoaded = !normalizedList.isEmpty
    }

    // MARK: - Built-In Historical Archive Port Engine (Memory-Mapped Streaming ZIP + JSONs -> Deduplicated QFXSuite)
    func portHistoricalArchive(
        urls: [URL],
        skipExistingSSIDs: Bool = true,
        writeSeatLayouts: Bool = true,
        onProgress: @escaping @Sendable (String) -> Void
    ) async -> PortArchiveStats {
        ensureBaseFoldersExist()
        let root = suiteRootURL
        let dbURL = sqliteDBURL

        let stats = await Task.detached(priority: .userInitiated) {
            Self.runBackgroundPortWorker(
                urls: urls,
                suiteRoot: root,
                dbURL: dbURL,
                skipExistingSSIDs: skipExistingSSIDs,
                writeSeatLayouts: writeSeatLayouts,
                onProgress: onProgress
            )
        }.value

        isMemoryLoaded = false
        onDemandDateCache.removeAll()
        await refreshCache(force: true, rebuildSQLite: false)
        return stats
    }

    nonisolated private static func runBackgroundPortWorker(
        urls: [URL],
        suiteRoot: URL,
        dbURL: URL,
        skipExistingSSIDs: Bool,
        writeSeatLayouts: Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) -> PortArchiveStats {
        let tStart = Date()
        let fm = FileManager.default
        let stateDir = suiteRoot.appendingPathComponent(QFXConfig.exportSubdirs["state"] ?? "state", isDirectory: true)
        let seatRoot = suiteRoot.appendingPathComponent(QFXConfig.exportSubdirs["seat_layout"] ?? "seat layout", isDirectory: true)
        let hallDir = suiteRoot.appendingPathComponent(QFXConfig.exportSubdirs["hall_layouts"] ?? "hall_layouts", isDirectory: true)
        try? fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: seatRoot, withIntermediateDirectories: true)
        try? fm.createDirectory(at: hallDir, withIntermediateDirectories: true)

        var seenSSIDs = Set<String>()
        if skipExistingSSIDs,
           let stateFiles = try? fm.contentsOfDirectory(at: stateDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let dec = JSONDecoder()
            for sf in stateFiles where sf.pathExtension.lowercased() == "json" {
                autoreleasepool {
                    if let data = try? Data(contentsOf: sf, options: .alwaysMapped),
                       let dict = try? dec.decode([String: ShowRecord].self, from: data) {
                        seenSSIDs.formUnion(dict.keys)
                    }
                }
            }
        }

        var writtenBlueprints = Set<String>()
        if let bpFiles = try? fm.contentsOfDirectory(at: hallDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for bp in bpFiles where bp.pathExtension.lowercased() == "json" {
                writtenBlueprints.insert(bp.deletingPathExtension().lastPathComponent)
            }
        }

        var dailyShows: [String: [String: ShowRecord]] = [:]
        var allDistinctDates = Set<String>()
        var sqlBatch: [ShowRecord] = []
        var scannedFiles = 0
        var importedShows = 0
        var skippedDuplicates = 0
        var newBlueprints = 0

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let decoder = JSONDecoder()

        func flushBuffersToDisk() {
            if !sqlBatch.isEmpty {
                QFXSQLiteIndex.shared.upsertShows(sqlBatch, dbURL: dbURL)
                sqlBatch.removeAll(keepingCapacity: true)
            }
            if !dailyShows.isEmpty {
                for (dateStr, newMap) in dailyShows {
                    autoreleasepool {
                        let stURL = stateDir.appendingPathComponent("qfxb_state_\(dateStr).json")
                        var merged = newMap
                        if let existingData = try? Data(contentsOf: stURL, options: .alwaysMapped),
                           let existingMap = try? decoder.decode([String: ShowRecord].self, from: existingData) {
                            for (k, v) in existingMap where merged[k] == nil {
                                merged[k] = v
                            }
                        }
                        if let outData = try? encoder.encode(merged) {
                            try? outData.write(to: stURL, options: .atomic)
                        }
                    }
                }
                dailyShows.removeAll(keepingCapacity: true)
            }
        }

        func processJSONData(_ data: Data, filenameHint: String) {
            autoreleasepool {
                scannedFiles += 1
                guard let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

                // 1. Extract optional schedule_details metadata block (used by Pythonista lookup.py raw JSONs)
                var schedRecord: [String: Any] = [:]
                if let schedObj = rawObj["schedule_details"] as? [String: Any] {
                    let schedData = (schedObj["data"] as? [String: Any]) ?? schedObj
                    if let sRecs = schedData["Records"] as? [[String: Any]], let first = sRecs.first {
                        schedRecord = first
                    } else {
                        schedRecord = schedData
                    }
                }

                // 2. Locate seat layout payload & seat array across standard or wrapped formats
                var seatPayload: [String: Any] = (rawObj["data"] as? [String: Any]) ?? rawObj
                var records = seatPayload["Records"] as? [[String: Any]]

                if records == nil || records!.isEmpty {
                    for wrapperKey in ["seat_layout", "seat_details", "seatLayout", "layout", "response", "seat_map"] {
                        if let sub = rawObj[wrapperKey] as? [String: Any] {
                            let subData = (sub["data"] as? [String: Any]) ?? sub
                            if let subRecs = subData["Records"] as? [[String: Any]], !subRecs.isEmpty {
                                seatPayload = subData
                                records = subRecs
                                break
                            }
                        }
                    }
                }

                // Fallback: scan any nested dictionary at root for a Records array containing seat objects
                if records == nil || records!.isEmpty {
                    for (k, v) in rawObj where k != "schedule_details" {
                        if let sub = v as? [String: Any] {
                            let subData = (sub["data"] as? [String: Any]) ?? sub
                            if let subRecs = subData["Records"] as? [[String: Any]],
                               let first = subRecs.first,
                               (first["sl_seat_name"] != nil || first["seat"] != nil || first["sl_seat_status"] != nil) {
                                seatPayload = subData
                                records = subRecs
                                break
                            }
                        }
                    }
                }

                if (records == nil || records!.isEmpty),
                   let legacySnap = rawObj["seat_snapshot"] as? [[String: Any]], !legacySnap.isEmpty {
                    records = legacySnap
                }

                let seatRecords = records ?? []
                let firstSeat = seatRecords.first ?? [:]

                func firstStr(_ keys: [String], fallback: String = "") -> String {
                    for dict in [rawObj, schedRecord, seatPayload, firstSeat] {
                        for k in keys {
                            if let v = dict[k] {
                                let s = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
                                if !s.isEmpty && s != "<null>" && s != "null" { return s }
                            }
                        }
                    }
                    return fallback
                }

                var ssId = firstStr(["ss_id", "schedule_id", "show_id"])
                if ssId.isEmpty {
                    let digitsOnly = filenameHint.filter(\.isNumber)
                    if !digitsOnly.isEmpty {
                        ssId = digitsOnly
                    }
                }
                guard !ssId.isEmpty else { return }

                if seenSSIDs.contains(ssId) {
                    skippedDuplicates += 1
                    return
                }

                let rawDate = firstStr(["ss_start_date", "ss_actual_start_date", "date", "show_date"])
                let dateStr = rawDate.count >= 10 ? String(rawDate.prefix(10)) : ""
                guard dateStr.count == 10, dateStr[dateStr.index(dateStr.startIndex, offsetBy: 4)] == "-" else { return }

                let cinemaId = firstStr(["cinema_id", "sl_cinema_id", "cine_id"])
                let screenId = firstStr(["screen_id", "sl_screen_id"])
                let seatLayoutId = firstStr(["seat_layout_id", "sl_seat_layout_id", "sl_id"])

                let rawCinema = firstStr(["cine_name", "cinema_name", "cinema"])
                let rawCity = firstStr(["cine_location", "city_name", "city"])
                let normalizedVenue = normalizeVenuePair(rawCinema: rawCinema, rawCity: rawCity)

                let rawHall = firstStr(["screen_name", "hall_name", "hall"], fallback: screenId.isEmpty ? "Hall" : "SCREEN \(screenId)")
                let hall = QFXHelpers.normalizeHall(rawHall)

                var movie = firstStr(["movie_title", "movie_name", "movie"])
                if movie.isEmpty,
                   let mDetails = schedRecord["movie_details"] as? [String: Any] ?? rawObj["movie_details"] as? [String: Any] {
                    for mk in ["movie_title", "movie_name", "title", "name"] {
                        if let mv = mDetails[mk] {
                            let s = "\(mv)".trimmingCharacters(in: .whitespacesAndNewlines)
                            if !s.isEmpty && s != "<null>" { movie = s; break }
                        }
                    }
                }
                if movie.isEmpty { movie = "SSID_\(ssId)" }

                let format = firstStr(["mf_name", "format"])
                let showTime = firstStr(["ss_start_show_time", "show_time"])

                var realSeats: [[String: Any]] = []
                realSeats.reserveCapacity(seatRecords.count)
                for s in seatRecords {
                    let sname = ((s["sl_seat_name"] as? String) ?? (s["seat"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                    let srt = ((s["srt_name"] as? String) ?? "").lowercased()
                    if !sname.isEmpty && srt != "no seat" {
                        realSeats.append(s)
                    }
                }
                guard !realSeats.isEmpty else { return }

                seenSSIDs.insert(ssId)
                allDistinctDates.insert(dateStr)

                var sold = 0, boSold = 0, onlSold = 0, otherSold = 0
                var boGross = 0.0, onlGross = 0.0, grossNPR = 0.0, netNPR = 0.0
                var chCounts: [String: Int] = [:]
                var chGross: [String: Double] = [:]
                var tierPriceFreq: [String: [Double: Int]] = [:]
                var tierNetFreq: [String: [Double: Int]] = [:]
                var snapshot: [SeatItem] = []
                snapshot.reserveCapacity(realSeats.count)

                for s in realSeats {
                    let seatName = ((s["sl_seat_name"] as? String) ?? (s["seat"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                    let tier = ((s["sst_seat_type"] as? String) ?? (s["tier"] as? String) ?? "Standard").trimmingCharacters(in: .whitespaces)
                    let pos = s["posSeatPrice"] as? [String: Any]
                    let price = (s["seat_price"] as? Double) ?? (s["price"] as? Double) ?? Double("\(s["seat_price"] ?? "")") ?? (pos?["seat_price"] as? Double) ?? 0
                    let net = (s["seat_net_price"] as? Double) ?? (s["net"] as? Double) ?? Double("\(s["seat_net_price"] ?? "")") ?? (pos?["seat_net_price"] as? Double) ?? 0

                    if price > 0 { tierPriceFreq[tier, default: [:]][price, default: 0] += 1 }
                    if net > 0 { tierNetFreq[tier, default: [:]][net, default: 0] += 1 }

                    let stVal = s["sl_seat_status"] ?? s["status"] ?? "0"
                    let stStr = "\(stVal)".trimmingCharacters(in: .whitespaces)
                    let isDone = (s["is_booking_done"] as? Bool) ?? (s["sold"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
                    let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
                    let isHold = !isSold && !["0", "", "available"].contains(stStr.lowercased())

                    let rawCh = ((s["booking_channel"] as? String) ?? (s["channel"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                    let chId: String? = {
                        if let cid = s["booking_channel_id"] ?? s["channel_id"] {
                            let str = "\(cid)".trimmingCharacters(in: .whitespaces)
                            return (str.isEmpty || str == "<null>") ? nil : str
                        }
                        return nil
                    }()
                    let bCol = ((s["booking_color"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                    let grp = isSold ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol) : "AVAILABLE"

                    if isSold {
                        sold += 1
                        grossNPR += price
                        netNPR += net
                        let lbl = rawCh.isEmpty ? "UNKNOWN" : rawCh
                        chCounts[lbl, default: 0] += 1
                        chGross[lbl, default: 0] += price
                        if grp == "BOXOFFICE" {
                            boSold += 1; boGross += price
                        } else if grp == "ONLINE" {
                            onlSold += 1; onlGross += price
                        } else {
                            otherSold += 1
                        }
                    }

                    let rowV = (s["sl_row_num"] as? Int) ?? (s["sl_row_index"] as? Int) ?? (s["row"] as? Int)
                    let colV = (s["sl_col_num"] as? Int) ?? (s["sl_col_index"] as? Int) ?? (s["col"] as? Int)
                    snapshot.append(SeatItem(
                        seat: seatName, row: rowV, col: colV, tier: tier,
                        price: price, net: net, sold: isSold, hold: isHold,
                        status: stStr, channel: rawCh, channel_id: chId, group: grp
                    ))
                }

                var tierPrices: [String: Double] = [:]
                for (t, cnt) in tierPriceFreq {
                    if let best = cnt.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key })?.key {
                        tierPrices[t] = best
                    }
                }
                var tierNets: [String: Double] = [:]
                for (t, cnt) in tierNetFreq {
                    if let best = cnt.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key })?.key {
                        tierNets[t] = best
                    }
                }

                let cap = snapshot.count
                let occ = cap > 0 ? (Double(sold) / Double(cap) * 1000).rounded() / 10 : 0
                let isoNow = ISO8601DateFormatter().string(from: Date())
                let chBreakdown = QFXHelpers.formatChannelBreakdown(chCounts)

                let showRec = ShowRecord(
                    date: dateStr,
                    ss_id: ssId,
                    cinema_id: cinemaId,
                    screen_id: screenId,
                    seat_layout_id: seatLayoutId,
                    is_new: false,
                    city: normalizedVenue.city,
                    cinema: normalizedVenue.cinema,
                    hall: hall,
                    movie: movie,
                    format: format,
                    show_time: showTime,
                    capacity: cap,
                    sold: sold,
                    boxoffice_sold: boSold,
                    online_sold: onlSold,
                    other_sold: otherSold,
                    boxoffice_gross: (boGross * 100).rounded() / 100,
                    online_gross: (onlGross * 100).rounded() / 100,
                    channel_counts: chCounts,
                    channel_gross: chGross,
                    channel_breakdown: chBreakdown,
                    has_seat_snapshot: writeSeatLayouts,
                    snapshot_saved_at: writeSeatLayouts ? isoNow : "",
                    ticket_prices: tierPrices.map { "\($0.key): \(Int($0.value))" }.joined(separator: ", "),
                    gross_npr: (grossNPR * 100).rounded() / 100,
                    net_npr: (netNPR * 100).rounded() / 100,
                    occupancy_pct: occ,
                    discovery_url: "\(QFXConfig.seatLayoutURL)/\(ssId)"
                )

                if writeSeatLayouts {
                    let layoutKey: String = {
                        if !seatLayoutId.isEmpty { return "sl_\(QFXHelpers.sanitizeSegment(seatLayoutId, fallback: seatLayoutId))" }
                        if !cinemaId.isEmpty && !screenId.isEmpty {
                            return "c\(QFXHelpers.sanitizeSegment(cinemaId, fallback: cinemaId))_s\(QFXHelpers.sanitizeSegment(screenId, fallback: screenId))"
                        }
                        return ""
                    }()

                    if !layoutKey.isEmpty {
                        let bpFilename = "layout_\(layoutKey)"
                        if !writtenBlueprints.contains(bpFilename) {
                            let bpURL = hallDir.appendingPathComponent("\(bpFilename).json")
                            let bpObj = HallLayoutBlueprint(
                                layout_key: layoutKey,
                                seat_layout_id: seatLayoutId,
                                cinema_id: cinemaId,
                                screen_id: screenId,
                                city: normalizedVenue.city,
                                cinema: normalizedVenue.cinema,
                                hall: hall,
                                capacity: cap,
                                updated_at: isoNow,
                                seats: snapshot.map { HallSeatTemplate(seat: $0.seat, row: $0.row, col: $0.col, tier: $0.tier) }
                            )
                            if let bpData = try? encoder.encode(bpObj) {
                                try? bpData.write(to: bpURL, options: .atomic)
                                writtenBlueprints.insert(bpFilename)
                                newBlueprints += 1
                            }
                        }
                    }

                    var compactStates: [CompactSeatState] = []
                    for item in snapshot {
                        let defP = tierPrices[item.tier] ?? 0
                        let defN = tierNets[item.tier] ?? 0
                        let pDiff = abs(defP - item.price) > 0.01
                        let nDiff = abs(defN - item.net) > 0.01
                        if item.sold || item.hold || pDiff || nDiff {
                            compactStates.append(CompactSeatState(
                                seat: item.seat, sold: item.sold, hold: item.hold,
                                status: item.status, channel: item.channel, channel_id: item.channel_id,
                                group: item.group, price: pDiff ? item.price : nil, net: nDiff ? item.net : nil
                            ))
                        }
                    }

                    let seatFileObj = SeatLayoutFile(
                        ss_id: ssId, cinema_id: cinemaId, screen_id: screenId,
                        seat_layout_id: seatLayoutId, layout_ref: layoutKey,
                        date: dateStr, city: normalizedVenue.city, cinema: normalizedVenue.cinema,
                        hall: hall, movie: movie, format: format, show_time: showTime,
                        capacity: cap, sold: sold, boxoffice_sold: boSold, online_sold: onlSold,
                        gross_npr: showRec.gross_npr, net_npr: showRec.net_npr,
                        tier_prices: tierPrices, tier_nets: tierNets,
                        channel_counts: chCounts, channel_breakdown: chBreakdown,
                        snapshot_saved_at: isoNow,
                        seat_states: layoutKey.isEmpty ? [] : compactStates,
                        seat_snapshot: layoutKey.isEmpty ? snapshot : []
                    )

                    let targetDir = seatRoot
                        .appendingPathComponent(QFXHelpers.sanitizeSegment(dateStr, fallback: dateStr), isDirectory: true)
                        .appendingPathComponent(QFXHelpers.sanitizeSegment(normalizedVenue.city, fallback: "Unknown"), isDirectory: true)
                        .appendingPathComponent(QFXHelpers.sanitizeSegment(normalizedVenue.cinema, fallback: "Unknown"), isDirectory: true)
                        .appendingPathComponent(QFXHelpers.sanitizeSegment(hall, fallback: "Hall"), isDirectory: true)
                    try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
                    let timeSeg = QFXHelpers.sanitizeSegment(showTime, fallback: "00-00", isTime: true)
                    let movieSeg = QFXHelpers.sanitizeSegment(movie, fallback: "Movie")
                    let targetFile = targetDir.appendingPathComponent("\(timeSeg)(\(ssId))_\(movieSeg).json")
                    if let sfData = try? encoder.encode(seatFileObj) {
                        try? sfData.write(to: targetFile, options: .atomic)
                    }
                }

                dailyShows[dateStr, default: [:]][ssId] = showRec
                sqlBatch.append(showRec)
                importedShows += 1

                if sqlBatch.count >= 2500 {
                    flushBuffersToDisk()
                }
                if importedShows % 500 == 0 {
                    onProgress("Ported \(importedShows) shows (\(allDistinctDates.count) days)...")
                }
            }
        }

        func processZipData(_ data: Data) {
            guard data.count >= 22 else { return }
            var eocdOffset: Int? = nil
            let minScan = max(0, data.count - 65557)
            for idx in stride(from: data.count - 22, through: minScan, by: -1) {
                if data[idx] == 0x50 && data[idx + 1] == 0x4b && data[idx + 2] == 0x05 && data[idx + 3] == 0x06 {
                    eocdOffset = idx
                    break
                }
            }
            guard let eocd = eocdOffset else { return }

            func readUInt16(_ offset: Int) -> UInt16 {
                UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
            }
            func readUInt32(_ offset: Int) -> UInt32 {
                UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
            }

            let totalEntries = Int(readUInt16(eocd + 10))
            var cdOffset = Int(readUInt32(eocd + 16))

            for _ in 0..<totalEntries {
                guard cdOffset + 46 <= data.count, readUInt32(cdOffset) == 0x02014b50 else { break }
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

                autoreleasepool {
                    guard let rawPath = String(data: rawNameData, encoding: .utf8),
                          !rawPath.hasSuffix("/"),
                          !rawPath.contains("__MACOSX"),
                          rawPath.lowercased().hasSuffix(".json") else { return }

                    guard localHeaderOffset + 30 <= data.count, readUInt32(localHeaderOffset) == 0x04034b50 else { return }
                    let localNameLen = Int(readUInt16(localHeaderOffset + 26))
                    let localExtraLen = Int(readUInt16(localHeaderOffset + 28))
                    let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
                    guard dataStart + compSize <= data.count else { return }

                    let compressedSlice = data.subdata(in: dataStart..<(dataStart + compSize))
                    let payloadData: Data?
                    if method == 0 {
                        payloadData = compressedSlice
                    } else if method == 8, compSize > 0 {
                        let capEstimate = max(uncompSize + 1024, compSize * 12, 65536)
                        var dstBuffer = [UInt8](repeating: 0, count: capEstimate)
                        let decodedCount = compressedSlice.withUnsafeBytes { srcPtr -> Int in
                            guard let baseAddr = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                            return compression_decode_buffer(&dstBuffer, capEstimate, baseAddr, compSize, nil, COMPRESSION_ZLIB)
                        }
                        payloadData = decodedCount > 0 ? Data(dstBuffer.prefix(decodedCount)) : nil
                    } else {
                        payloadData = nil
                    }

                    if let jsonBytes = payloadData {
                        let fname = (rawPath as NSString).lastPathComponent
                        processJSONData(jsonBytes, filenameHint: fname)
                    }
                }
            }
        }

        for rootURL in urls {
            let scoped = rootURL.startAccessingSecurityScopedResource()
            defer { if scoped { rootURL.stopAccessingSecurityScopedResource() } }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                onProgress("Scanning folder \(rootURL.lastPathComponent)...")
                if let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    while let itemURL = enumerator.nextObject() as? URL {
                        let ext = itemURL.pathExtension.lowercased()
                        if ext == "json", let data = try? Data(contentsOf: itemURL, options: .alwaysMapped) {
                            processJSONData(data, filenameHint: itemURL.lastPathComponent)
                        } else if ext == "zip", let data = try? Data(contentsOf: itemURL, options: .alwaysMapped) {
                            processZipData(data)
                        }
                    }
                }
            } else {
                let ext = rootURL.pathExtension.lowercased()
                if ext == "json", let data = try? Data(contentsOf: rootURL, options: .alwaysMapped) {
                    processJSONData(data, filenameHint: rootURL.lastPathComponent)
                } else if ext == "zip", let data = try? Data(contentsOf: rootURL, options: .alwaysMapped) {
                    onProgress("Extracting \(rootURL.lastPathComponent)...")
                    processZipData(data)
                }
            }
        }

        onProgress("Flushing final state & SQLite records...")
        flushBuffersToDisk()

        let elapsed = Date().timeIntervalSince(tStart)
        return PortArchiveStats(
            scannedFiles: scannedFiles,
            importedShows: importedShows,
            skippedDuplicates: skippedDuplicates,
            distinctDates: allDistinctDates.count,
            newBlueprints: newBlueprints,
            elapsedSeconds: elapsed
        )
    }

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
                } else if name.hasPrefix("layout_") {
                    destFolder = "hall_layouts"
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

        isMemoryLoaded = false
        await refreshCache(force: true, rebuildSQLite: true)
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
            isMemoryLoaded = false
            await refreshCache(force: true, rebuildSQLite: true)
            return "Downloaded and imported \(count) file(s)."
        } catch {
            return "Import failed: \(error.localizedDescription)"
        }
    }

    private func extractZipArchive(at zipURL: URL, to destRoot: URL) -> Int {
        guard let data = try? Data(contentsOf: zipURL, options: .alwaysMapped), data.count >= 22 else { return 0 }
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

            autoreleasepool {
                guard let rawPath = String(data: rawNameData, encoding: .utf8),
                      !rawPath.hasSuffix("/"),
                      !rawPath.contains("__MACOSX") else { return }

                var comps = rawPath.split(separator: "/").map(String.init)
                if let firstKnownIdx = comps.firstIndex(where: { knownFolders.contains($0) }) {
                    comps = Array(comps[firstKnownIdx...])
                }
                let relClean = comps.joined(separator: "/")
                guard !relClean.isEmpty else { return }

                guard localHeaderOffset + 30 <= data.count,
                      readUInt32(localHeaderOffset) == 0x04034b50 else { return }
                let localNameLen = Int(readUInt16(localHeaderOffset + 26))
                let localExtraLen = Int(readUInt16(localHeaderOffset + 28))
                let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
                guard dataStart + compSize <= data.count else { return }

                let compressedSlice = data.subdata(in: dataStart..<(dataStart + compSize))
                let filePayload: Data?
                if method == 0 {
                    filePayload = compressedSlice
                } else if method == 8, compSize > 0 {
                    let capEstimate = max(uncompSize + 1024, compSize * 12, 65536)
                    var dstBuffer = [UInt8](repeating: 0, count: capEstimate)
                    let decodedCount = compressedSlice.withUnsafeBytes { srcPtr -> Int in
                        guard let baseAddr = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                        return compression_decode_buffer(&dstBuffer, capEstimate, baseAddr, compSize, nil, COMPRESSION_ZLIB)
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
        }
        return extracted
    }
}