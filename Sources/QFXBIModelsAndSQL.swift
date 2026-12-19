import Foundation
import SwiftUI

// MARK: - Date Presets (BI Platform)
enum BIDatePreset: String, CaseIterable, Identifiable {
    case today = "Today"
    case yesterday = "Yesterday"
    case last7 = "7D"
    case last30 = "30D"
    case last90 = "90D"
    case last180 = "6M"
    case last365 = "1Y"
    case allTime = "All"
    case custom = "Custom"

    var id: String { rawValue }
}

// MARK: - Optional Movie Metadata (Never overwrites raw scraped data)
struct BIMovieMetadata: Codable, Equatable {
    var language: String = "Unassigned" // e.g., Nepali, Hindi, English
    var industry: String = "Unassigned" // e.g., Nepali, Bollywood, Hollywood
    var genre: String = "Unassigned"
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

// MARK: - BI Analytics Structs
struct BIOverviewKPI {
    let totalGross: Double
    let totalNet: Double
    let totalSold: Int
    let totalCapacity: Int
    let totalShows: Int
    let moviesTracked: Int
    let avgTicketPrice: Double
    let avgOccupancy: Double
    let avgRevenuePerShow: Double
    let pricePendingShows: Int
    let bestMovie: (name: String, gross: Double)?
    let bestDay: (date: String, gross: Double)?
    let bestBranch: (name: String, gross: Double)?
    let weekdayGross: Double
    let weekendGross: Double
    let weekdayShows: Int
    let weekendShows: Int
}

struct BIDailyPoint: Identifiable {
    var id: String { date }
    let date: String
    let gross: Double
    let net: Double
    let sold: Int
    let capacity: Int
    let shows: Int
    var occupancy: Double { capacity > 0 ? (Double(sold) / Double(capacity)) * 100.0 : 0 }
}

struct BIMovieMetric: Identifiable {
    var id: String { movie }
    let movie: String
    let releaseDate: String
    let lastDate: String
    let activeDays: Int
    let totalGross: Double
    let totalNet: Double
    let totalSold: Int
    let totalCapacity: Int
    let totalShows: Int
    let pricedShows: Int
    let pricedSold: Int
    let pricedGross: Double
    let openingDayGross: Double
    let openingWeekendGross: Double
    let week1Gross: Double
    let week2Gross: Double
    let week3Gross: Double
    let remainingGross: Double
    let bestDay: String
    let bestDayGross: Double
    let bestShowtime: String
    let longevityScore: Double // 0–100 based on active days & Week 2+ retention

    var occupancy: Double { totalCapacity > 0 ? (Double(totalSold) / Double(totalCapacity)) * 100.0 : 0 }
    var atp: Double { pricedSold > 0 ? pricedGross / Double(pricedSold) : 0 }
    var revPerShow: Double { pricedShows > 0 ? pricedGross / Double(pricedShows) : 0 }
    var revPerSeat: Double { totalCapacity > 0 ? totalGross / Double(totalCapacity) : 0 }
    var wowRetentionPct: Double { week1Gross > 0 ? (week2Gross / week1Gross) * 100.0 : 0 }
    var classification: String {
        if activeDays >= 14 && wowRetentionPct >= 45 { return "Long-Runner" }
        if activeDays >= 4 && wowRetentionPct < 25 { return "Front-Loaded" }
        return "Steady"
    }
}

struct BICumulativeDayPoint: Identifiable {
    var id: String { "\(movie)|\(dayNumber)" }
    let movie: String
    let dayNumber: Int // 1 = Release Day, 2 = Day 2, ...
    let cumulativeGross: Double
    let dailyGross: Double
}

struct BIHeatmapCell: Identifiable {
    var id: String { "\(weekdayIndex)|\(hourBucket)" }
    let weekdayIndex: Int // 0 = Sun ... 6 = Sat
    let weekdayLabel: String
    let hourBucket: Int   // e.g., 9, 12, 15, 18, 21
    let bucketLabel: String
    let avgOccupancy: Double
    let avgGrossPerShow: Double
    let avgTicketsPerShow: Double
    let showCount: Int
}

struct BIBranchMetric: Identifiable {
    var id: String { branch }
    let branch: String
    let city: String
    let gross: Double
    let net: Double
    let sold: Int
    let capacity: Int
    let shows: Int
    let screenCount: Int
    let topMovie: String

