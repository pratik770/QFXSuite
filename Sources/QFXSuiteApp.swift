import SwiftUI
import WebKit
import AudioToolbox
import UniformTypeIdentifiers

// MARK: - Constants & API Endpoints
enum QFXConfig {
    static let baseAPI = "https://web-api.qfxcinemas.com/api/v3/external"
    static let cinemasURL = "\(baseAPI)/cinemas"
    static let nowShowingURL = "\(baseAPI)/now-showing-movies"
    static let movieShowsURL = "\(baseAPI)/movie-shows"
    static let seatLayoutURL = "\(baseAPI)/seat-layout"
    static let optimizedGraceMinutes = 30
    static let batchConcurrency = 4
    static let defaultAuthToken = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ0b2tlbiI6IjBmZDc1OWM2LTczMTYtNDdlZi1iZmYyLTg3ZWYwNTYxYWUxMCIsImlhdCI6MTc2MDQ3MDMzMX0.wkfUdwL5dZB3iPf_JeaLNI1GvtzqAXBntuu1AAtkwLk"

    static let exportSubdirs: [String: String] = [
        "shows": "shows",
        "summary": "summary",
        "movies": "movies",
        "city_movie_cinema": "city_movie_cinema",
        "links": "links",
        "state": "state",
        "seat_layout": "seat layout"
    ]
}

// MARK: - Data Models (Flexible Pythonista JSON + CSV Compatible)
struct SeatItem: Codable, Identifiable, Hashable {
    var id: String { "\(seat)_\(row ?? 0)_\(col ?? 0)" }
    let seat: String
    let row: Int?
    let col: Int?
    let tier: String
    let price: Double
    let net: Double
    let sold: Bool
    let hold: Bool
    let status: String
    let channel: String
    let channel_id: String?
    let group: String

    enum CodingKeys: String, CodingKey {
        case seat, row, col, tier, price, net, sold, hold, status, channel, channel_id, group
    }

    init(seat: String, row: Int?, col: Int?, tier: String, price: Double, net: Double,
         sold: Bool, hold: Bool, status: String, channel: String, channel_id: String?, group: String) {
        self.seat = seat; self.row = row; self.col = col; self.tier = tier
        self.price = price; self.net = net; self.sold = sold; self.hold = hold
        self.status = status; self.channel = channel; self.channel_id = channel_id; self.group = group
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seat = (try? c.decode(String.self, forKey: .seat)) ?? ""
        row = try? c.decode(Int.self, forKey: .row)
        col = try? c.decode(Int.self, forKey: .col)
        tier = (try? c.decode(String.self, forKey: .tier)) ?? "Standard"
        price = (try? c.decode(Double.self, forKey: .price)) ?? 0
        net = (try? c.decode(Double.self, forKey: .net)) ?? 0
        sold = (try? c.decode(Bool.self, forKey: .sold)) ?? false
        hold = (try? c.decode(Bool.self, forKey: .hold)) ?? false
        status = (try? c.decode(String.self, forKey: .status)) ?? "0"
        channel = (try? c.decode(String.self, forKey: .channel)) ?? ""
        if let s = try? c.decode(String.self, forKey: .channel_id) {
            channel_id = s
        } else if let i = try? c.decode(Int.self, forKey: .channel_id) {
            channel_id = String(i)
        } else {
            channel_id = nil
        }
        group = (try? c.decode(String.self, forKey: .group)) ?? "AVAILABLE"
    }
}

struct SeatLayoutFile: Codable {
    let ss_id: String
    let date: String
    let city: String
    let cinema: String
    let hall: String
    let movie: String
    let format: String
    let show_time: String
    let capacity: Int
    let sold: Int
    let boxoffice_sold: Int
    let online_sold: Int
    let gross_npr: Double
    let net_npr: Double
    let channel_counts: [String: Int]
    let channel_breakdown: String
    let snapshot_saved_at: String
    let seat_snapshot: [SeatItem]

    enum CodingKeys: String, CodingKey {
        case ss_id, date, city, cinema, hall, movie, format, show_time
        case capacity, sold, boxoffice_sold, online_sold, gross_npr, net_npr
        case channel_counts, channel_breakdown, snapshot_saved_at, seat_snapshot
    }

    init(ss_id: String, date: String, city: String, cinema: String, hall: String, movie: String,
         format: String, show_time: String, capacity: Int, sold: Int, boxoffice_sold: Int,
         online_sold: Int, gross_npr: Double, net_npr: Double, channel_counts: [String: Int],
         channel_breakdown: String, snapshot_saved_at: String, seat_snapshot: [SeatItem]) {
        self.ss_id = ss_id; self.date = date; self.city = city; self.cinema = cinema
        self.hall = hall; self.movie = movie; self.format = format; self.show_time = show_time
        self.capacity = capacity; self.sold = sold; self.boxoffice_sold = boxoffice_sold
        self.online_sold = online_sold; self.gross_npr = gross_npr; self.net_npr = net_npr
        self.channel_counts = channel_counts; self.channel_breakdown = channel_breakdown
        self.snapshot_saved_at = snapshot_saved_at; self.seat_snapshot = seat_snapshot
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .ss_id) {
            ss_id = s
        } else if let i = try? c.decode(Int.self, forKey: .ss_id) {
            ss_id = String(i)
        } else {
            ss_id = ""
        }
        date = (try? c.decode(String.self, forKey: .date)) ?? ""
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        cinema = (try? c.decode(String.self, forKey: .cinema)) ?? ""
        hall = (try? c.decode(String.self, forKey: .hall)) ?? ""
        movie = (try? c.decode(String.self, forKey: .movie)) ?? ""
        format = (try? c.decode(String.self, forKey: .format)) ?? ""
        show_time = (try? c.decode(String.self, forKey: .show_time)) ?? ""
        capacity = (try? c.decode(Int.self, forKey: .capacity)) ?? 0
        sold = (try? c.decode(Int.self, forKey: .sold)) ?? 0
        boxoffice_sold = (try? c.decode(Int.self, forKey: .boxoffice_sold)) ?? 0
        online_sold = (try? c.decode(Int.self, forKey: .online_sold)) ?? 0
        gross_npr = (try? c.decode(Double.self, forKey: .gross_npr)) ?? 0
        net_npr = (try? c.decode(Double.self, forKey: .net_npr)) ?? 0
        channel_counts = (try? c.decode([String: Int].self, forKey: .channel_counts)) ?? [:]
        channel_breakdown = (try? c.decode(String.self, forKey: .channel_breakdown)) ?? ""
        snapshot_saved_at = (try? c.decode(String.self, forKey: .snapshot_saved_at)) ?? ""
        seat_snapshot = (try? c.decode([SeatItem].self, forKey: .seat_snapshot)) ?? []
    }
}

struct ShowRecord: Codable, Identifiable, Hashable {
    var id: String { "\(date)_\(ss_id)" }
    var date: String
    var ss_id: String
    var is_new: Bool
    var city: String
    var cinema: String
    var hall: String
    var movie: String
    var format: String
    var show_time: String
    var capacity: Int
    var sold: Int
    var boxoffice_sold: Int
    var online_sold: Int
    var other_sold: Int
    var boxoffice_gross: Double
    var online_gross: Double
    var channel_counts: [String: Int]
    var channel_gross: [String: Double]
    var channel_breakdown: String
    var has_seat_snapshot: Bool
    var snapshot_saved_at: String
    var ticket_prices: String
    var gross_npr: Double
    var net_npr: Double
    var occupancy_pct: Double
    var discovery_url: String

    var transient_snapshot: [SeatItem]? = nil

    enum CodingKeys: String, CodingKey {
        case date, ss_id, is_new, city, cinema, hall, movie, format, show_time
        case capacity, sold, boxoffice_sold, online_sold, other_sold
        case boxoffice_gross, online_gross, channel_counts, channel_gross
        case channel_breakdown, has_seat_snapshot, snapshot_saved_at
        case ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
    }

    init(
        date: String, ss_id: String, is_new: Bool, city: String, cinema: String, hall: String,
        movie: String, format: String, show_time: String, capacity: Int, sold: Int,
        boxoffice_sold: Int, online_sold: Int, other_sold: Int, boxoffice_gross: Double,
        online_gross: Double, channel_counts: [String: Int], channel_gross: [String: Double],
        channel_breakdown: String, has_seat_snapshot: Bool, snapshot_saved_at: String,
        ticket_prices: String, gross_npr: Double, net_npr: Double, occupancy_pct: Double,
        discovery_url: String
    ) {
        self.date = date; self.ss_id = ss_id; self.is_new = is_new; self.city = city
        self.cinema = cinema; self.hall = hall; self.movie = movie; self.format = format
        self.show_time = show_time; self.capacity = capacity; self.sold = sold
        self.boxoffice_sold = boxoffice_sold; self.online_sold = online_sold
        self.other_sold = other_sold; self.boxoffice_gross = boxoffice_gross
        self.online_gross = online_gross; self.channel_counts = channel_counts
        self.channel_gross = channel_gross; self.channel_breakdown = channel_breakdown
        self.has_seat_snapshot = has_seat_snapshot; self.snapshot_saved_at = snapshot_saved_at
        self.ticket_prices = ticket_prices; self.gross_npr = gross_npr; self.net_npr = net_npr
        self.occupancy_pct = occupancy_pct; self.discovery_url = discovery_url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = (try? c.decode(String.self, forKey: .date)) ?? ""
        if let strId = try? c.decode(String.self, forKey: .ss_id) {
            ss_id = strId
        } else if let intId = try? c.decode(Int.self, forKey: .ss_id) {
            ss_id = String(intId)
        } else {
            ss_id = ""
        }
        is_new = (try? c.decode(Bool.self, forKey: .is_new)) ?? false
        city = (try? c.decode(String.self, forKey: .city)) ?? "Unknown"
        cinema = (try? c.decode(String.self, forKey: .cinema)) ?? "Unknown"
        hall = (try? c.decode(String.self, forKey: .hall)) ?? ""
        movie = (try? c.decode(String.self, forKey: .movie)) ?? "Unknown"
        format = (try? c.decode(String.self, forKey: .format)) ?? ""
        show_time = (try? c.decode(String.self, forKey: .show_time)) ?? ""
        capacity = (try? c.decode(Int.self, forKey: .capacity)) ?? 0
        sold = (try? c.decode(Int.self, forKey: .sold)) ?? 0
        boxoffice_sold = (try? c.decode(Int.self, forKey: .boxoffice_sold)) ?? 0
        online_sold = (try? c.decode(Int.self, forKey: .online_sold)) ?? 0
        other_sold = (try? c.decode(Int.self, forKey: .other_sold)) ?? 0
        boxoffice_gross = (try? c.decode(Double.self, forKey: .boxoffice_gross)) ?? 0.0
        online_gross = (try? c.decode(Double.self, forKey: .online_gross)) ?? 0.0
        channel_counts = (try? c.decode([String: Int].self, forKey: .channel_counts)) ?? [:]
        channel_gross = (try? c.decode([String: Double].self, forKey: .channel_gross)) ?? [:]
        channel_breakdown = (try? c.decode(String.self, forKey: .channel_breakdown)) ?? ""
        has_seat_snapshot = (try? c.decode(Bool.self, forKey: .has_seat_snapshot)) ?? false
        snapshot_saved_at = (try? c.decode(String.self, forKey: .snapshot_saved_at)) ?? ""
        ticket_prices = (try? c.decode(String.self, forKey: .ticket_prices)) ?? ""
        gross_npr = (try? c.decode(Double.self, forKey: .gross_npr)) ?? 0.0
        net_npr = (try? c.decode(Double.self, forKey: .net_npr)) ?? 0.0
        occupancy_pct = (try? c.decode(Double.self, forKey: .occupancy_pct)) ?? 0.0
        discovery_url = (try? c.decode(String.self, forKey: .discovery_url)) ?? ""
    }
}

