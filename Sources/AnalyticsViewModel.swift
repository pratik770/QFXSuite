import Foundation
import SwiftUI

struct WatchlistCitySummary: Identifiable, Sendable {
    var id: String { city }
    let city: String
    let gross: Double
    let sold: Int
    let cap: Int
    let bo: Int
    let onl: Int
    let cinemas: [SQLRankedGroupRow]

    var occ: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }

    var atp: Int {
        sold > 0 ? Int((gross / Double(sold)).rounded()) : 0
    }

    var onlPct: Int {
        let tot = bo + onl
        return tot > 0 ? Int((Double(onl) / Double(tot) * 100.0).rounded()) : 0
    }
}

@MainActor
final class AnalyticsViewModel: ObservableObject {
    // Filter & Sort State
    @Published var rangePreset: AnalyticsRangePreset = .all
    @Published var selectedDate: String = "ALL"
    @Published var selectedEndDate: String? = nil
    @Published var selectedCity: String = "ALL"
    @Published var selectedCinema: String = "ALL"
    @Published var selectedMovie: String = "ALL"
    @Published var selectedSlot: AnalyticsSlotFilter = .all
    @Published var selectedDayNum: Int = 0
    @Published var sortMetric: AnalyticsSortMetric = .gross
    @Published var selectedTab: Int = 0
    @Published var pickedCalDate: String? = nil

    // Query Results (Pre-aggregated by SQLite)
    @Published private(set) var kpi = SQLKPIResult(
        dayCount: 0, minDate: "", maxDate: "", showCount: 0,
        sold: 0, capacity: 0, grossNPR: 0, netNPR: 0,
        boSold: 0, onlSold: 0, otherSold: 0, boGross: 0, onlGross: 0
    )
    @Published private(set) var rankedMovies: [SQLRankedGroupRow] = []
    @Published private(set) var rankedSlots: [SQLRankedGroupRow] = []
    @Published private(set) var rankedCinemas: [SQLRankedGroupRow] = []
    @Published private(set) var rankedCities: [SQLRankedGroupRow] = []
    @Published private(set) var dailySummaries: [String: SQLDailySummaryRow] = [:]
    @Published private(set) var watchlistSummaries: [WatchlistCitySummary] = []

    // Distinct Filter Metadata
    @Published private(set) var availableDates: [String] = []
    @Published private(set) var availableCities: [String] = []
    @Published private(set) var cinemasByCity: [String: [String]] = [:]
    @Published private(set) var isQuerying: Bool = false
    @Published var moviePageLimit: Int = 40

    private let engine = SQLiteIndexEngine.shared
    private var activeQueryTask: Task<Void, Never>?
    private var didInitialSync = false

    func syncAndReload(storage: QFXStorage, watchlistCities: [String], forceRefreshStorage: Bool = false) async {
        if forceRefreshStorage {
            await storage.refreshCache(force: true)
        }

        let distinct = await engine.queryDistinctValues()
        if distinct.dates.isEmpty && !storage.cachedShowsList.isEmpty {
            // One-time automatic backfill from existing QFXStorage cache into SQLite
            await engine.upsertShows(storage.cachedShowsList)
        } else if !didInitialSync && !storage.cachedShowsList.isEmpty {
            didInitialSync = true
            await engine.upsertShows(storage.cachedShowsList)
        }

        let refreshedDistinct = await engine.queryDistinctValues()
        self.availableDates = refreshedDistinct.dates
        self.availableCities = refreshedDistinct.cities
        self.cinemasByCity = refreshedDistinct.cinemasByCity

        scheduleQuery(watchlistCities: watchlistCities)
    }

    func scheduleQuery(watchlistCities: [String]) {
        activeQueryTask?.cancel()
        let filter = buildCurrentFilter(applyDateRange: true)
        let dateOnlyFilter = buildDateOnlyFilter()
        let sqlSort = mapSortMetric(sortMetric)
        let limit = moviePageLimit
        let tab = selectedTab

        activeQueryTask = Task { [weak self] in
            guard let self = self else { return }
            self.isQuerying = true
            defer { self.isQuerying = false }

            async let kpiTask = self.engine.queryKPI(filter: filter)
            async let watchlistTask = self.fetchWatchlist(cities: watchlistCities, dateFilter: dateOnlyFilter, sort: sqlSort)

            let kpiRes = await kpiTask
            let watchRes = await watchlistTask
            guard !Task.isCancelled else { return }

            self.kpi = kpiRes
            self.watchlistSummaries = watchRes

            switch tab {
            case 0:
                let rows = await self.engine.queryGroupBy(
                    dimension: .movie,
                    filter: filter,
                    sort: sqlSort,
                    limit: limit,
                    offset: 0
                )
                guard !Task.isCancelled else { return }
                self.rankedMovies = rows

            case 1:
                let daily = await self.engine.queryDailySummaries(filter: filter)
                guard !Task.isCancelled else { return }
                self.dailySummaries = daily

            case 2:
                let rows = await self.engine.queryGroupBy(
                    dimension: .slot,
                    filter: filter,
                    sort: sqlSort,
                    limit: 20,
                    offset: 0
                )
                guard !Task.isCancelled else { return }
                self.rankedSlots = rows

            case 4:
                let rows = await self.engine.queryGroupBy(
                    dimension: .cinema,
                    filter: filter,
                    sort: sqlSort,
                    limit: 100,
                    offset: 0
                )
                guard !Task.isCancelled else { return }
                self.rankedCinemas = rows

            case 5:
                let rows = await self.engine.queryGroupBy(
                    dimension: .city,
                    filter: filter,
                    sort: sqlSort,
                    limit: 100,
                    offset: 0
                )
                guard !Task.isCancelled else { return }
                self.rankedCities = rows

            default:
                break
            }
        }
    }