    var occupancy: Double { capacity > 0 ? (Double(sold) / Double(capacity)) * 100.0 : 0 }
    var revPerShow: Double { shows > 0 ? gross / Double(shows) : 0 }
    var revPerScreen: Double { screenCount > 0 ? gross / Double(screenCount) : 0 }
}

// MARK: - Pure Analytics Calculator
enum QFXBIEngine {
    private static let ymd: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    static func isPricePending(_ s: ShowRecord) -> Bool {
        s.sold > 0 && s.gross_npr == 0
    }

    static func weekdayIndex(_ dateStr: String) -> Int {
        guard let d = ymd.date(from: dateStr) else { return 0 }
        return Calendar.current.component(.weekday, from: d) - 1 // 0=Sun..6=Sat
    }

    static func isWeekend(_ dateStr: String) -> Bool {
        let wd = weekdayIndex(dateStr)
        // Nepal cinema weekend: Friday (5) & Saturday (6)
        return wd == 5 || wd == 6
    }

    static func filterByDate(_ shows: [ShowRecord], preset: BIDatePreset, customStart: String, customEnd: String) -> [ShowRecord] {
        let today = QFXHelpers.todayString()
        guard let todayDate = ymd.date(from: today) else { return shows }
        let cal = Calendar.current

        switch preset {
        case .allTime:
            return shows
        case .today:
            return shows.filter { $0.date == today }
        case .yesterday:
            let yDate = cal.date(byAdding: .day, value: -1, to: todayDate)!
            let yStr = ymd.string(from: yDate)
            return shows.filter { $0.date == yStr }
        case .last7:
            let start = ymd.string(from: cal.date(byAdding: .day, value: -6, to: todayDate)!)
            return shows.filter { $0.date >= start && $0.date <= today }
        case .last30:
            let start = ymd.string(from: cal.date(byAdding: .day, value: -29, to: todayDate)!)
            return shows.filter { $0.date >= start && $0.date <= today }
        case .last90:
            let start = ymd.string(from: cal.date(byAdding: .day, value: -89, to: todayDate)!)
            return shows.filter { $0.date >= start && $0.date <= today }
        case .last180:
            let start = ymd.string(from: cal.date(byAdding: .day, value: -179, to: todayDate)!)
            return shows.filter { $0.date >= start && $0.date <= today }
        case .last365:
            let start = ymd.string(from: cal.date(byAdding: .day, value: -364, to: todayDate)!)
            return shows.filter { $0.date >= start && $0.date <= today }
        case .custom:
            let low = min(customStart, customEnd)
            let high = max(customStart, customEnd)
            return shows.filter { $0.date >= low && $0.date <= high }
        }
    }

    static func computeOverview(_ shows: [ShowRecord]) -> BIOverviewKPI {
        var gross = 0.0, net = 0.0
        var sold = 0, cap = 0, pending = 0
        var pricedGross = 0.0, pricedSold = 0, pricedShows = 0
        var wdGross = 0.0, weGross = 0.0, wdShows = 0, weShows = 0

        var movieGross: [String: Double] = [:]
        var dayGross: [String: Double] = [:]
        var branchGross: [String: Double] = [:]

        for s in shows {
            gross += s.gross_npr
            net += s.net_npr
            sold += s.sold
            cap += s.capacity
            if isPricePending(s) {
                pending += 1
            } else if s.gross_npr > 0 {
                pricedGross += s.gross_npr
                pricedSold += s.sold
                pricedShows += 1
            }

            if isWeekend(s.date) {
                weGross += s.gross_npr; weShows += 1
            } else {
                wdGross += s.gross_npr; wdShows += 1
            }

            movieGross[s.movie, default: 0] += s.gross_npr
            dayGross[s.date, default: 0] += s.gross_npr
            branchGross[s.cinema, default: 0] += s.gross_npr
        }

        return BIOverviewKPI(
            totalGross: gross,
            totalNet: net,
            totalSold: sold,
            totalCapacity: cap,
            totalShows: shows.count,
            moviesTracked: movieGross.count,
            avgTicketPrice: pricedSold > 0 ? pricedGross / Double(pricedSold) : 0,
            avgOccupancy: cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0,
            avgRevenuePerShow: pricedShows > 0 ? pricedGross / Double(pricedShows) : 0,
            pricePendingShows: pending,
            bestMovie: movieGross.max(by: { $0.value < $1.value }).map { ($0.key, $0.value) },
            bestDay: dayGross.max(by: { $0.value < $1.value }).map { ($0.key, $0.value) },
            bestBranch: branchGross.max(by: { $0.value < $1.value }).map { ($0.key, $0.value) },
            weekdayGross: wdGross,
            weekendGross: weGross,
            weekdayShows: wdShows,
            weekendShows: weShows
        )
    }

