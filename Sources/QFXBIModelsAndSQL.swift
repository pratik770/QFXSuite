import Foundation

// MARK: - Pricing Accuracy Classification (Phase 2)
enum ShowPricingState: String, Sendable {
    case validPriced        // sold > 0 && gross > 0 (included in ATP)
    case zeroSold           // sold == 0 && capacity > 0
    case pricePending       // sold > 0 && gross <= 0 (excluded from ATP; seats preserved)
    case freeOrComp         // explicit free/comp marker && sold > 0 && gross <= 0
    case cancelledOrInvalid // capacity <= 0
}

enum QFXPricingAudit {
    static func classify(_ show: ShowRecord) -> ShowPricingState {
        if show.capacity <= 0 {
            return .cancelledOrInvalid
        }
        if show.sold <= 0 {
            return .zeroSold
        }
        if show.gross_npr > 0 {
            return .validPriced
        }
        let meta = (show.ticket_prices + " " + show.channel_breakdown).uppercased()
        if meta.contains("FREE") || meta.contains("COMP") || meta.contains("COMPLIMENTARY") {
            return .freeOrComp
        }
        return .pricePending
    }

    /// Deduplicates shows by `ss_id`, keeping the highest-fidelity record.
    static func deduplicate(_ shows: [ShowRecord]) -> [ShowRecord] {
        var map: [String: ShowRecord] = [:]
        map.reserveCapacity(shows.count)
        for show in shows {
            let key = show.ss_id.isEmpty ? show.id : show.ss_id
            guard let existing = map[key] else {
                map[key] = show
                continue
            }
            if show.has_seat_snapshot && !existing.has_seat_snapshot {
                map[key] = show
            } else if show.has_seat_snapshot == existing.has_seat_snapshot {
                if show.gross_npr > existing.gross_npr {
                    map[key] = show
                } else if show.gross_npr == existing.gross_npr && show.sold > existing.sold {
                    map[key] = show
                }
            }
        }
        return Array(map.values)
    }
}

// MARK: - Date Presets & Global Filter System (Subphase 3A + Nepal FY)
enum BIDatePreset: String, CaseIterable, Identifiable, Sendable {
    case last7 = "7D"
    case last30 = "30D"
    case last90 = "90D"
    case ytd = "YTD"
    case nepalFY = "FY (NP)"
    case all = "All"
    case custom = "Custom"

    var id: String { rawValue }
}

enum BISalesChannelFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL"
    case boxOffice = "Box Office"
    case online = "Online"

    var id: String { rawValue }
}

enum BIShowtimeSlotFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL"
    case morning = "Morning"
    case matinee = "Matinee"
    case evening = "Evening"
    case night = "Night"

    var id: String { rawValue }

    static func classify(showTime: String) -> BIShowtimeSlotFilter {
        let mins = QFXHelpers.parseTimeMinutes(showTime)
        if mins < 12 * 60 { return .morning }
        if mins < 16 * 60 { return .matinee }
        if mins < 20 * 60 { return .evening }
        return .night
    }
}

struct BIGlobalFilter: Equatable, Sendable {
    var preset: BIDatePreset = .last30
    var selectedNepalFY: String = "CURRENT" // e.g. "2081/82", "2082/83", "2083/84"
    var customStart: String = QFXHelpers.todayString()
    var customEnd: String = QFXHelpers.todayString()
    var city: String = "ALL"
    var branch: String = "ALL"
    var movie: String = "ALL"
    var language: String = "ALL"
    var genre: String = "ALL"
    var screen: String = "ALL"
    var showtime: BIShowtimeSlotFilter = .all
    var channel: BISalesChannelFilter = .all

    var activeFilterCount: Int {
        var c = 0
        if city != "ALL" { c += 1 }
        if branch != "ALL" { c += 1 }
        if movie != "ALL" { c += 1 }
        if language != "ALL" { c += 1 }
        if genre != "ALL" { c += 1 }
        if screen != "ALL" { c += 1 }
        if showtime != .all { c += 1 }
        if channel != .all { c += 1 }
        return c
    }

    var signature: String {
        "\(preset.rawValue)|\(selectedNepalFY)|\(customStart)|\(customEnd)|\(city)|\(branch)|\(movie)|\(language)|\(genre)|\(screen)|\(showtime.rawValue)|\(channel.rawValue)"
    }