    func loadMoreMovies(watchlistCities: [String]) {
        moviePageLimit += 50
        scheduleQuery(watchlistCities: watchlistCities)
    }

    func resetFilters(watchlistCities: [String]) {
        rangePreset = .all
        selectedDate = "ALL"
        selectedEndDate = nil
        selectedCity = "ALL"
        selectedCinema = "ALL"
        selectedMovie = "ALL"
        selectedSlot = .all
        selectedDayNum = 0
        sortMetric = .gross
        pickedCalDate = nil
        moviePageLimit = 40
        scheduleQuery(watchlistCities: watchlistCities)
    }

    func cinemasForSelectedCity() -> [String] {
        if selectedCity == "ALL" {
            let all = cinemasByCity.values.flatMap { $0 }
            return Array(Set(all)).sorted()
        }
        return cinemasByCity[selectedCity] ?? []
    }

    func allowedDatesList() -> [String]? {
        if selectedDate != "ALL" {
            if let end = selectedEndDate, end.count == 10, end != selectedDate {
                return QFXScraperEngine.expandDateRange(start: selectedDate, end: end)
            }
            return [selectedDate]
        }

        let sortedDates = availableDates.sorted(by: >)
        switch rangePreset {
        case .all:
            return nil
        case .today:
            let today = QFXHelpers.todayString()
            if sortedDates.contains(today) { return [today] }
            return sortedDates.first.map { [$0] } ?? []
        case .weekly, .last7:
            return Array(sortedDates.prefix(7))
        case .last15:
            return Array(sortedDates.prefix(15))
        case .monthly, .last30:
            return Array(sortedDates.prefix(30))
        }
    }

    func buildCurrentFilter(applyDateRange: Bool) -> SQLAnalyticsQueryFilter {
        SQLAnalyticsQueryFilter(
            allowedDates: applyDateRange ? allowedDatesList() : nil,
            city: selectedCity,
            cinema: selectedCinema,
            movie: selectedMovie,
            slot: selectedSlot == .all ? "ALL" : selectedSlot.rawValue,
            dayNumber: selectedDayNum
        )
    }

    private func buildDateOnlyFilter() -> SQLAnalyticsQueryFilter {
        SQLAnalyticsQueryFilter(
            allowedDates: allowedDatesList(),
            city: "ALL",
            cinema: "ALL",
            movie: "ALL",
            slot: "ALL",
            dayNumber: 0
        )
    }

    private func fetchWatchlist(
        cities: [String],
        dateFilter: SQLAnalyticsQueryFilter,
        sort: SQLSortColumn
    ) async -> [WatchlistCitySummary] {
        let targets = cities.isEmpty ? (availableCities.first.map { [$0] } ?? []) : cities
        var results: [WatchlistCitySummary] = []

        for city in targets {
            var cityFilter = dateFilter
            cityFilter.city = city
            let cityKPI = await engine.queryKPI(filter: cityFilter)
            let cinRows = await engine.queryGroupBy(
                dimension: .cinema,
                filter: cityFilter,
                sort: sort,
                limit: 25,
                offset: 0
            )
            results.append(WatchlistCitySummary(
                city: city,
                gross: cityKPI.grossNPR,
                sold: cityKPI.sold,
                cap: cityKPI.capacity,
                bo: cityKPI.boSold,
                onl: cityKPI.onlSold,
                cinemas: cinRows
            ))
        }
        return results
    }

    func mapSortMetric(_ metric: AnalyticsSortMetric) -> SQLSortColumn {
        switch metric {
        case .gross: return .gross
        case .tickets: return .tickets
        case .occupancy: return .occupancy
        case .atp: return .atp
        case .shows: return .shows
        case .onlineShare: return .onlineShare
        }
    }

    func exportAllRankedMoviesForReport() async -> [SQLRankedGroupRow] {
        let filter = buildCurrentFilter(applyDateRange: true)
        let sqlSort = mapSortMetric(sortMetric)
        return await engine.queryGroupBy(
            dimension: .movie,
            filter: filter,
            sort: sqlSort,
            limit: 5000,
            offset: 0
        )
    }
}