    static func computeDailySeries(_ shows: [ShowRecord]) -> [BIDailyPoint] {
        let grouped = Dictionary(grouping: shows, by: \.date)
        return grouped.keys.sorted().map { d in
            let list = grouped[d]!
            return BIDailyPoint(
                date: d,
                gross: list.reduce(0) { $0 + $1.gross_npr },
                net: list.reduce(0) { $0 + $1.net_npr },
                sold: list.reduce(0) { $0 + $1.sold },
                capacity: list.reduce(0) { $0 + $1.capacity },
                shows: list.count
            )
        }
    }

    static func computeMovieMetrics(_ shows: [ShowRecord]) -> [BIMovieMetric] {
        let grouped = Dictionary(grouping: shows, by: \.movie)
        return grouped.map { movie, list in
            let byDate = Dictionary(grouping: list, by: \.date)
            let sortedDates = byDate.keys.sorted()
            let releaseStr = sortedDates.first ?? ""
            let lastStr = sortedDates.last ?? ""
            let releaseDateObj = ymd.date(from: releaseStr)

            var gross = 0.0, net = 0.0
            var sold = 0, cap = 0
            var pShows = 0, pSold = 0, pGross = 0.0
            var w1 = 0.0, w2 = 0.0, w3 = 0.0, rem = 0.0
            var openDay = 0.0, openWknd = 0.0
            var timeGross: [String: Double] = [:]

            for (idx, d) in sortedDates.enumerated() {
                let dayShows = byDate[d]!
                let dGross = dayShows.reduce(0) { $0 + $1.gross_npr }
                if idx == 0 { openDay = dGross }
                if idx < 3 { openWknd += dGross }

                let dayOffset: Int = {
                    guard let r = releaseDateObj, let cur = ymd.date(from: d) else { return idx }
                    return max(0, Calendar.current.dateComponents([.day], from: r, to: cur).day ?? idx)
                }()

                if dayOffset < 7 { w1 += dGross }
                else if dayOffset < 14 { w2 += dGross }
                else if dayOffset < 21 { w3 += dGross }
                else { rem += dGross }

                for s in dayShows {
                    gross += s.gross_npr; net += s.net_npr
                    sold += s.sold; cap += s.capacity
                    if !isPricePending(s) && s.gross_npr > 0 {
                        pShows += 1; pSold += s.sold; pGross += s.gross_npr
                    }
                    timeGross[s.show_time, default: 0] += s.gross_npr
                }
            }

            let bestDayPair = byDate.map { ($0.key, $0.value.reduce(0) { $0 + $1.gross_npr }) }.max(by: { $0.1 < $1.1 })
            let bestTime = timeGross.max(by: { $0.value < $1.value })?.key ?? "—"
            let retention = w1 > 0 ? min(100, (w2 / w1) * 100.0) : 0
            let daysFactor = min(100, (Double(sortedDates.count) / 28.0) * 100.0)
            let longevity = (retention * 0.55) + (daysFactor * 0.45)

            return BIMovieMetric(
                movie: movie,
                releaseDate: releaseStr,
                lastDate: lastStr,
                activeDays: sortedDates.count,
                totalGross: gross,
                totalNet: net,
                totalSold: sold,
                totalCapacity: cap,
                totalShows: list.count,
                pricedShows: pShows,
                pricedSold: pSold,
                pricedGross: pGross,
                openingDayGross: openDay,
                openingWeekendGross: openWknd,
                week1Gross: w1,
                week2Gross: w2,
                week3Gross: w3,
                remainingGross: rem,
                bestDay: bestDayPair?.0 ?? "—",
                bestDayGross: bestDayPair?.1 ?? 0,
                bestShowtime: bestTime,
                longevityScore: longevity
            )
        }.sorted { $0.totalGross > $1.totalGross }
    }

