import Foundation

enum QFXConfig {
    static let baseAPI = "https://web-api.qfxcinemas.com/api/v3/external"
    static let websiteBaseAPI = "https://website-api.qfxcinemas.com/api/v3/external"
    static let cinemasURL = "\(baseAPI)/cinemas"
    static let nowShowingURL = "\(baseAPI)/now-showing-movies"
    static let movieShowsURL = "\(baseAPI)/movie-shows"
    static let seatLayoutURL = "\(baseAPI)/seat-layout"
    static let scheduleDetailsURL = "\(websiteBaseAPI)/schedule-details"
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
        "seat_layout": "seat layout",
        "hall_layouts": "hall_layouts"
    ]
}

// MARK: - Pure Geometry Auditorium Blueprint (Stored Once per seat_layout_id)
struct HallSeatTemplate: Codable, Hashable {
    let seat: String
    let row: Int?
    let col: Int?
    let tier: String
}

struct HallLayoutBlueprint: Codable {
    let layout_key: String
    let seat_layout_id: String
    let cinema_id: String
    let screen_id: String
    let city: String
    let cinema: String
    let hall: String
    let capacity: Int
    let updated_at: String
    let seats: [HallSeatTemplate]
}

// MARK: - Compact Per-Show Seat Delta (Only Sold / Hold / Non-Tier-Default Seats)
struct CompactSeatState: Codable, Hashable {
    let seat: String
    let sold: Bool
    let hold: Bool
    let status: String
    let channel: String
    let channel_id: String?
    let group: String
    let price: Double?
    let net: Double?
}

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
    let cinema_id: String
    let screen_id: String
    let seat_layout_id: String
    let layout_ref: String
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
    let tier_prices: [String: Double]
    let tier_nets: [String: Double]
    let channel_counts: [String: Int]
    let channel_breakdown: String
    let snapshot_saved_at: String
    let seat_states: [CompactSeatState]
    let seat_snapshot: [SeatItem]

    enum CodingKeys: String, CodingKey {
        case ss_id, cinema_id, screen_id, seat_layout_id, layout_ref, date, city, cinema, hall, movie, format, show_time
        case capacity, sold, boxoffice_sold, online_sold, gross_npr, net_npr
        case tier_prices, tier_nets, channel_counts, channel_breakdown, snapshot_saved_at, seat_states, seat_snapshot
    }

    init(
        ss_id: String,
        cinema_id: String = "",
        screen_id: String = "",
        seat_layout_id: String = "",
        layout_ref: String = "",
        date: String,
        city: String,
        cinema: String,
        hall: String,
        movie: String,
        format: String,
        show_time: String,
        capacity: Int,
        sold: Int,
        boxoffice_sold: Int,
        online_sold: Int,
        gross_npr: Double,
        net_npr: Double,
        tier_prices: [String: Double] = [:],
        tier_nets: [String: Double] = [:],
        channel_counts: [String: Int],
        channel_breakdown: String,
        snapshot_saved_at: String,
        seat_states: [CompactSeatState] = [],
        seat_snapshot: [SeatItem] = []
    ) {
        self.ss_id = ss_id
        self.cinema_id = cinema_id
        self.screen_id = screen_id
        self.seat_layout_id = seat_layout_id
        self.layout_ref = layout_ref
        self.date = date
        self.city = city
        self.cinema = cinema
        self.hall = hall
        self.movie = movie
        self.format = format
        self.show_time = show_time
        self.capacity = capacity
        self.sold = sold
        self.boxoffice_sold = boxoffice_sold
        self.online_sold = online_sold
        self.gross_npr = gross_npr
        self.net_npr = net_npr
        self.tier_prices = tier_prices
        self.tier_nets = tier_nets
        self.channel_counts = channel_counts
        self.channel_breakdown = channel_breakdown
        self.snapshot_saved_at = snapshot_saved_at
        self.seat_states = seat_states
        self.seat_snapshot = seat_snapshot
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
        if let s = try? c.decode(String.self, forKey: .cinema_id) {
            cinema_id = s
        } else if let i = try? c.decode(Int.self, forKey: .cinema_id) {
            cinema_id = String(i)
        } else {
            cinema_id = ""
        }
        if let s = try? c.decode(String.self, forKey: .screen_id) {
            screen_id = s
        } else if let i = try? c.decode(Int.self, forKey: .screen_id) {
            screen_id = String(i)
        } else {
            screen_id = ""
        }
        if let s = try? c.decode(String.self, forKey: .seat_layout_id) {
            seat_layout_id = s
        } else if let i = try? c.decode(Int.self, forKey: .seat_layout_id) {
            seat_layout_id = String(i)
        } else {
            seat_layout_id = ""
        }
        layout_ref = (try? c.decode(String.self, forKey: .layout_ref)) ?? ""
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
        tier_prices = (try? c.decode([String: Double].self, forKey: .tier_prices)) ?? [:]
        tier_nets = (try? c.decode([String: Double].self, forKey: .tier_nets)) ?? [:]
        channel_counts = (try? c.decode([String: Int].self, forKey: .channel_counts)) ?? [:]
        channel_breakdown = (try? c.decode(String.self, forKey: .channel_breakdown)) ?? ""
        snapshot_saved_at = (try? c.decode(String.self, forKey: .snapshot_saved_at)) ?? ""
        seat_states = (try? c.decode([CompactSeatState].self, forKey: .seat_states)) ?? []
        seat_snapshot = (try? c.decode([SeatItem].self, forKey: .seat_snapshot)) ?? []
    }
}