    mutating func clearAll(keepDatePreset: Bool = true) {
        if !keepDatePreset {
            preset = .last30
            selectedNepalFY = "CURRENT"
        }
        city = "ALL"
        branch = "ALL"
        movie = "ALL"
        language = "ALL"
        genre = "ALL"
        screen = "ALL"
        showtime = .all
        channel = .all
    }
}

// MARK: - BI Result Models
struct BIOverviewKPI: Sendable {
    let totalGross: Double
    let totalNet: Double
    let totalSold: Int
    let totalCapacity: Int
    let totalShows: Int
    let moviesTracked: Int
    let avgOccupancy: Double
    let avgTicketPrice: Double
    let avgRevenuePerShow: Double
    let revPerAvailableSeat: Double
    let boSold: Int
    let onlSold: Int
    let otherSold: Int
    let boGross: Double
    let onlGross: Double
    let pricePendingShows: Int
    let pricePendingSold: Int
    let freeShows: Int
    let freeTickets: Int
    let cancelledShows: Int
    let weekdayGross: Double
    let weekdayShows: Int
    let weekendGross: Double
    let weekendShows: Int
    let bestMovie: (name: String, gross: Double)?
    let bestDay: (date: String, gross: Double)?
    let bestBranch: (name: String, gross: Double)?

    var boSharePct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(boSold) / Double(tot)) * 100.0 : 0
    }

    var onlSharePct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(onlSold) / Double(tot)) * 100.0 : 0
    }
}

struct BIDailyPoint: Identifiable, Sendable {
    var id: String { date }
    let date: String
    let gross: Double
    let net: Double
    let sold: Int
    let capacity: Int
    let shows: Int
}

struct BIMovieMetric: Identifiable, Sendable {
    var id: String { movie }
    let movie: String
    let totalGross: Double
    let totalNet: Double
    let totalSold: Int
    let totalCapacity: Int
    let totalShows: Int
    let activeDays: Int
    let occupancy: Double
    let atp: Double
    let boSold: Int
    let onlSold: Int
    let pricePendingShows: Int
    let openingDayGross: Double
    let openingWeekendGross: Double
    let week1Gross: Double
    let week2Gross: Double
    let week3Gross: Double
    let remainingGross: Double
    let wowRetentionPct: Double
    let longevityScore: Double
    let classification: String
    let bestShowtime: String
    let bestDay: String

    var onlSharePct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(onlSold) / Double(tot)) * 100.0 : 0
    }
}

struct BIBranchMetric: Identifiable, Sendable {
    var id: String { branch }
    let branch: String
    let city: String
    let screenCount: Int
    let totalShows: Int
    let gross: Double
    let net: Double
    let sold: Int
    let capacity: Int
    let occupancy: Double
    let atp: Double
    let boSold: Int
    let onlSold: Int
    let revPerScreen: Double
    let topMovie: String

    var boSharePct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(boSold) / Double(tot)) * 100.0 : 0
    }

    var onlSharePct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(onlSold) / Double(tot)) * 100.0 : 0
    }
}

struct BICumulativePoint: Identifiable, Sendable {
    var id: String { "\(movie)|\(dayNumber)" }
    let movie: String
    let dayNumber: Int
    let cumulativeGross: Double
}

struct BIShowtimeCell: Identifiable, Sendable {
    var id: String { "\(weekdayIndex)-\(hourBucket)" }
    let weekdayIndex: Int // 0 = Sun ... 6 = Sat
    let hourBucket: Int   // 9, 12, 15, 18, 21
    let showCount: Int
    let avgOccupancy: Double
}

struct BIMovieMetadata: Codable, Hashable, Sendable {
    var language: String = "Unknown"
    var industry: String = "Unknown"
    var genre: String = "Unknown"
}