    static func computeNormalizedCumulative(_ shows: [ShowRecord], movies: [String]) -> [BICumulativeDayPoint] {
        var result: [BICumulativeDayPoint] = []
        let targetSet = Set(movies)
        let filtered = shows.filter { targetSet.contains($0.movie) }
        let byMovie = Dictionary(grouping: filtered, by: \.movie)

        for (movie, list) in byMovie {
            let byDate = Dictionary(grouping: list, by: \.date)
            let sortedDates = byDate.keys.sorted()
            guard let firstDateStr = sortedDates.first, let firstDate = ymd.date(from: firstDateStr) else { continue }

            var running = 0.0
            for d in sortedDates {
                let dGross = byDate[d]!.reduce(0) { $0 + $1.gross_npr }
                running += dGross
                let dayNum: Int = {
                    guard let cur = ymd.date(from: d) else { return 1 }
                    return max(1, (Calendar.current.dateComponents([.day], from: firstDate, to: cur).day ?? 0) + 1)
                }()
                result.append(BICumulativeDayPoint(movie: movie, dayNumber: dayNum, cumulativeGross: running, dailyGross: dGross))
            }
        }
        return result.sorted { $0.dayNumber < $1.dayNumber }
    }

    static func computeShowtimeHeatmap(_ shows: [ShowRecord]) -> [BIHeatmapCell] {
        let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let buckets: [(Int, String)] = [(9, "Morn"), (12, "Matinee"), (15, "Aftn"), (18, "Eve"), (21, "Night")]

        func bucketFor(time: String) -> Int {
            let mins = QFXHelpers.parseTimeMinutes(time)
            let hr = mins / 60
            if hr < 12 { return 9 }
            if hr < 15 { return 12 }
            if hr < 18 { return 15 }
            if hr < 21 { return 18 }
            return 21
        }

        var map: [String: (occSum: Double, grossSum: Double, tixSum: Int, count: Int)] = [:]
        for s in shows {
            let wd = weekdayIndex(s.date)
            let b = bucketFor(time: s.show_time)
            let k = "\(wd)|\(b)"
            var cur = map[k] ?? (0, 0, 0, 0)
            cur.occSum += s.occupancy_pct
            cur.grossSum += s.gross_npr
            cur.tixSum += s.sold
            cur.count += 1
            map[k] = cur
        }

        var cells: [BIHeatmapCell] = []
        for wd in 0..<7 {
            for (b, label) in buckets {
                let k = "\(wd)|\(b)"
                let stat = map[k] ?? (0, 0, 0, 0)
                let cnt = stat.count
                cells.append(BIHeatmapCell(
                    weekdayIndex: wd,
                    weekdayLabel: dayNames[wd],
                    hourBucket: b,
                    bucketLabel: label,
                    avgOccupancy: cnt > 0 ? stat.occSum / Double(cnt) : 0,
                    avgGrossPerShow: cnt > 0 ? stat.grossSum / Double(cnt) : 0,
                    avgTicketsPerShow: cnt > 0 ? Double(stat.tixSum) / Double(cnt) : 0,
                    showCount: cnt
                ))
            }
        }
        return cells
    }

    static func computeBranchMetrics(_ shows: [ShowRecord]) -> [BIBranchMetric] {
        let grouped = Dictionary(grouping: shows, by: \.cinema)
        return grouped.map { branch, list in
            let city = list.first?.city ?? "—"
            let screens = Set(list.map(\.hall)).count
            var byMovie: [String: Double] = [:]
            for s in list { byMovie[s.movie, default: 0] += s.gross_npr }
            let topMovie = byMovie.max(by: { $0.value < $1.value })?.key ?? "—"
            return BIBranchMetric(
                branch: branch,
                city: city,
                gross: list.reduce(0) { $0 + $1.gross_npr },
                net: list.reduce(0) { $0 + $1.net_npr },
                sold: list.reduce(0) { $0 + $1.sold },
                capacity: list.reduce(0) { $0 + $1.capacity },
                shows: list.count,
                screenCount: max(1, screens),
                topMovie: topMovie
            )
        }.sorted { $0.gross > $1.gross }
    }
}