// MARK: - Formatting & Domain Helpers (Cached Formatters for Speed)
enum QFXHelpers {
    private static let ymdFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let timeFormatters: [DateFormatter] = {
        ["h:mm a", "h:mma", "HH:mm:ss", "HH:mm"].map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = fmt
            return df
        }
    }()

    static func fmtNp(_ num: Double) -> String {
        let val = Int(num.rounded())
        let neg = val < 0
        let s = String(abs(val))
        guard s.count > 3 else { return (neg ? "-" : "") + s }

        let last3 = String(s.suffix(3))
        var rest = String(s.dropLast(3))
        var groups: [String] = []
        while !rest.isEmpty {
            groups.append(String(rest.suffix(2)))
            rest = String(rest.dropLast(min(2, rest.count)))
        }
        return (neg ? "-" : "") + groups.reversed().joined(separator: ",") + "," + last3
    }

    static func fmtNp(_ num: Int) -> String { fmtNp(Double(num)) }

    static func sanitizeSegment(_ text: String?, fallback: String = "Unknown", isTime: Bool = false) -> String {
        var val = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isTime { val = val.replacingOccurrences(of: ":", with: "-") }
        val = val.replacingOccurrences(of: #"[\\/:*?"<>|\r\n\t]+"#, with: "_", options: .regularExpression)
        val = val.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        val = val.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return val.isEmpty ? fallback : val
    }

    static func parseTimeMinutes(_ timeStr: String) -> Int {
        let t = timeStr.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for df in timeFormatters {
            if let dt = df.date(from: t) {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: dt)
                return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            }
        }
        return 9999
    }

    static func todayString() -> String {
        ymdFormatter.string(from: Date())
    }

    static func isShowStarted(dateStr: String, timeStr: String, now: Date = Date()) -> Bool {
        guard let showDate = ymdFormatter.date(from: String(dateStr.prefix(10))) else { return false }
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let showDayStart = cal.startOfDay(for: showDate)

        if showDayStart < todayStart { return true }
        if showDayStart > todayStart { return false }

        let mins = parseTimeMinutes(timeStr)
        if mins == 9999 { return false }
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let nowMins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return mins <= nowMins
    }

    static func isShowFinalized(dateStr: String, timeStr: String, now: Date = Date(), graceMinutes: Int = QFXConfig.optimizedGraceMinutes) -> Bool {
        guard let showDate = ymdFormatter.date(from: String(dateStr.prefix(10))) else { return false }
        let cal = Calendar.current
        let mins = parseTimeMinutes(timeStr)
        if mins == 9999 {
            return cal.startOfDay(for: showDate) < cal.startOfDay(for: now)
        }
        guard let showStart = cal.date(byAdding: .minute, value: mins, to: cal.startOfDay(for: showDate)),
              let cutoff = cal.date(byAdding: .minute, value: graceMinutes, to: showStart) else {
            return false
        }
        return now >= cutoff
    }

    static func normalizeHall(_ name: String) -> String {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if parts.count == 2, let num = Int(parts[1]) {
            return "\(parts[0].uppercased()) \(num)"
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func hallSortKey(_ hall: String) -> (String, Int) {
        let parts = hall.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if parts.count == 2, let num = Int(parts[1]) {
            return (parts[0].uppercased(), num)
        }
        return (hall.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), 0)
    }

    static func classifyChannel(channelName: String, channelId: String?, bookingColor: String) -> String {
        let ch = channelName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cid = (channelId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let col = bookingColor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ch == "BOXOFFICE" || cid == "4" || col == "#ff3131" { return "BOXOFFICE" }
        if !ch.isEmpty || !cid.isEmpty || col == "#0e4e91" { return "ONLINE" }
        return "UNKNOWN"
    }

    static func formatChannelBreakdown(_ counts: [String: Int]) -> String {
        counts
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key):\(fmtNp($0.value))" }
            .joined(separator: ", ")
    }

    static func parseChannelBreakdownString(_ raw: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for part in raw.split(separator: ",") {
            let sub = part.trimmingCharacters(in: .whitespaces)
            guard let colonIdx = sub.lastIndex(of: ":") else { continue }
            let k = String(sub[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let vStr = String(sub[sub.index(after: colonIdx)...])
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: "")
            if !k.isEmpty, let parsedVal = Double(vStr) {
                let cnt = Int(parsedVal)
                if cnt > 0 {
                    out[k, default: 0] += cnt
                }
            }
        }
        return out
    }

    static func extractRowLetter(_ seatName: String) -> String {
        let s = seatName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let range = s.range(of: #"^[A-Z]+"#, options: .regularExpression) {
            return String(s[range])
        }
        return s
    }

    static func hasPodSuffix(_ seatName: String) -> Bool {
        let s = seatName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return s.range(of: #"^[A-Z]+\d+[A-Z]+\d*$"#, options: .regularExpression) != nil
    }

    static func naturalSeatNumber(_ seatName: String) -> Int {
        if let range = seatName.range(of: #"\d+"#, options: .regularExpression),
           let n = Int(seatName[range]) {
            return n
        }
        return 9999
    }
}

// MARK: - Storage Engine (In-Memory Cache + Multi-Mode Importer)
@MainActor
final class QFXStorage: ObservableObject {
    static let shared = QFXStorage()

    @Published private(set) var cachedShowsList: [ShowRecord] = []
    @Published private(set) var availableDates: Set<String> = []
    private var isCacheLoaded = false

    var rootDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    func ensureBaseFoldersExist() {
        let fm = FileManager.default
        for sub in QFXConfig.exportSubdirs.values {
            try? fm.createDirectory(at: rootDir.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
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

    func indexSeatLayoutIDs(for dateStr: String) -> [String: URL] {
        var found: [String: URL] = [:]
        let dateDir = rootDir
            .appendingPathComponent("seat layout", isDirectory: true)
            .appendingPathComponent(QFXHelpers.sanitizeSegment(dateStr, fallback: "Unknown_Date"), isDirectory: true)

        guard let enumerator = FileManager.default.enumerator(at: dateDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return found
        }
        let regex = try? NSRegularExpression(pattern: #"\(([^()]+)\)_"#)
        for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "json" {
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

    func refreshCache(force: Bool = false) async {
        if isCacheLoaded && !force { return }
        let root = self.rootDir

        let loaded: [ShowRecord] = await Task.detached(priority: .userInitiated) {
            var records: [String: ShowRecord] = [:]
            let fm = FileManager.default

            let stateDirs = [
                root.appendingPathComponent("state", isDirectory: true),
                root
            ]
            for dir in stateDirs {
                guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                    where file.lastPathComponent.hasPrefix("qfxb_state_") && file.pathExtension.lowercased() == "json" {
                    if let data = try? Data(contentsOf: file),
                       let dict = try? JSONDecoder().decode([String: ShowRecord].self, from: data) {
                        let fallbackDate = String(file.lastPathComponent.dropFirst(11).prefix(10))
                        for (sidKey, var item) in dict {
                            if item.date.isEmpty { item.date = fallbackDate }
                            if item.ss_id.isEmpty { item.ss_id = sidKey }
                            if item.channel_counts.isEmpty && !item.channel_breakdown.isEmpty {
                                item.channel_counts = QFXHelpers.parseChannelBreakdownString(item.channel_breakdown)
                            }
                            if item.occupancy_pct == 0 && item.capacity > 0 {
                                item.occupancy_pct = (Double(item.sold) / Double(item.capacity) * 1000).rounded() / 10
                            }
                            records["\(item.date)_\(item.ss_id)"] = item
                        }
                    }
                }
            }

            let csvDirs = [
                root.appendingPathComponent("shows", isDirectory: true),
                root
            ]
            for dir in csvDirs {
                guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
                for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                    where file.lastPathComponent.hasPrefix("qfxb_shows_") && file.pathExtension.lowercased() == "csv" {
                    if let content = try? String(contentsOf: file, encoding: .utf8) {
                        let fallbackDate = String(file.lastPathComponent.dropFirst(11).prefix(10))
                        for row in Self.parseShowsCSV(content, fallbackDate: fallbackDate) {
                            let key = "\(row.date)_\(row.ss_id)"
                            if records[key] == nil {
                                records[key] = row
                            }
                        }
                    }
                }
            }

            // Index seat layout/ snapshots
            let layoutRoot = root.appendingPathComponent("seat layout", isDirectory: true)
            var layoutIDsByDate: [String: Set<String>] = [:]
            if let dateDirs = try? fm.contentsOfDirectory(at: layoutRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
                let regex = try? NSRegularExpression(pattern: #"\(([^()]+)\)_"#)
                for dURL in dateDirs where dURL.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
                    let dStr = dURL.lastPathComponent
                    var idSet = Set<String>()
                    if let enumerator = fm.enumerator(at: dURL, includingPropertiesForKeys: nil) {
                        for case let fURL as URL in enumerator where fURL.pathExtension.lowercased() == "json" {
                            let name = fURL.lastPathComponent
                            let nsName = name as NSString
                            if let m = regex?.firstMatch(in: name, range: NSRange(location: 0, length: nsName.length)) {
                                idSet.insert(nsName.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces))
                            }
                        }
                    }
                    layoutIDsByDate[dStr] = idSet
                }
            }

            for (key, var item) in records {
                if layoutIDsByDate[item.date]?.contains(item.ss_id) == true {
                    item.has_seat_snapshot = true
                    records[key] = item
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

    /// Handles folders OR individual/multiple JSON & CSV files from UIDocumentPickerViewController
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
                    let folderName = pickedURL.lastPathComponent
                    if validSubdirs.contains(folderName) {
                        let destDir = root.appendingPathComponent(folderName, isDirectory: true)
                        copiedFiles += Self.mergeDirectory(from: pickedURL, to: destDir, fm: fm)
                    } else if let topItems = try? fm.contentsOfDirectory(at: pickedURL, includingPropertiesForKeys: [.isDirectoryKey]) {
                        for item in topItems {
                            let name = item.lastPathComponent
                            let subIsDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                            if subIsDir && validSubdirs.contains(name) {
                                let destDir = root.appendingPathComponent(name, isDirectory: true)
                                copiedFiles += Self.mergeDirectory(from: item, to: destDir, fm: fm)
                            } else if !subIsDir {
                                copiedFiles += Self.routeSingleFile(item, intoRoot: root, fm: fm)
                            }
                        }
                    }
                } else {
                    copiedFiles += Self.routeSingleFile(pickedURL, intoRoot: root, fm: fm)
                }
            }

            if copiedFiles > 0 {
                return "Imported \(copiedFiles) QFXSuite file(s)!"
            } else {
                return "No matching QFXSuite files found. Tip: You can also paste folders directly into 'On My iPhone → QFXSuite' in the Files app."
            }
        }.value

        await refreshCache(force: true)
        return summary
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
        guard let enumerator = fm.enumerator(at: srcDir, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        let basePath = srcDir.standardizedFileURL.path
        for case let itemURL as URL in enumerator {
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

// MARK: - SwiftUI Native File/Folder Importer Modifier (Reliable iOS 17+ Picker)
struct QFXImportSheet: UIViewControllerRepresentable {
    let allowFolders: Bool
    let onComplete: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = allowFolders ? [.folder] : [.json, .commaSeparatedText, .plainText]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: !allowFolders)
        picker.allowsMultipleSelection = !allowFolders
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onComplete: ([URL]) -> Void
        init(onComplete: @escaping ([URL]) -> Void) { self.onComplete = onComplete }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onComplete(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onComplete([])
        }
    }
}

// MARK: - Headless WKWebView API Bridge (1:1 with QFXBScraperPanel & webkit_get_json)
@MainActor
final class QFXWebSession: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published var isLoaded = false

    private static let jsFindToken = """
    (function() {
      const stores = [window.localStorage, window.sessionStorage];
      for (const store of stores) {
        if (!store) continue;
        for (let i = 0; i < store.length; i++) {
          const val = store.getItem(store.key(i)) || '';
          if (val.startsWith('eyJ') && val.split('.').length === 3) return val;
          try {
            const parsed = JSON.parse(val);
            for (const v of Object.values(parsed || {})) {
              if (typeof v === 'string' && v.startsWith('eyJ') && v.split('.').length === 3) return v;
            }
          } catch (e) {}
        }
      }
      return '';
    })();
    """

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 667), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
    }

    func ensureSessionReady() async {
        if !isLoaded {
            if let url = URL(string: "https://www.qfxcinemas.com/") {
                webView.load(URLRequest(url: url))
            }
            for _ in 0..<80 {
                if isLoaded { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            if let urlStr = webView.url?.absoluteString, urlStr.contains("qfxcinemas.com") {
                self.isLoaded = true
            }
        }
    }

    func extractToken() async -> String {
        let res = (try? await webView.evaluateJavaScript(Self.jsFindToken)) as? String ?? ""
        return res.isEmpty ? QFXConfig.defaultAuthToken : res
    }

    func fetchJSON(url: String, token: String, retries: Int = 3) async throws -> [String: Any] {
        var lastError: Error = URLError(.badServerResponse)

        for attempt in 1...retries {
            let reqId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let urlJSON = String(data: try JSONEncoder().encode(url), encoding: .utf8)!
            let tokenJSON = String(data: try JSONEncoder().encode(token), encoding: .utf8)!
            let reqJSON = String(data: try JSONEncoder().encode(reqId), encoding: .utf8)!

            let inject = """
            (function() {
              window.__qfxbResults = window.__qfxbResults || {};
              window.__qfxbErrors = window.__qfxbErrors || {};
              const reqId = \(reqJSON);
              delete window.__qfxbResults[reqId];
              delete window.__qfxbErrors[reqId];
              const headers = { 'Accept': 'application/json, text/plain, */*' };
              const auth = \(tokenJSON);
              if (auth) headers['Authorization'] = auth;
              fetch(\(urlJSON), { method: 'GET', headers: headers })
                .then(r => {
                  if (!r.ok) throw new Error('HTTP ' + r.status);
                  return r.text();
                })
                .then(txt => { window.__qfxbResults[reqId] = txt; })
                .catch(err => { window.__qfxbErrors[reqId] = String(err); });
            })();
            """
            _ = try? await webView.evaluateJavaScript(inject)

            for _ in 0..<75 {
                try await Task.sleep(nanoseconds: 150_000_000)
                if let err = (try? await webView.evaluateJavaScript("(window.__qfxbErrors && window.__qfxbErrors[\(reqJSON)]) || ''")) as? String, !err.isEmpty {
                    lastError = NSError(domain: "QFXAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: err])
                    break
                }
                if let body = (try? await webView.evaluateJavaScript("(window.__qfxbResults && window.__qfxbResults[\(reqJSON)]) || ''")) as? String, !body.isEmpty {
                    _ = try? await webView.evaluateJavaScript("delete window.__qfxbResults[\(reqJSON)];")
                    if let data = body.data(using: .utf8),
                       let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        return obj
                    }
                }
            }
            if attempt < retries {
                let delaySec = lastError.localizedDescription.contains("403") || lastError.localizedDescription.contains("429") ? 2.5 * Double(attempt) : 0.8 * Double(attempt)
                try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
            }
        }
        throw lastError
    }
}

// MARK: - High-Speed Scraper Engine (Batched Concurrent Seat Fetching)
@MainActor
final class QFXScraperEngine: ObservableObject {
    @Published var isScanning = false
    @Published var statusBanner = ""
    @Published var logs: [String] = []
    @Published var lastCompletedDate: String?

    let webSession = QFXWebSession()
    private var scanTask: Task<Void, Never>?

    func cancelScan() {
        scanTask?.cancel()
        isScanning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func runScan(targetDate: String, optimized: Bool, onComplete: @escaping (String) -> Void) {
        guard !isScanning else { return }
        isScanning = true
        logs.removeAll()
        let modeLabel = optimized ? "Optimized Scan" : "Full Scan"
        statusBanner = "⏳ \(modeLabel): Initializing QFX session..."
        UIApplication.shared.isIdleTimerDisabled = true

        scanTask = Task {
            let tStart = Date()
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                isScanning = false
            }

            let storage = QFXStorage.shared
            let savedShows = storage.loadDailyState(date: targetDate)
            var existingLayoutPaths = storage.indexSeatLayoutIDs(for: targetDate)
            var discoveredShows = savedShows
            var failedFetches: [String] = []
            var linkLogLines: [String] = []
            var newShowsCount = 0
            var fetchedLiveCount = 0

            appendLog("[QFXB] Initializing \(modeLabel) for \(targetDate) (cached: \(savedShows.count), seat files: \(existingLayoutPaths.count))...")

            await webSession.ensureSessionReady()
            let token = await webSession.extractToken()

            do {
                statusBanner = "📡 Fetching QFX cities & cinemas..."
                let cinemasPayload = try await webSession.fetchJSON(url: QFXConfig.cinemasURL, token: token)
                let cinemaRecords = cinemasPayload["Records"] as? [[String: Any]] ?? []

                var cities: [Int: String] = [:]
                for c in cinemaRecords {
                    if let cid = c["city_id"] as? Int {
                        cities[cid] = (c["city_name"] as? String) ?? "City_\(cid)"
                    }
                }

                let sortedCities = cities.sorted { $0.value < $1.value }
                appendLog("[QFXB] Scanning \(sortedCities.count) cities across \(cinemaRecords.count) cinemas (\(modeLabel))...")

                var sn = 0
                for (idx, (cityId, cityName)) in sortedCities.enumerated() {
                    if Task.isCancelled { return }
                    statusBanner = "🔎 [\(modeLabel)] City \(idx + 1)/\(sortedCities.count) (\(cityName))..."
                    try? await Task.sleep(nanoseconds: optimized ? 250_000_000 : 350_000_000)

                    let nsURL = "\(QFXConfig.nowShowingURL)?city_id=\(cityId)"
                    guard let nsPayload = try? await webSession.fetchJSON(url: nsURL, token: token) else {
                        failedFetches.append("now-showing city=\(cityName)")
                        continue
                    }

                    var movieList: [[String: Any]] = []
                    if let recDict = nsPayload["Records"] as? [String: Any], let dataArr = recDict["data"] as? [[String: Any]] {
                        movieList = dataArr
                    } else if let recArr = nsPayload["Records"] as? [[String: Any]] {
                        movieList = recArr
                    }

                    let movieIds = Array(Set(movieList.compactMap { $0["movie_id"] as? Int })).sorted()

                    for movieId in movieIds {
                        if Task.isCancelled { return }
                        try? await Task.sleep(nanoseconds: optimized ? 200_000_000 : 300_000_000)

                        let showsURL = "\(QFXConfig.movieShowsURL)/\(movieId)?fromDate=\(targetDate)&city_id=\(cityId)"
                        guard let showsPayload = try? await webSession.fetchJSON(url: showsURL, token: token) else {
                            failedFetches.append("movie-shows movie=\(movieId) city=\(cityName)")
                            continue
                        }

                        var showList: [[String: Any]] = []
                        if let recDict = showsPayload["Records"] as? [String: Any], let dataArr = recDict["data"] as? [[String: Any]] {
                            showList = dataArr
                        } else if let recArr = showsPayload["Records"] as? [[String: Any]] {
                            showList = recArr
                        }

                        for s in showList {
                            guard let ssIdVal = s["ss_id"] else { continue }
                            let sidKey = "\(ssIdVal)"
                            let startDate = String(((s["ss_start_date"] as? String) ?? targetDate).prefix(10))
                            guard startDate == targetDate else { continue }

                            let isNew = savedShows[sidKey] == nil
                            if isNew { newShowsCount += 1 }
                            let prev = discoveredShows[sidKey]

                            let booked = (s["booked_seats"] as? Int) ?? 0
                            let reserved = (s["reserved_seats"] as? Int) ?? 0
                            let apiSold = booked + reserved

                            let cinemaName = extractEnglishName(s, key: "cinema_name", fallback: (s["cine_name"] as? String) ?? prev?.cinema ?? "")
                            let hallName = QFXHelpers.normalizeHall((s["screen_name"] as? String) ?? prev?.hall ?? "Screen_\(s["screen_id"] ?? "")")
                            let movieTitle = ((s["movie_title"] as? String) ?? prev?.movie ?? "Movie_\(movieId)").trimmingCharacters(in: .whitespaces)
                            let showTime = (s["ss_start_show_time"] as? String) ?? prev?.show_time ?? ""
                            let cap = max((s["screen_total_seats"] as? Int) ?? 0, prev?.capacity ?? 0)
                            let sold = max(apiSold, prev?.sold ?? 0)

                            sn += 1
                            let entry = "(\(sn).)\(isNew ? " [NEW]" : "") (\(cityName)) (\(movieTitle)) (\(cinemaName)) (\(showTime)) (\(hallName)) (\(showsURL))"
                            linkLogLines.append(entry)
                            appendLog(entry)

                            discoveredShows[sidKey] = ShowRecord(
                                date: targetDate,
                                ss_id: sidKey,
                                is_new: isNew,
                                city: cityName,
                                cinema: cinemaName,
                                hall: hallName,
                                movie: movieTitle,
                                format: (s["mf_name"] as? String) ?? prev?.format ?? "",
                                show_time: showTime,
                                capacity: cap,
                                sold: sold,
                                boxoffice_sold: prev?.boxoffice_sold ?? 0,
                                online_sold: prev?.online_sold ?? 0,
                                other_sold: prev?.other_sold ?? 0,
                                boxoffice_gross: prev?.boxoffice_gross ?? 0,
                                online_gross: prev?.online_gross ?? 0,
                                channel_counts: prev?.channel_counts ?? [:],
                                channel_gross: prev?.channel_gross ?? [:],
                                channel_breakdown: prev?.channel_breakdown ?? "",
                                has_seat_snapshot: (existingLayoutPaths[sidKey] != nil) || (prev?.has_seat_snapshot ?? false),
                                snapshot_saved_at: prev?.snapshot_saved_at ?? "",
                                ticket_prices: prev?.ticket_prices ?? "",
                                gross_npr: prev?.gross_npr ?? 0,
                                net_npr: prev?.net_npr ?? 0,
                                occupancy_pct: cap > 0 ? (Double(sold) / Double(cap) * 1000).rounded() / 10 : 0,
                                discovery_url: showsURL
                            )
                        }
                    }
                }

                let orderedKeys = discoveredShows.keys.sorted { k1, k2 in
                    let a = discoveredShows[k1]!, b = discoveredShows[k2]!
                    return (a.city, a.cinema, a.hall, a.show_time) < (b.city, b.cinema, b.hall, b.show_time)
                }

                let scanNow = Date()
                var toFetch: [String] = []
                var skippedCount = 0

                for sidKey in orderedKeys {
                    let info = discoveredShows[sidKey]!
                    let hasValidCache = (existingLayoutPaths[sidKey] != nil) || info.has_seat_snapshot
                    if optimized && hasValidCache && QFXHelpers.isShowFinalized(dateStr: targetDate, timeStr: info.show_time, now: scanNow) {
                        skippedCount += 1
                    } else {
                        toFetch.append(sidKey)
                    }
                }

                appendLog("[QFXB] \(modeLabel): Batched fetch for \(toFetch.count)/\(orderedKeys.count) shows (\(skippedCount) cached skipped)...")

                // Batched concurrent seat layout fetching (chunks of 4)
                let batchSize = QFXConfig.batchConcurrency
                var completedCount = 0
                for chunkStart in stride(from: 0, to: toFetch.count, by: batchSize) {
                    if Task.isCancelled { return }
                    let chunk = Array(toFetch[chunkStart..<min(chunkStart + batchSize, toFetch.count)])
                    let sampleCinema = discoveredShows[chunk[0]]?.cinema ?? ""
                    statusBanner = optimized
                        ? "⚡ Fetching \(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) (\(skippedCount) cached) • \(sampleCinema)"
                        : "🎟️ Seat plans \(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) • \(sampleCinema)"

                    await withTaskGroup(of: (String, [String: Any]?).self) { group in
                        for (offset, sidKey) in chunk.enumerated() {
                            group.addTask {
                                try? await Task.sleep(nanoseconds: UInt64(offset) * 120_000_000)
                                let url = "\(QFXConfig.seatLayoutURL)/\(sidKey)"
                                let payload = try? await self.webSession.fetchJSON(url: url, token: token)
                                return (sidKey, payload)
                            }
                        }

                        for await (sidKey, payload) in group {
                            completedCount += 1
                            guard var info = discoveredShows[sidKey] else { continue }
                            if let layoutPayload = payload {
                                if applySeatPlan(layoutPayload, to: &info) {
                                    fetchedLiveCount += 1
                                }
                            } else {
                                failedFetches.append("seat-layout ss_id=\(info.ss_id) (\(info.cinema) \(info.show_time))")
                            }
                            discoveredShows[sidKey] = info
                        }
                    }
                }

                statusBanner = "💾 Saving \(modeLabel) reports..."
                saveAllExports(targetDate: targetDate, showsDict: discoveredShows, linkLines: linkLogLines, existingPaths: &existingLayoutPaths)
                await storage.refreshCache(force: true)

                let elapsed = String(format: "%.1f", Date().timeIntervalSince(tStart))
                let totalSold = discoveredShows.values.reduce(0) { $0 + $1.sold }
                let totalCap = discoveredShows.values.reduce(0) { $0 + $1.capacity }
                appendLog("✅ [QFXB] \(modeLabel) complete in \(elapsed)s! (\(totalSold)/\(totalCap) tix, \(fetchedLiveCount) live, \(skippedCount) cached)")

                AudioServicesPlaySystemSound(1104)
                lastCompletedDate = targetDate
                onComplete(targetDate)

            } catch {
                appendLog("❌ Scan failed: \(error.localizedDescription)")
            }
        }
    }

    private func extractEnglishName(_ item: [String: Any], key: String, fallback: String) -> String {
        if let trList = item["translation_data"] as? [[String: Any]] {
            for tr in trList where (tr["iso_2"] as? String)?.uppercased() == "EN" {
                if let val = tr[key] as? String, !val.isEmpty {
                    return val.trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return ((item[key] as? String) ?? fallback).trimmingCharacters(in: .whitespaces)
    }

    private func applySeatPlan(_ payload: [String: Any], to info: inout ShowRecord) -> Bool {
        guard let records = payload["Records"] as? [[String: Any]] else { return false }
        let realSeats = records.filter { s in
            let name = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let srt = (s["srt_name"] as? String ?? "").lowercased()
            return !name.isEmpty && srt != "no seat"
        }
        guard !realSeats.isEmpty else { return false }

        var soldSeats = 0, boSold = 0, onlSold = 0, otherSold = 0
        var boGross = 0.0, onlGross = 0.0, grossNPR = 0.0, netNPR = 0.0
        var tierPrices: [String: Double] = [:]
        var chCounts: [String: Int] = [:]
        var chGross: [String: Double] = [:]
        var snapshot: [SeatItem] = []

        let isoNow = ISO8601DateFormatter().string(from: Date())

        for s in realSeats {
            let seatName = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let tier = (s["sst_seat_type"] as? String ?? "Standard").trimmingCharacters(in: .whitespaces)
            let posPrice = s["posSeatPrice"] as? [String: Any]
            let price = (s["seat_price"] as? Double) ?? Double("\(s["seat_price"] ?? "")") ?? (posPrice?["seat_price"] as? Double) ?? 0
            let net = (s["seat_net_price"] as? Double) ?? Double("\(s["seat_net_price"] ?? "")") ?? (posPrice?["seat_net_price"] as? Double) ?? 0
            if price > 0 { tierPrices[tier] = price }

            let stStr = "\(s["sl_seat_status"] ?? "0")".trimmingCharacters(in: .whitespaces)
            let isDone = (s["is_booking_done"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
            let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
            let isHold = !isSold && !["0", "", "available"].contains(stStr.lowercased())

            let rawCh = (s["booking_channel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let chId = s["booking_channel_id"] != nil ? "\(s["booking_channel_id"]!)" : nil
            let bCol = (s["booking_color"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let grp = isSold ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol) : "AVAILABLE"

            if isSold {
                soldSeats += 1
                grossNPR += price
                netNPR += net
                let label = rawCh.isEmpty ? "UNKNOWN" : rawCh
                chCounts[label, default: 0] += 1
                chGross[label, default: 0] += price

                if grp == "BOXOFFICE" {
                    boSold += 1; boGross += price
                } else if grp == "ONLINE" {
                    onlSold += 1; onlGross += price
                } else {
                    otherSold += 1
                }
            }

            let rowVal = (s["sl_row_num"] as? Int) ?? (s["sl_row_index"] as? Int)
            let colVal = (s["sl_col_num"] as? Int) ?? (s["sl_col_index"] as? Int)
            snapshot.append(SeatItem(
                seat: seatName, row: rowVal, col: colVal, tier: tier,
                price: price, net: net, sold: isSold, hold: isHold,
                status: stStr, channel: rawCh, channel_id: chId, group: grp
            ))
        }

        info.capacity = realSeats.count
        if soldSeats >= info.sold {
            info.sold = soldSeats
            info.gross_npr = (max(grossNPR, info.gross_npr) * 100).rounded() / 100
            info.net_npr = (max(netNPR, info.net_npr) * 100).rounded() / 100
        }
        if !chCounts.isEmpty {
            info.boxoffice_sold = max(boSold, info.boxoffice_sold)
            info.online_sold = max(onlSold, info.online_sold)
            info.other_sold = max(otherSold, info.other_sold)
            info.boxoffice_gross = max(boGross, info.boxoffice_gross)
            info.online_gross = max(onlGross, info.online_gross)
            info.channel_counts = chCounts
            info.channel_gross = chGross
            info.channel_breakdown = QFXHelpers.formatChannelBreakdown(chCounts)
        }
        info.transient_snapshot = snapshot
        info.has_seat_snapshot = true
        info.snapshot_saved_at = isoNow
        if !tierPrices.isEmpty {
            info.ticket_prices = tierPrices.map { "\($0.key): \(Int($0.value))" }.joined(separator: ", ")
        }
        info.occupancy_pct = info.capacity > 0 ? (Double(info.sold) / Double(info.capacity) * 1000).rounded() / 10 : 0
        return true
    }

    private func saveAllExports(targetDate: String, showsDict: [String: ShowRecord], linkLines: [String], existingPaths: inout [String: URL]) {
        let storage = QFXStorage.shared

        for (sidKey, show) in showsDict {
            if let snap = show.transient_snapshot, !snap.isEmpty {
                let targetFile = storage.seatLayoutURL(for: show)
                if let old = existingPaths[sidKey], old.path != targetFile.path {
                    try? FileManager.default.removeItem(at: old)
                }
                let filePayload = SeatLayoutFile(
                    ss_id: show.ss_id, date: show.date, city: show.city, cinema: show.cinema,
                    hall: show.hall, movie: show.movie, format: show.format, show_time: show.show_time,
                    capacity: show.capacity, sold: show.sold, boxoffice_sold: show.boxoffice_sold,
                    online_sold: show.online_sold, gross_npr: show.gross_npr, net_npr: show.net_npr,
                    channel_counts: show.channel_counts, channel_breakdown: show.channel_breakdown,
                    snapshot_saved_at: show.snapshot_saved_at, seat_snapshot: snap
                )
                try? storage.atomicWriteJSON(filePayload, to: targetFile)
                existingPaths[sidKey] = targetFile
            }
        }

        let stateURL = storage.exportURL(category: "state", filename: "qfxb_state_\(targetDate).json")
        try? storage.atomicWriteJSON(showsDict, to: stateURL)

        let linksURL = storage.exportURL(category: "links", filename: "qfxb_links_\(targetDate).txt")
        try? storage.atomicWriteText(linkLines.joined(separator: "\n"), to: linksURL)

        let sortedShows = showsDict.values.sorted { ($0.city, $0.cinema, $0.hall, $0.show_time) < ($1.city, $1.cinema, $1.hall, $1.show_time) }
        var showsCSV = "date,ss_id,is_new,city,cinema,hall,movie,format,show_time,ticket_prices,sold,boxoffice_sold,online_sold,channel_breakdown,capacity,occupancy_pct,gross_npr,net_npr\n"
        for r in sortedShows {
            let row = [
                r.date, r.ss_id, "\(r.is_new)", csvEsc(r.city), csvEsc(r.cinema), csvEsc(r.hall),
                csvEsc(r.movie), csvEsc(r.format), csvEsc(r.show_time), csvEsc(r.ticket_prices),
                "\(r.sold)", "\(r.boxoffice_sold)", "\(r.online_sold)", csvEsc(r.channel_breakdown),
                "\(r.capacity)", "\(r.occupancy_pct)", "\(r.gross_npr)", "\(r.net_npr)"
            ].joined(separator: ",")
            showsCSV += row + "\n"
        }
        try? storage.atomicWriteText(showsCSV, to: storage.exportURL(category: "shows", filename: "qfxb_shows_\(targetDate).csv"))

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
            summaryCSV += [targetDate, csvEsc(e.city), csvEsc(e.cinema), csvEsc(e.hall), "\(e.st.shows)", "\(e.st.sold)", "\(e.st.bo)", "\(e.st.onl)", "\(e.st.cap)", occ, String(format: "%.2f", e.st.gross), String(format: "%.2f", e.st.net)].joined(separator: ",") + "\n"
        }
        try? storage.atomicWriteText(summaryCSV, to: storage.exportURL(category: "summary", filename: "qfxb_summary_\(targetDate).csv"))

        var movieStats: [String: HallAgg] = [:]
        for r in sortedShows {
            var st = movieStats[r.movie, default: HallAgg()]
            st.shows += 1; st.sold += r.sold; st.bo += r.boxoffice_sold; st.onl += r.online_sold
            st.cap += r.capacity; st.gross += r.gross_npr; st.net += r.net_npr
            movieStats[r.movie] = st
        }
        let rankedMovies = movieStats.sorted { $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.value.sold > $1.value.sold }
        var moviesCSV = "Date,Rank,Movie,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        for (idx, (title, mv)) in rankedMovies.enumerated() {
            let occ = mv.cap > 0 ? String(format: "%.2f", Double(mv.sold) / Double(mv.cap) * 100) : "0.0"
            moviesCSV += [targetDate, "\(idx + 1)", csvEsc(title), "\(mv.shows)", "\(mv.sold)", "\(mv.bo)", "\(mv.onl)", "\(mv.cap)", occ, String(format: "%.2f", mv.gross), String(format: "%.2f", mv.net)].joined(separator: ",") + "\n"
        }
        try? storage.atomicWriteText(moviesCSV, to: storage.exportURL(category: "movies", filename: "qfxb_movies_\(targetDate).csv"))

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
        try? storage.atomicWriteText(cmcCSV, to: storage.exportURL(category: "city_movie_cinema", filename: "qfxb_city_movie_cinema_\(targetDate).csv"))
    }

    private func csvEsc(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 250 { logs.removeFirst(logs.count - 250) }
    }
}

// MARK: - Main App Entry & Navigation
@main
struct QFXSuiteApp: App {
    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .preferredColorScheme(.dark)
        }
    }
}

enum AppRoute: Hashable {
    case dashboard(initialDate: String)
    case seatMap(show: ShowRecord)
}

enum ImportMode: Identifiable {
    case folder
    case files
    var id: Int { hashValue }
}

struct RootContainerView: View {
    @StateObject private var scraper = QFXScraperEngine()
    @StateObject private var storage = QFXStorage.shared
    @State private var targetDate: String = QFXHelpers.todayString()
    @State private var path: [AppRoute] = []
    @State private var showCalendar = false
    @State private var showImportOptions = false
    @State private var activeImportMode: ImportMode?
    @State private var isImporting = false
    @State private var importAlertMsg: String?

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color(hex: "#0B0F17").ignoresSafeArea()

                if scraper.isScanning {
                    ScanningProgressView(scraper: scraper)
                } else {
                    LauncherView(
                        targetDate: $targetDate,
                        cachedShowCount: storage.cachedShowsList.count,
                        onOpenCalendar: {
                            Task {
                                await storage.refreshCache()
                                showCalendar = true
                            }
                        },
                        onOptimizedScan: {
                            scraper.runScan(targetDate: targetDate, optimized: true) { doneDate in
                                path.append(.dashboard(initialDate: doneDate))
                            }
                        },
                        onFullScan: {
                            scraper.runScan(targetDate: targetDate, optimized: false) { doneDate in
                                path.append(.dashboard(initialDate: doneDate))
                            }
                        },
                        onOpenDashboard: {
                            path.append(.dashboard(initialDate: targetDate))
                        },
                        onImportPythonista: {
                            showImportOptions = true
                        }
                    )
                }

                if isImporting {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    ProgressView("Importing QFXSuite files...")
                        .padding(20)
                        .background(Color(hex: "#131926"))
                        .cornerRadius(12)
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .dashboard(let initialDate):
                    DashboardView(initialDate: initialDate) { selectedShow in
                        path.append(.seatMap(show: selectedShow))
                    }
                case .seatMap(let show):
                    SeatMapView(show: show)
                }
            }
            .sheet(isPresented: $showCalendar) {
                CalendarModalView(selectedDate: $targetDate, cachedDates: storage.availableDates)
                    .presentationDetents([.medium])
            }
            .confirmationDialog("Import Pythonista Data", isPresented: $showImportOptions, titleVisibility: .visible) {
                Button("Pick Folder (state / seat layout / shows)") {
                    activeImportMode = .folder
                }
                Button("Pick Multiple JSON / CSV Files") {
                    activeImportMode = .files
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Tip: You can also copy folders directly into 'On My iPhone → QFXSuite' inside the iOS Files app.")
            }
            .sheet(item: $activeImportMode) { mode in
                QFXImportSheet(allowFolders: mode == .folder) { urls in
                    activeImportMode = nil
                    guard !urls.isEmpty else { return }
                    isImporting = true
                    Task {
                        let msg = await storage.importPickedURLs(urls)
                        isImporting = false
                        importAlertMsg = msg
                    }
                }
            }
            .alert("Pythonista Import", isPresented: Binding(
                get: { importAlertMsg != nil },
                set: { if !$0 { importAlertMsg = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importAlertMsg ?? "")
            }
            .task {
                storage.ensureBaseFoldersExist()
                await storage.refreshCache()
            }
        }
    }
}

// MARK: - 1. Launcher View
struct LauncherView: View {
    @Binding var targetDate: String
    let cachedShowCount: Int
    let onOpenCalendar: () -> Void
    let onOptimizedScan: () -> Void
    let onFullScan: () -> Void
    let onOpenDashboard: () -> Void
    let onImportPythonista: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 18)
                Text("🎬 QFX Box Office Suite")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Color(hex: "#F9FAFB"))

                Text("Select target date via calendar, run scan, or open cached dashboard")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                HStack(spacing: 10) {
                    Text("Target Date:")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: "#D1D5DB"))

                    TextField("YYYY-MM-DD", text: $targetDate)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 8)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)

                    Button(action: onOpenCalendar) {
                        Text("📅")
                            .font(.system(size: 18))
                            .frame(width: 44, height: 38)
                            .background(Color(hex: "#2563EB"))
                            .cornerRadius(8)
                    }
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                ActionCardButton(
                    title: "⚡ Run Optimized Scan",
                    subtitle: "Skips cached finished shows (30m+ old) & fetches active/upcoming shows fast",
                    color: Color(hex: "#059669"),
                    action: onOptimizedScan
                )

                ActionCardButton(
                    title: "🔍 Run Full Scan",
                    subtitle: "Re-fetches all QFX shows, channels & seat plans from scratch for Target Date",
                    color: Color(hex: "#0F766E"),
                    action: onFullScan
                )

                ActionCardButton(
                    title: "📊 QFX Dashboard (\(QFXHelpers.fmtNp(cachedShowCount)) cached)",
                    subtitle: "Browse cached box office reports, channels & tap shows for live/cached seat map",
                    color: Color(hex: "#2563EB"),
                    action: onOpenDashboard
                )

                ActionCardButton(
                    title: "📥 Import Pythonista Data",
                    subtitle: "Import folders or JSON/CSV files from Pythonista 3 into QFXSuite",
                    color: Color(hex: "#374151"),
                    action: onImportPythonista
                )

                Spacer(minLength: 18)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 480)
        }
    }
}

struct ActionCardButton: View {
    let title: String
    let subtitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(color)
                    .cornerRadius(12)
            }
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#9CA3AF"))
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - 2. Live Scraper Progress View
struct ScanningProgressView: View {
    @ObservedObject var scraper: QFXScraperEngine

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(scraper.statusBanner)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { scraper.cancelScan() }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.red)
            }
            .padding(12)
            .background(Color(hex: "#131926"))

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(scraper.logs.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Color(hex: "#D1D5DB"))
                                .id(idx)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: scraper.logs.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
        }
    }
}

// MARK: - 3. Calendar Modal View
struct CalendarModalView: View {
    @Binding var selectedDate: String
    let cachedDates: Set<String>
    @Environment(\.dismiss) private var dismiss

    @State private var displayYear: Int = Calendar.current.component(.year, from: Date())
    @State private var displayMonth: Int = Calendar.current.component(.month, from: Date())
    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("◀") { shiftMonth(-1) }
                    .frame(width: 38, height: 32)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
                Spacer()
                Text("\(Calendar.current.monthSymbols[displayMonth - 1]) \(String(displayYear))")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("▶") { shiftMonth(1) }
                    .frame(width: 38, height: 32)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                ForEach(weekdays, id: \.self) { wd in
                    Text(wd)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }

                ForEach(Array(daysInMonth().enumerated()), id: \.offset) { _, day in
                    if day == 0 {
                        Color.clear.frame(height: 36)
                    } else {
                        let dStr = String(format: "%04d-%02d-%02d", displayYear, displayMonth, day)
                        let isSel = dStr == selectedDate
                        let isCached = cachedDates.contains(dStr)
                        let isToday = dStr == QFXHelpers.todayString()

                        Button {
                            selectedDate = dStr
                            dismiss()
                        } label: {
                            Text(isCached ? "\(day)•" : "\(day)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(isSel ? Color(hex: "#2563EB") : (isCached ? Color(hex: "#065F46") : Color(hex: "#1F2937")))
                                .cornerRadius(7)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(isToday ? Color(hex: "#60A5FA") : Color.clear, lineWidth: 2)
                                )
                        }
                    }
                }
            }

            Text("Blue: Selected • Green dot: Cached data • Ring: Today")
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#9CA3AF"))

            HStack(spacing: 10) {
                Button("Today (\(QFXHelpers.todayString()))") {
                    selectedDate = QFXHelpers.todayString()
                    dismiss()
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(Color(hex: "#059669"))
                .cornerRadius(8)

                Button("Close") { dismiss() }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .frame(width: 90, height: 36)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
            }
        }
        .padding(16)
        .background(Color(hex: "#131926").ignoresSafeArea())
        .onAppear {
            let parts = selectedDate.split(separator: "-")
            if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]) {
                displayYear = y
                displayMonth = m
            }
        }
    }

    private func shiftMonth(_ delta: Int) {
        displayMonth += delta
        if displayMonth < 1 { displayMonth = 12; displayYear -= 1 }
        if displayMonth > 12 { displayMonth = 1; displayYear += 1 }
    }

    private func daysInMonth() -> [Int] {
        var comps = DateComponents()
        comps.year = displayYear
        comps.month = displayMonth
        comps.day = 1
        let cal = Calendar.current
        guard let firstDate = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstDate) else { return [] }
        let weekday = cal.component(.weekday, from: firstDate)
        return Array(repeating: 0, count: weekday - 1) + Array(range)
    }
}