@MainActor
final class BIMetadataStore: ObservableObject {
    static let shared = BIMetadataStore()
    @Published private(set) var map: [String: BIMovieMetadata] = [:]
    private let key = "qfx_bi_movie_metadata_v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: BIMovieMetadata].self, from: data) {
            map = decoded
        }
    }

    func metadata(for movie: String) -> BIMovieMetadata {
        map[movie] ?? BIMovieMetadata()
    }

    func update(movie: String, language: String, industry: String, genre: String) {
        map[movie] = BIMovieMetadata(language: language, industry: industry, genre: genre)
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - BI Snapshot Payload (Computed Off Main Thread)
struct BISnapshot: Sendable {
    let shows: [ShowRecord]
    let kpi: BIOverviewKPI
    let daily: [BIDailyPoint]
    let movies: [BIMovieMetric]
    let branches: [BIBranchMetric]

    static let empty = BISnapshot(
        shows: [],
        kpi: BIOverviewKPI(
            totalGross: 0, totalNet: 0, totalSold: 0, totalCapacity: 0, totalShows: 0,
            moviesTracked: 0, avgOccupancy: 0, avgTicketPrice: 0, avgRevenuePerShow: 0,
            revPerAvailableSeat: 0,
            boSold: 0, onlSold: 0, otherSold: 0, boGross: 0, onlGross: 0,
            pricePendingShows: 0, pricePendingSold: 0, freeShows: 0, freeTickets: 0, cancelledShows: 0,
            weekdayGross: 0, weekdayShows: 0, weekendGross: 0, weekendShows: 0,
            bestMovie: nil, bestDay: nil, bestBranch: nil
        ),
        daily: [], movies: [], branches: []
    )
}

// MARK: - Pure Sendable Analytics Engine (Thread-Safe)
enum QFXBIEngine {
    static func isPricePending(_ show: ShowRecord) -> Bool {
        QFXPricingAudit.classify(show) == .pricePending
    }

    /// Returns the BS Fiscal Year label (e.g. "2082/83") for a given "yyyy-MM-dd" string.
    /// Nepal FY begins on Shrawan 1 (~July 16 in AD).
    static func nepalFYLabel(forDateStr dateStr: String) -> String? {
        let parts = dateStr.split(separator: "-")
        guard parts.count >= 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        let startYearAD = (m > 7 || (m == 7 && d >= 16)) ? y : y - 1
        let bsStart = startYearAD + 57
        let bsEndShort = (bsStart + 1) % 100
        return String(format: "%d/%02d", bsStart, bsEndShort)
    }

    /// Lists all distinct Nepal Fiscal Years available in the dataset (newest first).
    static func availableNepalFYs(from shows: [ShowRecord]) -> [String] {
        let labels = Set(shows.compactMap { nepalFYLabel(forDateStr: $0.date) })
        return labels.sorted(by: >)
    }

    /// Returns the inclusive AD date range ("yyyy-MM-dd") for a "2082/83" style FY label.
    static func nepalFYDateRange(for label: String) -> (start: String, end: String)? {
        let parts = label.split(separator: "/")
        guard let bsStart = Int(parts[0]) else { return nil }
        let adStart = bsStart - 57
        return (
            start: String(format: "%04d-07-16", adStart),
            end: String(format: "%04d-07-15", adStart + 1)
        )
    }

    static func filterByDate(
        _ shows: [ShowRecord],
        preset: BIDatePreset,
        selectedNepalFY: String = "CURRENT",
        customStart: String,
        customEnd: String
    ) -> [ShowRecord] {
        let deduped = QFXPricingAudit.deduplicate(shows)
        guard !deduped.isEmpty else { return [] }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current
        let today = Date()

        switch preset {
        case .all:
            return deduped
        case .custom:
            let lo = min(customStart, customEnd)
            let hi = max(customStart, customEnd)
            return deduped.filter { $0.date >= lo && $0.date <= hi }
        case .last7:
            let cutoff = df.string(from: cal.date(byAdding: .day, value: -6, to: today) ?? today)
            return deduped.filter { $0.date >= cutoff }
        case .last30:
            let cutoff = df.string(from: cal.date(byAdding: .day, value: -29, to: today) ?? today)
            return deduped.filter { $0.date >= cutoff }
        case .last90:
            let cutoff = df.string(from: cal.date(byAdding: .day, value: -89, to: today) ?? today)
            return deduped.filter { $0.date >= cutoff }
        case .ytd:
            let year = cal.component(.year, from: today)
            let start = String(format: "%04d-01-01", year)
            return deduped.filter { $0.date >= start }
        case .nepalFY:
            if selectedNepalFY != "CURRENT",
               let range = nepalFYDateRange(for: selectedNepalFY) {
                return deduped.filter { $0.date >= range.start && $0.date <= range.end }
            }
            let month = cal.component(.month, from: today)
            let day = cal.component(.day, from: today)
            let year = cal.component(.year, from: today)
            // Nepal FY starts on Shrawan 1 (~July 16/17 in Gregorian AD)
            let startYear = (month > 7 || (month == 7 && day >= 16)) ? year : year - 1
            let start = String(format: "%04d-07-16", startYear)
            return deduped.filter { $0.date >= start }
        }
    }

    static func applyGlobalFilter(
        _ shows: [ShowRecord],
        filter: BIGlobalFilter,
        metadataMap: [String: BIMovieMetadata]
    ) -> [ShowRecord] {
        var list = filterByDate(
            shows,
            preset: filter.preset,
            selectedNepalFY: filter.selectedNepalFY,
            customStart: filter.customStart,
            customEnd: filter.customEnd
        )
        if filter.city != "ALL" { list = list.filter { $0.city == filter.city } }
        if filter.branch != "ALL" { list = list.filter { $0.cinema == filter.branch } }
        if filter.movie != "ALL" { list = list.filter { $0.movie == filter.movie } }
        if filter.screen != "ALL" { list = list.filter { $0.hall == filter.screen } }
        if filter.language != "ALL" {
            list = list.filter { (metadataMap[$0.movie]?.language ?? "Unknown") == filter.language }
        }
        if filter.genre != "ALL" {
            list = list.filter { (metadataMap[$0.movie]?.genre ?? "Unknown") == filter.genre }
        }
        if filter.showtime != .all {
            list = list.filter { BIShowtimeSlotFilter.classify(showTime: $0.show_time) == filter.showtime }
        }
        switch filter.channel {
        case .all: break
        case .boxOffice: list = list.filter { $0.boxoffice_sold > 0 }
        case .online: list = list.filter { $0.online_sold > 0 }
        }
        return list
    }

    static func computeSnapshot(
        allShows: [ShowRecord],
        filter: BIGlobalFilter,
        metadataMap: [String: BIMovieMetadata]
    ) -> BISnapshot {
        let list = applyGlobalFilter(allShows, filter: filter, metadataMap: metadataMap)
        let kpi = computeOverview(list)
        let daily = computeDailySeries(list)
        let movies = computeMovieMetrics(list)
        let branches = computeBranchMetrics(list)
        return BISnapshot(shows: list, kpi: kpi, daily: daily, movies: movies, branches: branches)
    }

    /// Legacy overload kept for compatibility with earlier callers.
    static func computeSnapshot(
        allShows: [ShowRecord],
        preset: BIDatePreset,
        customStart: String,
        customEnd: String,
        city: String,
        branch: String
    ) -> BISnapshot {
        var f = BIGlobalFilter()
        f.preset = preset
        f.customStart = customStart
        f.customEnd = customEnd
        f.city = city
        f.branch = branch
        return computeSnapshot(allShows: allShows, filter: f, metadataMap: [:])
    }

    static func computeOverview(_ rawShows: [ShowRecord]) -> BIOverviewKPI {
        let shows = QFXPricingAudit.deduplicate(rawShows)
        var totalGross = 0.0, totalNet = 0.0
        var totalSold = 0, totalCap = 0
        var boSold = 0, onlSold = 0, otherSold = 0
        var boGross = 0.0, onlGross = 0.0
        var pricedGross = 0.0, pricedSold = 0
        var pendingShows = 0, pendingSold = 0
        var freeShows = 0, freeTickets = 0
        var cancelledShows = 0
        var wdGross = 0.0, wdShows = 0, weGross = 0.0, weShows = 0
        var byMovie: [String: Double] = [:]
        var byDay: [String: Double] = [:]
        var byBranch: [String: Double] = [:]

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current

        for s in shows {
            let state = QFXPricingAudit.classify(s)
            switch state {
            case .validPriced:
                pricedGross += s.gross_npr
                pricedSold += s.sold
                totalGross += s.gross_npr
                totalNet += s.net_npr
                totalSold += s.sold
                totalCap += s.capacity
                boSold += s.boxoffice_sold
                onlSold += s.online_sold
                otherSold += s.other_sold
                boGross += max(0, s.boxoffice_gross)
                onlGross += max(0, s.online_gross)
            case .zeroSold:
                totalCap += s.capacity
            case .pricePending:
                pendingShows += 1
                pendingSold += s.sold
                totalSold += s.sold
                totalCap += s.capacity
                boSold += s.boxoffice_sold
                onlSold += s.online_sold
                otherSold += s.other_sold
            case .freeOrComp:
                freeShows += 1
                freeTickets += s.sold
                totalSold += s.sold
                totalCap += s.capacity
                boSold += s.boxoffice_sold
                onlSold += s.online_sold
                otherSold += s.other_sold
            case .cancelledOrInvalid:
                cancelledShows += 1
            }

            byMovie[s.movie, default: 0] += s.gross_npr
            byDay[s.date, default: 0] += s.gross_npr
            byBranch[s.cinema, default: 0] += s.gross_npr

            if let d = df.date(from: s.date) {
                let wd = cal.component(.weekday, from: d) // 1=Sun ... 6=Fri, 7=Sat
                if wd == 6 || wd == 7 {
                    weGross += s.gross_npr
                    weShows += 1
                } else {
                    wdGross += s.gross_npr
                    wdShows += 1
                }
            }
        }

        let avgOcc = totalCap > 0 ? (Double(totalSold) / Double(totalCap)) * 100.0 : 0
        let avgATP = pricedSold > 0 ? (pricedGross / Double(pricedSold)) : 0
        let validShows = max(0, shows.count - cancelledShows)
        let avgRevShow = validShows > 0 ? (totalGross / Double(validShows)) : 0
        let revPAS = totalCap > 0 ? (totalGross / Double(totalCap)) : 0

        let bm = byMovie.max { $0.value < $1.value }.map { ($0.key, $0.value) }
        let bd = byDay.max { $0.value < $1.value }.map { ($0.key, $0.value) }
        let bb = byBranch.max { $0.value < $1.value }.map { ($0.key, $0.value) }

        return BIOverviewKPI(
            totalGross: totalGross, totalNet: totalNet,
            totalSold: totalSold, totalCapacity: totalCap,
            totalShows: validShows, moviesTracked: byMovie.count,
            avgOccupancy: avgOcc, avgTicketPrice: avgATP, avgRevenuePerShow: avgRevShow,
            revPerAvailableSeat: revPAS,
            boSold: boSold, onlSold: onlSold, otherSold: otherSold,
            boGross: boGross, onlGross: onlGross,
            pricePendingShows: pendingShows, pricePendingSold: pendingSold,
            freeShows: freeShows, freeTickets: freeTickets,
            cancelledShows: cancelledShows,
            weekdayGross: wdGross, weekdayShows: wdShows,
            weekendGross: weGross, weekendShows: weShows,
            bestMovie: bm, bestDay: bd, bestBranch: bb
        )
    }

    static func computeDailySeries(_ rawShows: [ShowRecord]) -> [BIDailyPoint] {
        let shows = QFXPricingAudit.deduplicate(rawShows)
        let grouped = Dictionary(grouping: shows, by: \.date)
        return grouped.map { date, list in
            let valid = list.filter { $0.capacity > 0 }
            return BIDailyPoint(
                date: date,
                gross: list.reduce(0) { $0 + max(0, $1.gross_npr) },
                net: list.reduce(0) { $0 + max(0, $1.net_npr) },
                sold: valid.reduce(0) { $0 + $1.sold },
                capacity: valid.reduce(0) { $0 + $1.capacity },
                shows: valid.count
            )
        }.sorted { $0.date < $1.date }
    }

    static func computeMovieMetrics(_ rawShows: [ShowRecord]) -> [BIMovieMetric] {
        let shows = QFXPricingAudit.deduplicate(rawShows)
        let grouped = Dictionary(grouping: shows, by: \.movie)
        let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current

        return grouped.map { movie, list in
            let valid = list.filter { $0.capacity > 0 }
            let gross = list.reduce(0) { $0 + max(0, $1.gross_npr) }
            let net = list.reduce(0) { $0 + max(0, $1.net_npr) }
            let sold = valid.reduce(0) { $0 + $1.sold }
            let cap = valid.reduce(0) { $0 + $1.capacity }
            let boSold = valid.reduce(0) { $0 + $1.boxoffice_sold }
            let onlSold = valid.reduce(0) { $0 + $1.online_sold }
            let priced = list.filter { QFXPricingAudit.classify($0) == .validPriced }
            let pSold = priced.reduce(0) { $0 + $1.sold }
            let pGross = priced.reduce(0) { $0 + $1.gross_npr }
            let pendingCount = list.filter { QFXPricingAudit.classify($0) == .pricePending }.count

            let occ = cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0
            let atp = pSold > 0 ? pGross / Double(pSold) : 0

            let daily = Dictionary(grouping: list, by: \.date)
                .map { ($0.key, $0.value.reduce(0) { $0 + max(0, $1.gross_npr) }) }
                .sorted { $0.0 < $1.0 }
            let openDay = daily.first?.1 ?? 0
            let openWknd = daily.prefix(3).reduce(0) { $0 + $1.1 }
            let w1 = daily.prefix(7).reduce(0) { $0 + $1.1 }
            let w2 = daily.dropFirst(7).prefix(7).reduce(0) { $0 + $1.1 }
            let w3 = daily.dropFirst(14).prefix(7).reduce(0) { $0 + $1.1 }
            let rem = daily.dropFirst(21).reduce(0) { $0 + $1.1 }
            let wow = w1 > 0 ? (w2 / w1) * 100.0 : 0

            let score = min(100, Double(daily.count) * 2.5 + wow * 0.45)
            let cls: String
            if daily.count >= 21 || wow >= 60 { cls = "Long-Runner" }
            else if daily.count >= 10 { cls = "Steady Performer" }
            else { cls = "Front-Loaded" }

            var bySlot: [String: Double] = [:]
            var byWD: [Int: Double] = [:]
            for s in list {
                let mins = QFXHelpers.parseTimeMinutes(s.show_time)
                let slot = mins < 720 ? "Morning" : (mins < 960 ? "Matinee" : (mins < 1200 ? "Evening" : "Night"))
                bySlot[slot, default: 0] += max(0, s.gross_npr)
                if let d = df.date(from: s.date) {
                    let idx = cal.component(.weekday, from: d) - 1
                    byWD[idx, default: 0] += max(0, s.gross_npr)
                }
            }
            let bestSlot = bySlot.max { $0.value < $1.value }?.key ?? "—"
            let bestWDIdx = byWD.max { $0.value < $1.value }?.key ?? 0

            return BIMovieMetric(
                movie: movie, totalGross: gross, totalNet: net,
                totalSold: sold, totalCapacity: cap, totalShows: valid.count,
                activeDays: daily.count, occupancy: occ, atp: atp,
                boSold: boSold, onlSold: onlSold,
                pricePendingShows: pendingCount,
                openingDayGross: openDay, openingWeekendGross: openWknd,
                week1Gross: w1, week2Gross: w2, week3Gross: w3, remainingGross: rem,
                wowRetentionPct: wow, longevityScore: score, classification: cls,
                bestShowtime: bestSlot, bestDay: dayNames[max(0, min(6, bestWDIdx))]
            )
        }.sorted { $0.totalGross > $1.totalGross }
    }

    static func computeBranchMetrics(_ rawShows: [ShowRecord]) -> [BIBranchMetric] {
        let shows = QFXPricingAudit.deduplicate(rawShows)
        let grouped = Dictionary(grouping: shows, by: \.cinema)
        return grouped.map { branch, list in
            let valid = list.filter { $0.capacity > 0 }
            let city = list.first?.city ?? "Unknown"
            let screens = max(1, Set(list.map(\.hall)).count)
            let gross = list.reduce(0) { $0 + max(0, $1.gross_npr) }
            let net = list.reduce(0) { $0 + max(0, $1.net_npr) }
            let sold = valid.reduce(0) { $0 + $1.sold }
            let cap = valid.reduce(0) { $0 + $1.capacity }
            let boSold = valid.reduce(0) { $0 + $1.boxoffice_sold }
            let onlSold = valid.reduce(0) { $0 + $1.online_sold }
            let priced = list.filter { QFXPricingAudit.classify($0) == .validPriced }
            let pSold = priced.reduce(0) { $0 + $1.sold }
            let pGross = priced.reduce(0) { $0 + $1.gross_npr }
            let topMov = Dictionary(grouping: list, by: \.movie)
                .mapValues { $0.reduce(0) { $0 + max(0, $1.gross_npr) } }
                .max { $0.value < $1.value }?.key ?? "—"

            return BIBranchMetric(
                branch: branch, city: city, screenCount: screens,
                totalShows: valid.count, gross: gross, net: net,
                sold: sold, capacity: cap,
                occupancy: cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0,
                atp: pSold > 0 ? pGross / Double(pSold) : 0,
                boSold: boSold, onlSold: onlSold,
                revPerScreen: gross / Double(screens),
                topMovie: topMov
            )
        }.sorted { $0.gross > $1.gross }
    }

    static func computeNormalizedCumulative(_ rawShows: [ShowRecord], movies: [String]) -> [BICumulativePoint] {
        let shows = QFXPricingAudit.deduplicate(rawShows)
        var out: [BICumulativePoint] = []
        for m in movies {
            let list = shows.filter { $0.movie == m }
            let daily = Dictionary(grouping: list, by: \.date)
                .map { ($0.key, $0.value.reduce(0) { $0 + max(0, $1.gross_npr) }) }
                .sorted { $0.0 < $1.0 }
            var running = 0.0
            for (idx, item) in daily.enumerated() {
                running += item.1
                out.append(BICumulativePoint(movie: m, dayNumber: idx + 1, cumulativeGross: running))
            }
        }
        return out
    }

    static func computeShowtimeHeatmap(_ rawShows: [ShowRecord]) -> [BIShowtimeCell] {
        let shows = QFXPricingAudit.deduplicate(rawShows).filter { $0.capacity > 0 }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current

        var buckets: [String: (count: Int, occSum: Double)] = [:]
        for s in shows {
            guard let d = df.date(from: s.date) else { continue }
            let wd = cal.component(.weekday, from: d) - 1
            let mins = QFXHelpers.parseTimeMinutes(s.show_time)
            let b: Int
            if mins < 11 * 60 { b = 9 }
            else if mins < 14 * 60 { b = 12 }
            else if mins < 17 * 60 { b = 15 }
            else if mins < 20 * 60 { b = 18 }
            else { b = 21 }
            let key = "\(wd)-\(b)"
            var cur = buckets[key] ?? (0, 0)
            cur.count += 1
            cur.occSum += (Double(s.sold) / Double(s.capacity)) * 100.0
            buckets[key] = cur
        }

        return buckets.compactMap { k, v in
            let parts = k.split(separator: "-")
            guard parts.count == 2, let wd = Int(parts[0]), let b = Int(parts[1]) else { return nil }
            return BIShowtimeCell(weekdayIndex: wd, hourBucket: b, showCount: v.count, avgOccupancy: v.count > 0 ? v.occSum / Double(v.count) : 0)
        }
    }
}

// MARK: - CSV Export Helper
enum QFXBICSVExporter {
    static func writeTempCSV(for shows: [ShowRecord], label: String) -> URL? {
        let safeLabel = label.replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("QFX_Intelligence_\(safeLabel).csv")
        var lines: [String] = []
        lines.reserveCapacity(shows.count + 1)
        lines.append("date,ss_id,city,cinema,hall,movie,show_time,capacity,sold,boxoffice_sold,online_sold,other_sold,occupancy_pct,gross_npr,net_npr,pricing_status")

        func esc(_ s: String) -> String {
            if s.contains(",") || s.contains("\"") || s.contains("\n") {
                return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return s
        }

        for s in shows {
            let status = QFXPricingAudit.classify(s).rawValue
            let row = [
                s.date,
                s.ss_id,
                esc(s.city),
                esc(s.cinema),
                esc(s.hall),
                esc(s.movie),
                s.show_time,
                String(s.capacity),
                String(s.sold),
                String(s.boxoffice_sold),
                String(s.online_sold),
                String(s.other_sold),
                String(format: "%.1f", s.occupancy_pct),
                String(format: "%.2f", s.gross_npr),
                String(format: "%.2f", s.net_npr),
                status
            ].joined(separator: ",")
            lines.append(row)
        }

        let csv = lines.joined(separator: "\n")
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}