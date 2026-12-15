import Foundation
import SwiftUI

@MainActor
final class AnalyticsViewModel: ObservableObject {
    @Published var selectedTab: AnalyticsTab = .overview
    @Published var datePreset: AnalyticsDatePreset = .last30Days
    @Published var customStartDate: String = ""
    @Published var customEndDate: String = ""
    @Published var selectedCity: String = "ALL"
    @Published var selectedCinema: String = "ALL"
    @Published var selectedMovie: String = "ALL"
    @Published var selectedSlot: String = "ALL"
    @Published var selectedDayFilter: Int = 0
    @Published var sortMetric: AnalyticsSortMetric = .gross

    @Published var isLoading: Bool = false
    @Published var kpi: SQLKPIResult = SQLKPIResult(
        dayCount: 0, minDate: "", maxDate: "", showCount: 0,
        sold: 0, capacity: 0, grossNPR: 0, netNPR: 0,
        boSold: 0, onlSold: 0, otherSold: 0, boGross: 0, onlGross: 0
    )

    @Published var topMovies: [SQLRankedGroupRow] = []
    @Published var topCinemas: [SQLRankedGroupRow] = []
    @Published var topCities: [SQLRankedGroupRow] = []
    @Published var slotBreakdown: [SQLRankedGroupRow] = []
    @Published var dailySummaries: [String: SQLDailySummaryRow] = [:]

    @Published var availableDates: [String] = []
    @Published var availableCities: [String] = []
    @Published var cinemasByCity: [String: [String]] = [:]

    @Published var drilldownTitle: String? = nil
    @Published var drilldownShows: [ShowRecord] = []
    @Published var isDrilldownLoading: Bool = false

    private let sql = SQLiteIndexEngine.shared
    private var reloadTask: Task<Void, Never>?

    var availableCinemas: [String] {
        if selectedCity == "ALL" {
            let all = cinemasByCity.values.flatMap { $0 }
            return Array(Set(all)).sorted()
        }
        return (cinemasByCity[selectedCity] ?? []).sorted()
    }

    var currentSQLFilter: SQLAnalyticsQueryFilter {
        buildCurrentFilter()
    }

    var sqlSortColumn: SQLSortColumn {
        switch sortMetric {
        case .gross, .net, .grossPerShow:
            return .gross
        case .tickets:
            return .tickets
        case .occupancy:
            return .occupancy
        case .atp:
            return .atp
        case .shows:
            return .shows
        case .onlineShare, .boxOfficeShare:
            return .onlineShare
        }
    }

    func bootstrap() async {
        let distinct = await sql.queryDistinctValues()
        availableDates = distinct.dates
        availableCities = distinct.cities
        cinemasByCity = distinct.cinemasByCity

        if customStartDate.isEmpty {
            customStartDate = distinct.dates.last ?? QFXHelpers.todayString()
        }
        if customEndDate.isEmpty {
            customEndDate = distinct.dates.first ?? QFXHelpers.todayString()
        }

        await reload()
    }

    func triggerReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            await reload()
        }
    }

    func reload() async {
        isLoading = true
        defer { isLoading = false }

        let filter = buildCurrentFilter()
        let sort = sqlSortColumn

        async let kpiTask = sql.queryKPI(filter: filter)
        async let moviesTask = sql.queryGroupBy(dimension: .movie, filter: filter, sort: sort, limit: 100)
        async let cinemasTask = sql.queryGroupBy(dimension: .cinema, filter: filter, sort: sort, limit: 100)
        async let citiesTask = sql.queryGroupBy(dimension: .city, filter: filter, sort: sort, limit: 50)
        async let slotsTask = sql.queryGroupBy(dimension: .slot, filter: filter, sort: sort, limit: 20)
        async let dailyTask = sql.queryDailySummaries(filter: filter)

        let (k, m, c, ct, sl, dMap) = await (kpiTask, moviesTask, cinemasTask, citiesTask, slotsTask, dailyTask)
        if Task.isCancelled { return }

        kpi = k
        topMovies = m
        topCinemas = c
        topCities = ct
        slotBreakdown = sl
        dailySummaries = dMap
    }

    func openDrilldown(title: String, movie: String? = nil, cinema: String? = nil, city: String? = nil, date: String? = nil) {
        drilldownTitle = title
        drilldownShows = []
        isDrilldownLoading = true

        let targetCity = city ?? selectedCity
        let targetCinema = cinema ?? selectedCinema
        let targetMovie = movie ?? selectedMovie

        Task {
            let rows = await sql.queryShows(
                date: date,
                city: targetCity,
                cinema: targetCinema,
                movie: targetMovie,
                limit: 500
            )
            drilldownShows = rows
            isDrilldownLoading = false
        }
    }

    func closeDrilldown() {
        drilldownTitle = nil
        drilldownShows = []
    }

    private func buildCurrentFilter() -> SQLAnalyticsQueryFilter {
        var f = SQLAnalyticsQueryFilter()
        f.city = selectedCity
        f.cinema = selectedCinema
        f.movie = selectedMovie
        f.slot = selectedSlot
        f.dayNumber = selectedDayFilter
        f.allowedDates = resolveAllowedDates()
        return f
    }

    private func resolveAllowedDates() -> [String]? {
        guard !availableDates.isEmpty else { return nil }
        let today = QFXHelpers.todayString()
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"

        switch datePreset {
        case .allTime:
            return nil
        case .today:
            return [today]
        case .yesterday:
            if let y = cal.date(byAdding: .day, value: -1, to: Date()) {
                return [df.string(from: y)]
            }
            return [today]
        case .last7Days:
            if let start = cal.date(byAdding: .day, value: -6, to: Date()) {
                let sStr = df.string(from: start)
                return availableDates.filter { $0 >= sStr && $0 <= today }
            }
            return Array(availableDates.prefix(7))
        case .last30Days:
            if let start = cal.date(byAdding: .day, value: -29, to: Date()) {
                let sStr = df.string(from: start)
                return availableDates.filter { $0 >= sStr && $0 <= today }
            }
            return Array(availableDates.prefix(30))
        case .last90Days:
            if let start = cal.date(byAdding: .day, value: -89, to: Date()) {
                let sStr = df.string(from: start)
                return availableDates.filter { $0 >= sStr && $0 <= today }
            }
            return Array(availableDates.prefix(90))
        case .thisMonth:
            let prefix = String(today.prefix(7))
            return availableDates.filter { $0.hasPrefix(prefix) }
        case .customRange:
            let low = min(customStartDate, customEndDate)
            let high = max(customStartDate, customEndDate)
            guard !low.isEmpty, !high.isEmpty else { return nil }
            return availableDates.filter { $0 >= low && $0 <= high }
        }
    }
}