// MARK: - 4. Dashboard View (In-Memory Fast Filtering)
struct DashboardView: View {
    let initialDate: String
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var selectedDate: String = "ALL"
    @State private var selectedCity: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var statusFilter: String = "ALL"
    @State private var searchQuery: String = ""
    @State private var tabIndex: Int = 0
    @State private var showImportOptions = false
    @State private var activeImportMode: ImportMode?
    @State private var importAlertMsg: String?

    private let statusModes = ["ALL", "STARTED", "UPCOMING"]

    var body: some View {
        VStack(spacing: 8) {
            let filtered = filteredShows()
            let totalGross = filtered.reduce(0.0) { $0 + $1.gross_npr }
            let totalNet = filtered.reduce(0.0) { $0 + $1.net_npr }
            let totalSold = filtered.reduce(0) { $0 + $1.sold }
            let totalBO = filtered.reduce(0) { $0 + $1.boxoffice_sold }
            let totalONL = filtered.reduce(0) { $0 + $1.online_sold }
            let totalCap = filtered.reduce(0) { $0 + $1.capacity }
            let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100 : 0
            let startedCnt = filtered.filter { QFXHelpers.isShowStarted(dateStr: $0.date, timeStr: $0.show_time) }.count

            VStack(alignment: .leading, spacing: 4) {
                Text("Gross: NPR \(QFXHelpers.fmtNp(totalGross))  (Net: \(QFXHelpers.fmtNp(totalNet)))")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Color(hex: "#34D399"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                let chKpi = (totalBO > 0 || totalONL > 0) ? " • BO:\(QFXHelpers.fmtNp(totalBO)) / ONL:\(QFXHelpers.fmtNp(totalONL))" : ""
                Text("\(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)\(chKpi) • \(filtered.count) shows (\(startedCnt) started, \(filtered.count - startedCnt) left)")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                let aggChannels = aggregateChannels(filtered)
                if !aggChannels.isEmpty {
                    Text("Channels: \(aggChannels)")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#60A5FA"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            HStack(spacing: 6) {
                Menu {
                    Button("ALL") { selectedDate = "ALL" }
                    ForEach(validDates(), id: \.self) { d in Button(d) { selectedDate = d } }
                } label: {
                    FilterChipLabel(title: selectedDate == "ALL" ? "Date: ALL" : selectedDate, active: selectedDate != "ALL")
                }

                Menu {
                    Button("ALL") { selectedCity = "ALL" }
                    ForEach(validCities(), id: \.self) { c in Button(c) { selectedCity = c } }
                } label: {
                    FilterChipLabel(title: selectedCity == "ALL" ? "City: ALL" : String(selectedCity.prefix(9)), active: selectedCity != "ALL")
                }

                Menu {
                    Button("ALL") { selectedMovie = "ALL" }
                    ForEach(validMovies(), id: \.self) { m in Button(m) { selectedMovie = m } }
                } label: {
                    FilterChipLabel(title: selectedMovie == "ALL" ? "Movie: ALL" : String(selectedMovie.prefix(9)), active: selectedMovie != "ALL")
                }

                Button {
                    let next = (statusModes.firstIndex(of: statusFilter)! + 1) % statusModes.count
                    statusFilter = statusModes[next]
                } label: {
                    FilterChipLabel(
                        title: statusFilter == "ALL" ? "All Shows" : (statusFilter == "STARTED" ? "Started" : "Upcoming"),
                        active: statusFilter != "ALL",
                        customColor: statusFilter == "STARTED" ? Color(hex: "#047857") : (statusFilter == "UPCOMING" ? Color(hex: "#B45309") : nil)
                    )
                }
            }

            TextField("Filter cinema, movie, hall, channel, ss_id, or time...", text: $searchQuery)
                .font(.system(size: 13))
                .padding(9)
                .background(Color(hex: "#161B26"))
                .cornerRadius(8)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            Picker("Tab", selection: $tabIndex) {
                Text("Movies").tag(0)
                Text("Cities").tag(1)
                Text("Cinemas").tag(2)
                Text("Shows").tag(3)
            }
            .pickerStyle(.segmented)

            List {
                if tabIndex == 0 {
                    ForEach(Array(aggregateMovies(filtered).enumerated()), id: \.element.key) { idx, item in
                        Button {
                            selectedMovie = item.key
                            tabIndex = 3
                        } label: {
                            AggRowView(title: "#\(idx + 1) \(item.key)", stats: item.value)
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                } else if tabIndex == 1 {
                    ForEach(Array(aggregateCities(filtered).enumerated()), id: \.element.key) { idx, item in
                        Button {
                            selectedCity = item.key
                            searchQuery = ""
                            tabIndex = 2
                        } label: {
                            AggRowView(title: "#\(idx + 1) \(item.key)", stats: item.value)
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                } else if tabIndex == 2 {
                    ForEach(Array(aggregateCinemas(filtered).enumerated()), id: \.element.key) { idx, item in
                        Button {
                            searchQuery = item.cinema
                            tabIndex = 3
                        } label: {
                            AggRowView(title: "#\(idx + 1) \(item.cinema) (\(item.city))", stats: item.stats)
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                } else {
                    ForEach(groupedShowsByCinema(filtered), id: \.header) { group in
                        Section(header: Text(group.header).font(.system(size: 11, weight: .bold)).foregroundColor(Color(hex: "#93C5FD"))) {
                            ForEach(group.shows) { s in
                                let started = QFXHelpers.isShowStarted(dateStr: s.date, timeStr: s.show_time)
                                Button {
                                    onSelectShow(s)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(s.date) • \(s.hall) • \(s.show_time) — \(s.movie) (\(s.format))\(s.is_new ? " [NEW]" : "")\(s.has_seat_snapshot ? " [SNAP]" : "")")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(started ? Color(hex: "#9CA3AF") : Color(hex: "#F3F4F6"))
                                        let ch = (s.boxoffice_sold > 0 || s.online_sold > 0) ? " | BO:\(s.boxoffice_sold) ONL:\(s.online_sold)" : ""
                                        Text("[\(started ? "● STARTED" : "○ UPCOMING")] ID:\(s.ss_id) • \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%)\(ch) | NPR \(QFXHelpers.fmtNp(s.gross_npr))")
                                            .font(.system(size: 11))
                                            .foregroundColor(Color(hex: "#9CA3AF"))
                                    }
                                }
                                .listRowBackground(Color(hex: "#161B26"))
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, 12)
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("QFX Box Office")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Copy") { copySummary(filteredShows()) }
                Button("Reset") { resetFilters() }
                Button("Reload") {
                    Task { await storage.refreshCache(force: true) }
                }
                Button("Import") { showImportOptions = true }
            }
        }
        .confirmationDialog("Import Pythonista Data", isPresented: $showImportOptions, titleVisibility: .visible) {
            Button("Pick Folder (state / seat layout / shows)") {
                activeImportMode = .folder
            }
            Button("Pick Multiple JSON / CSV Files") {
                activeImportMode = .files
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $activeImportMode) { mode in
            QFXImportSheet(allowFolders: mode == .folder) { urls in
                activeImportMode = nil
                guard !urls.isEmpty else { return }
                Task {
                    importAlertMsg = await storage.importPickedURLs(urls)
                }
            }
        }
        .alert("Import Complete", isPresented: Binding(
            get: { importAlertMsg != nil },
            set: { if !$0 { importAlertMsg = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importAlertMsg ?? "")
        }
        .task {
            await storage.refreshCache()
            let dates = validDates()
            if dates.contains(initialDate) {
                selectedDate = initialDate
            } else if let first = dates.first {
                selectedDate = first
            }
        }
    }

    private func resetFilters() {
        selectedDate = validDates().first ?? "ALL"
        selectedCity = "ALL"
        selectedMovie = "ALL"
        statusFilter = "ALL"
        searchQuery = ""
        tabIndex = 0
    }

    private func validDates() -> [String] { Array(Set(storage.cachedShowsList.map(\.date))).sorted(by: >) }
    private func validCities() -> [String] {
        Array(Set(storage.cachedShowsList.filter { (selectedDate == "ALL" || $0.date == selectedDate) && (selectedMovie == "ALL" || $0.movie == selectedMovie) }.map(\.city))).sorted()
    }
    private func validMovies() -> [String] {
        Array(Set(storage.cachedShowsList.filter { (selectedDate == "ALL" || $0.date == selectedDate) && (selectedCity == "ALL" || $0.city == selectedCity) }.map(\.movie))).sorted()
    }

    private func filteredShows() -> [ShowRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Date()
        return storage.cachedShowsList.filter { s in
            if selectedDate != "ALL" && s.date != selectedDate { return false }
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            let started = QFXHelpers.isShowStarted(dateStr: s.date, timeStr: s.show_time, now: now)
            if statusFilter == "STARTED" && !started { return false }
            if statusFilter == "UPCOMING" && started { return false }
            if !q.isEmpty {
                let hay = "\(s.ss_id) \(s.date) \(s.city) \(s.cinema) \(s.hall) \(s.movie) \(s.show_time) \(s.format) \(s.channel_breakdown)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private func aggregateChannels(_ shows: [ShowRecord]) -> String {
        var counts: [String: Int] = [:]
        for s in shows {
            let map = s.channel_counts.isEmpty ? QFXHelpers.parseChannelBreakdownString(s.channel_breakdown) : s.channel_counts
            for (k, v) in map { counts[k, default: 0] += v }
        }
        return QFXHelpers.formatChannelBreakdown(counts)
    }

    struct AggStats {
        var shows = 0, sold = 0, bo = 0, onl = 0, cap = 0
        var gross = 0.0
    }

    private func aggregateMovies(_ shows: [ShowRecord]) -> [(key: String, value: AggStats)] {
        var map: [String: AggStats] = [:]
        for s in shows {
            var st = map[s.movie, default: AggStats()]
            st.shows += 1; st.sold += s.sold; st.bo += s.boxoffice_sold; st.onl += s.online_sold; st.cap += s.capacity; st.gross += s.gross_npr
            map[s.movie] = st
        }
        return map.sorted { $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.value.sold > $1.value.sold }
    }

    private func aggregateCities(_ shows: [ShowRecord]) -> [(key: String, value: AggStats)] {
        var map: [String: AggStats] = [:]
        for s in shows {
            var st = map[s.city, default: AggStats()]
            st.shows += 1; st.sold += s.sold; st.bo += s.boxoffice_sold; st.onl += s.online_sold; st.cap += s.capacity; st.gross += s.gross_npr
            map[s.city] = st
        }
        return map.sorted { $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.key < $1.key }
    }

    private func aggregateCinemas(_ shows: [ShowRecord]) -> [(key: String, cinema: String, city: String, stats: AggStats)] {
        var map: [String: (cinema: String, city: String, stats: AggStats)] = [:]
        for s in shows {
            let k = "\(s.city)|\(s.cinema)"
            var entry = map[k, default: (s.cinema, s.city, AggStats())]
            entry.stats.shows += 1; entry.stats.sold += s.sold; entry.stats.bo += s.boxoffice_sold; entry.stats.onl += s.online_sold; entry.stats.cap += s.capacity; entry.stats.gross += s.gross_npr
            map[k] = entry
        }
        return map.map { ($0.key, $0.value.cinema, $0.value.city, $0.value.stats) }
            .sorted { $0.stats.gross > $1.stats.gross }
    }

    private func groupedShowsByCinema(_ shows: [ShowRecord]) -> [(header: String, shows: [ShowRecord])] {
        let grouped = Dictionary(grouping: shows) { "\($0.cinema) (\($0.city))" }
        return grouped.keys.sorted().map { key in
            let list = grouped[key]!.sorted { a, b in
                if a.date != b.date { return a.date < b.date }
                let ha = QFXHelpers.hallSortKey(a.hall), hb = QFXHelpers.hallSortKey(b.hall)
                if ha != hb { return ha < hb }
                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
            }
            let sold = list.reduce(0) { $0 + $1.sold }
            let cap = list.reduce(0) { $0 + $1.capacity }
            let gross = list.reduce(0.0) { $0 + $1.gross_npr }
            let occ = cap > 0 ? Int((Double(sold) / Double(cap) * 100).rounded()) : 0
            return ("\(key) • \(QFXHelpers.fmtNp(sold))/\(QFXHelpers.fmtNp(cap)) (\(occ)%) • NPR \(QFXHelpers.fmtNp(gross))", list)
        }
    }

    private func copySummary(_ shows: [ShowRecord]) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100 : 0
        let onlPct = totalSold > 0 ? Double(totalONL) / Double(totalSold) * 100 : 0

        var lines = [
            "🎬 QFX Box Office (\(selectedDate) | City: \(selectedCity) | \(statusFilter))",
            "Total: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%) | BO: \(QFXHelpers.fmtNp(totalBO)) vs Online: \(QFXHelpers.fmtNp(totalONL)) (\(String(format: "%.1f", onlPct))%) | Gross: NPR \(QFXHelpers.fmtNp(totalGross))",
            ""
        ]
        for (idx, item) in aggregateMovies(shows).enumerated() {
            let m = item.value
            let ch = (m.bo > 0 || m.onl > 0) ? " [BO:\(QFXHelpers.fmtNp(m.bo)) / ONL:\(QFXHelpers.fmtNp(m.onl))]" : ""
            lines.append("\(idx + 1). \(item.key): \(QFXHelpers.fmtNp(m.sold)) tix\(ch) | NPR \(QFXHelpers.fmtNp(m.gross)) (\(m.shows) shows)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
    }
}

struct FilterChipLabel: View {
    let title: String
    let active: Bool
    var customColor: Color? = nil

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(customColor ?? (active ? Color(hex: "#1D4ED8") : Color(hex: "#1F2937")))
            .cornerRadius(8)
    }
}

struct AggRowView: View {
    let title: String
    let stats: DashboardView.AggStats

    var body: some View {
        let occ = stats.cap > 0 ? Double(stats.sold) / Double(stats.cap) * 100 : 0
        let tot = stats.bo + stats.onl
        let ch = tot > 0 ? " | BO:\(QFXHelpers.fmtNp(stats.bo)) ONL:\(QFXHelpers.fmtNp(stats.onl)) (\(Int((Double(stats.onl) / Double(tot) * 100).rounded()))%)" : ""
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color(hex: "#F3F4F6"))
            Text("NPR \(QFXHelpers.fmtNp(stats.gross))  |  \(QFXHelpers.fmtNp(stats.sold))/\(QFXHelpers.fmtNp(stats.cap)) (\(String(format: "%.1f", occ))%)\(ch)  |  \(stats.shows) shows")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#9CA3AF"))
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 5. Live & Cached Interactive Seat Map View
struct SeatMapView: View {
    let show: ShowRecord

    @State private var seats: [SeatItem] = []
    @State private var sourceLabel: String = "Loading..."
    @State private var isLive = false
    @State private var isLoading = true
    @State private var colorMode: String = "CHANNEL"
    @State private var selectedSeat: SeatItem?
    @StateObject private var webSession = QFXWebSession()

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(show.format.isEmpty ? show.movie : "\(show.movie) (\(show.format))")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(hex: "#F9FAFB"))

                Text("\(show.cinema) (\(show.city)) • \(show.hall) • \(show.date) \(show.show_time)")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#9CA3AF"))

                let sold = seats.filter(\.sold).count
                let bo = seats.filter { $0.sold && $0.group == "BOXOFFICE" }.count
                let onl = seats.filter { $0.sold && $0.group == "ONLINE" }.count
                let gross = seats.filter(\.sold).reduce(0.0) { $0 + $1.price }
                let occ = seats.isEmpty ? 0 : Double(sold) / Double(seats.count) * 100
                let onlPct = sold > 0 ? Double(onl) / Double(sold) * 100 : 0

                Text("\(sourceLabel): \(sold)/\(seats.count) (\(String(format: "%.1f", occ))%) • BO: \(bo) | ONL: \(onl) (\(Int(onlPct.rounded()))%) • NPR \(QFXHelpers.fmtNp(gross))")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(isLive ? Color(hex: "#34D399") : Color(hex: "#FBBF24"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            HStack {
                LegendPill(color: Color(hex: "#10B981"), label: "Available")
                Spacer()
                LegendPill(color: Color(hex: "#EF4444"), label: colorMode == "CHANNEL" ? "Box Office" : "Sold")
                Spacer()
                LegendPill(color: colorMode == "CHANNEL" ? Color(hex: "#3B82F6") : Color(hex: "#F59E0B"), label: colorMode == "CHANNEL" ? "Online" : "Hold/Res")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color(hex: "#161B26"))
            .cornerRadius(8)

            if isLoading {
                Spacer()
                ProgressView("Fetching live seat layout...")
                Spacer()
            } else if seats.isEmpty {
                Spacer()
                Text("0 seat records returned & no cached snapshot")
                    .foregroundColor(Color(hex: "#F87171"))
                Spacer()
            } else {
                ScrollView([.horizontal, .vertical]) {
                    VStack(spacing: 14) {
                        Text("▲    S C R E E N    ▲")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))
                            .frame(width: 260, height: 24)
                            .background(Color(hex: "#1E3A8A"))
                            .cornerRadius(8)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(groupedRows(), id: \.key) { row in
                                HStack(spacing: 5) {
                                    Text(row.label)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                        .frame(width: 28)

                                    ForEach(row.items) { seat in
                                        Button {
                                            selectedSeat = seat
                                        } label: {
                                            Text(seat.seat)
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundColor(seatForeground(seat))
                                                .frame(width: 36, height: 26)
                                                .background(seatBackground(seat))
                                                .cornerRadius(5)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 5)
                                                        .stroke(selectedSeat?.id == seat.id ? Color.white : Color.clear, lineWidth: 2)
                                                )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .background(Color(hex: "#0E131D"))
                .cornerRadius(12)
            }

            VStack(spacing: 3) {
                if let s = selectedSeat {
                    if s.sold {
                        Text("Seat \(s.seat)  •  SOLD via \(s.channel.isEmpty ? "UNKNOWN" : s.channel) [\(s.group)]")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(s.group == "BOXOFFICE" ? Color(hex: "#F87171") : Color(hex: "#60A5FA"))
                    } else if s.hold {
                        Text("Seat \(s.seat)  •  HOLD (\(s.status))  •  \(s.tier)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#FBBF24"))
                    } else {
                        Text("Seat \(s.seat)  •  AVAILABLE  •  \(s.tier)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                    Text("\(s.tier)  •  Gross: NPR \(QFXHelpers.fmtNp(s.price)) (Net: NPR \(QFXHelpers.fmtNp(s.net)))  •  Row \(s.row ?? 0), Col \(s.col ?? 0)")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                } else {
                    Text("Tap any seat tile above to inspect channel & price")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(hex: "#F3F4F6"))
                    Text("BOXOFFICE vs WEBSITE USER / APP USER / Esewa API / KHALTI API")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(10)
            .background(Color(hex: "#131926"))
            .cornerRadius(10)
        }
        .padding(.horizontal, 12)
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("ID:\(show.ss_id) • \(show.hall)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(colorMode == "CHANNEL" ? "Channel" : "Status") {
                    colorMode = (colorMode == "CHANNEL") ? "STATUS" : "CHANNEL"
                }
                Button("Copy") { copySeatSummary() }
                Button("Reload") {
                    Task { await loadSeats() }
                }
            }
        }
        .task { await loadSeats() }
    }

    private func loadSeats() async {
        isLoading = true
        // Instant cached render first if show already passed, then refresh live if available
        if let cached = QFXStorage.shared.loadSeatSnapshot(for: show) {
            seats = cached.seat_snapshot
            isLive = false
            sourceLabel = "CACHED SNAPSHOT"
            isLoading = false
        }

        await webSession.ensureSessionReady()
        let token = await webSession.extractToken()

        if let payload = try? await webSession.fetchJSON(url: "\(QFXConfig.seatLayoutURL)/\(show.ss_id)", token: token, retries: 2),
           let records = payload["Records"] as? [[String: Any]], !records.isEmpty {
            var parsed: [SeatItem] = []
            for s in records {
                let name = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let srt = (s["srt_name"] as? String ?? "").lowercased()
                if name.isEmpty || srt == "no seat" { continue }
                let stStr = "\(s["sl_seat_status"] ?? "0")"
                let isDone = (s["is_booking_done"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
                let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
                let isHold = !isSold && !["0", "", "available"].contains(stStr.lowercased())
                let rawCh = (s["booking_channel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let chId = s["booking_channel_id"] != nil ? "\(s["booking_channel_id"]!)" : nil
                let bCol = (s["booking_color"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let grp = isSold ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol) : "AVAILABLE"
                let posPrice = s["posSeatPrice"] as? [String: Any]
                let price = (s["seat_price"] as? Double) ?? Double("\(s["seat_price"] ?? "")") ?? (posPrice?["seat_price"] as? Double) ?? 0
                let net = (s["seat_net_price"] as? Double) ?? Double("\(s["seat_net_price"] ?? "")") ?? (posPrice?["seat_net_price"] as? Double) ?? 0

                parsed.append(SeatItem(
                    seat: name,
                    row: (s["sl_row_num"] as? Int) ?? (s["sl_row_index"] as? Int),
                    col: (s["sl_col_num"] as? Int) ?? (s["sl_col_index"] as? Int),
                    tier: (s["sst_seat_type"] as? String ?? "Standard").trimmingCharacters(in: .whitespaces),
                    price: price, net: net, sold: isSold, hold: isHold,
                    status: stStr, channel: rawCh, channel_id: chId, group: grp
                ))
            }
            if !parsed.isEmpty {
                seats = parsed
                isLive = true
                let df = DateFormatter(); df.dateFormat = "h:mm:ss a"
                sourceLabel = "LIVE (\(df.string(from: Date())))"
            }
        }
        isLoading = false
    }

    private func copySeatSummary() {
        let sold = seats.filter(\.sold).count
        let avail = seats.filter { !$0.sold && !$0.hold }.count
        let hold = seats.filter(\.hold).count
        let bo = seats.filter { $0.sold && $0.group == "BOXOFFICE" }.count
        let onl = seats.filter { $0.sold && $0.group == "ONLINE" }.count
        let gross = seats.filter(\.sold).reduce(0.0) { $0 + $1.price }
        let net = seats.filter(\.sold).reduce(0.0) { $0 + $1.net }
        let occ = seats.isEmpty ? 0 : Double(sold) / Double(seats.count) * 100
        let onlPct = sold > 0 ? Double(onl) / Double(sold) * 100 : 0

        let text = [
            "🎟️ Seat Map (\(sourceLabel)) — \(show.movie) (\(show.format)) [ID:\(show.ss_id)]",
            "📍 \(show.cinema) (\(show.city)) | \(show.hall)",
            "🕒 \(show.date) \(show.show_time)",
            "📊 Sold: \(QFXHelpers.fmtNp(sold))/\(QFXHelpers.fmtNp(seats.count)) (\(String(format: "%.1f", occ))%) | Avail: \(QFXHelpers.fmtNp(avail)) | Hold: \(QFXHelpers.fmtNp(hold))",
            "🎫 Channels: Box Office \(QFXHelpers.fmtNp(bo)) vs Online \(QFXHelpers.fmtNp(onl)) (\(String(format: "%.1f", onlPct))%)",
            "💰 Gross: NPR \(QFXHelpers.fmtNp(gross)) | Net: NPR \(QFXHelpers.fmtNp(net))"
        ].joined(separator: "\n")
        UIPasteboard.general.string = text
    }

    struct SeatRowGroup {
        let key: String
        let label: String
        let items: [SeatItem]
    }

    private func groupedRows() -> [SeatRowGroup] {
        var order: [String] = []
        var buckets: [String: [SeatItem]] = [:]
        for s in seats {
            let letter = QFXHelpers.extractRowLetter(s.seat)
            let pod = QFXHelpers.hasPodSuffix(s.seat)
            let key = "\(letter)_\(pod)_\(s.tier.lowercased())"
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(s)
        }
        return order.map { k in
            let sorted = buckets[k]!.sorted { a, b in
                let ca = a.col ?? 9999, cb = b.col ?? 9999
                if ca != cb { return ca < cb }
                return QFXHelpers.naturalSeatNumber(a.seat) < QFXHelpers.naturalSeatNumber(b.seat)
            }
            let lbl = QFXHelpers.extractRowLetter(sorted.first?.seat ?? "")
            return SeatRowGroup(key: k, label: lbl, items: sorted)
        }
    }

    private func seatBackground(_ s: SeatItem) -> Color {
        if s.sold {
            if colorMode == "CHANNEL" && s.group == "ONLINE" { return Color(hex: "#3B82F6") }
            return Color(hex: "#EF4444")
        }
        if s.hold { return Color(hex: "#F59E0B") }
        return Color(hex: "#10B981")
    }

    private func seatForeground(_ s: SeatItem) -> Color {
        if s.sold { return .white }
        if s.hold { return Color(hex: "#111827") }
        return Color(hex: "#052E16")
    }
}

struct LegendPill: View {
    let color: Color
    let label: String
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 12, height: 12)
            Text(label).font(.system(size: 11, weight: .bold)).foregroundColor(Color(hex: "#E5E7EB"))
        }
    }
}

// MARK: - Hex Color Extension
extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}