struct ShowRecord: Codable, Identifiable, Hashable {
    var id: String { "\(date)_\(ss_id)" }
    var date: String
    var ss_id: String
    var cinema_id: String
    var screen_id: String
    var seat_layout_id: String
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
        case date, ss_id, cinema_id, screen_id, seat_layout_id, is_new, city, cinema, hall, movie, format, show_time
        case capacity, sold, boxoffice_sold, online_sold, other_sold
        case boxoffice_gross, online_gross, channel_counts, channel_gross
        case channel_breakdown, has_seat_snapshot, snapshot_saved_at
        case ticket_prices, gross_npr, net_npr, occupancy_pct, discovery_url
    }

    init(
        date: String,
        ss_id: String,
        cinema_id: String = "",
        screen_id: String = "",
        seat_layout_id: String = "",
        is_new: Bool,
        city: String,
        cinema: String,
        hall: String,
        movie: String,
        format: String,
        show_time: String,
        capacity: Int,
        sold: Int,
        boxoffice_sold: Int,
        online_sold: Int,
        other_sold: Int,
        boxoffice_gross: Double,
        online_gross: Double,
        channel_counts: [String: Int],
        channel_gross: [String: Double],
        channel_breakdown: String,
        has_seat_snapshot: Bool,
        snapshot_saved_at: String,
        ticket_prices: String,
        gross_npr: Double,
        net_npr: Double,
        occupancy_pct: Double,
        discovery_url: String
    ) {
        self.date = date
        self.ss_id = ss_id
        self.cinema_id = cinema_id
        self.screen_id = screen_id
        self.seat_layout_id = seat_layout_id
        self.is_new = is_new
        self.city = city
        self.cinema = cinema
        self.hall = hall
        self.movie = movie
        self.format = format
        self.show_time = show_time
        self.capacity = capacity
        self.sold = sold
        self.boxoffice_sold = boxoffice_sold
        self.online_sold = online_sold
        self.other_sold = other_sold
        self.boxoffice_gross = boxoffice_gross
        self.online_gross = online_gross
        self.channel_counts = channel_counts
        self.channel_gross = channel_gross
        self.channel_breakdown = channel_breakdown
        self.has_seat_snapshot = has_seat_snapshot
        self.snapshot_saved_at = snapshot_saved_at
        self.ticket_prices = ticket_prices
        self.gross_npr = gross_npr
        self.net_npr = net_npr
        self.occupancy_pct = occupancy_pct
        self.discovery_url = discovery_url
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
        if let strCid = try? c.decode(String.self, forKey: .cinema_id) {
            cinema_id = strCid
        } else if let intCid = try? c.decode(Int.self, forKey: .cinema_id) {
            cinema_id = String(intCid)
        } else {
            cinema_id = ""
        }
        if let strSid = try? c.decode(String.self, forKey: .screen_id) {
            screen_id = strSid
        } else if let intSid = try? c.decode(Int.self, forKey: .screen_id) {
            screen_id = String(intSid)
        } else {
            screen_id = ""
        }
        if let strSlid = try? c.decode(String.self, forKey: .seat_layout_id) {
            seat_layout_id = strSlid
        } else if let intSlid = try? c.decode(Int.self, forKey: .seat_layout_id) {
            seat_layout_id = String(intSlid)
        } else {
            seat_layout_id = ""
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