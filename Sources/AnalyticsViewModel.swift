import Foundation
import SwiftUI

enum AnalyticsTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case calendar = "Calendar"
    case movies = "Movies"
    case cinemas = "Cinemas"
    case cities = "Cities"
    case timeSlots = "Slots"
    case channels = "Channels"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "📊"
        case .calendar: return "📅"
        case .movies: return "🎬"
        case .cinemas: return "🏢"
        case .cities: return "🌆"
        case .timeSlots: return "⏰"
        case .channels: return "🎟️"
        }
    }
}

enum MovieSortField: String, CaseIterable, Identifiable {
    case gross = "Gross"
    case sold = "Tickets"
    case occupancy = "Occ %"
    case atp = "ATP"
    case shows = "Shows"
    case onlinePct = "Online %"
    case title = "A–Z"

    var id: String { rawValue }

    var sqlSortColumn: SQLSortColumn {
        switch self {
        case .gross: return .gross
        case .sold: return .tickets
        case .occupancy: return .occupancy
        case .atp: return .atp
        case .shows: return .shows
        case .onlinePct: return .onlineShare
        case .title: return .gross
        }
    }
}

@MainActor
final class AnalyticsViewModel: ObservableObject {
    @Published var selectedTab: AnalyticsTab = .overview
    @Published var datePreset: AnalyticsRangePreset = .today
    @Published var selectedFiscalYear: NepaliFiscalYearOption? = nil
    @Published var useCustomRange: Bool = false
    @Published var customStartDate: String = ""
    @Published var customEndDate: String = ""
    @Published var selectedCity: String = "ALL"
    @Published var selectedCinema: String = "ALL"
    @Published var selectedMovie: String = "ALL"
    @Published var selectedSlot: String = "ALL"
    @Published var selectedDayFilter: Int = 0
    @Published var sortMetric: AnalyticsSortMetric = .gross

    // Dedicated Top Movies sort controls
    @Published var movieSortField: MovieSortField = .gross
    @Published var movieSortAscending: Bool = false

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
    @Published var filteredShows: [ShowRecord] = []

    @Published var availableDates: [String] = []
    @Published var availableCities: [String] = []
    @Published var cinemasByCity: [String: [String]] = [:]

    @Published var drilldownTitle: String? = nil
    @Published var drilldownShows: [ShowRecord] = []
    @Published var isDrilldownLoading: Bool = false

    private let sql = SQLiteIndexEngine.shared
    private var reloadTask: Task<Void, Never>?

    private static let nepaliFiscalYearCalendar: [(label: String, start: String, end: String)] = [
        ("FY 2078/79", "2021-07-16", "2022-07-16"),
        ("FY 2079/80", "2022-07-17", "2023-07-16"),
        ("FY 2080/81", "2023-07-17", "2024-07-15"),
        ("FY 2081/82", "2024-07-16", "2025-07-16"),
        ("FY 2082/83", "2025-07-17", "2026-07-16"),
        ("FY 2083/84", "2026-07-17", "2027-07-16"),
        ("FY 2084/85", "2027-07-17", "2028-07-15"),
        ("FY 2085/86", "2028-07-16", "2029-07-15")
    ]

    var availableFiscalYears: [NepaliFiscalYearOption] {
        guard !availableDates.isEmpty else { return [] }
        return Self.nepaliFiscalYearCalendar.reversed().compactMap { fy in
            let matches = availableDates.filter { $0 >= fy.start && $0 <= fy.end }
            guard !matches.isEmpty else { return nil }
            return NepaliFiscalYearOption(
                label: fy.label,
                start: fy.start,
                end: fy.end,
                matchingDates: matches
            )
        }
    }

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
        case .gross, .net, .perShow:
            return .gross
        case .sold:
            return .tickets
        case .occupancy:
            return .occupancy
        case .atp:
            return .atp
        case .shows:
            return .shows
        case .onlPct, .boPct:
            return .onlineShare
        }
    }

    var sortedTopMovies: [SQLRankedGroupRow] {
        topMovies.sorted { lhs, rhs in
            switch movieSortField {
            case .gross:
                return movieSortAscending ? lhs.gross < rhs.gross : lhs.gross > rhs.gross
            case .sold:
                return movieSortAscending ? lhs.sold < rhs.sold : lhs.sold > rhs.sold
            case .occupancy:
                return movieSortAscending ? lhs.occ < rhs.occ : lhs.occ > rhs.occ
            case .atp:
                return movieSortAscending ? lhs.atp < rhs.atp : lhs.atp > rhs.atp
            case .shows:
                return movieSortAscending ? lhs.shows < rhs.shows : lhs.shows > rhs.shows
            case .onlinePct:
                return movieSortAscending ? lhs.onlPct < rhs.onlPct : lhs.onlPct > rhs.onlPct
            case .title:
                let order = lhs.key.localizedCaseInsensitiveCompare(rhs.key)
                return movieSortAscending ? (order == .orderedAscending) : (order == .orderedDescending)
            }
        }
    }

    func setMovieSort(_ field: MovieSortField) {
        if movieSortField == field {
            movieSortAscending.toggle()
        } else {
            movieSortField = field
            movieSortAscending = (field == .title)
        }

        if field != .title {
            reloadTask?.cancel()
            reloadTask = Task {
                await reloadMoviesOnly()
            }
        }
    }

    func toggleMovieSortDirection() {
        movieSortAscending.toggle()
        if movieSortField != .title {
            reloadTask?.cancel()
            reloadTask = Task {
                await reloadMoviesOnly()
            }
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

    func reloadMoviesOnly() async {
        let filter = buildCurrentFilter()
        let rows = await sql.queryGroupBy(
            dimension: .movie,
            filter: filter,
            sort: movieSortField.sqlSortColumn,
            limit: 100
        )
        if Task.isCancelled { return }
        topMovies = rows
    }

    func reload() async {
        isLoading = true
        defer { isLoading = false }

        let filter = buildCurrentFilter()
        let sort = sqlSortColumn
        let movieSort = (movieSortField == .title) ? sort : movieSortField.sqlSortColumn
        let singleDate: String? = (filter.allowedDates?.count == 1) ? filter.allowedDates?.first : nil

        async let kpiTask = sql.queryKPI(filter: filter)
        async let moviesTask = sql.queryGroupBy(dimension: .movie, filter: filter, sort: movieSort, limit: 100)
        async let cinemasTask = sql.queryGroupBy(dimension: .cinema, filter: filter, sort: sort, limit: 100)
        async let citiesTask = sql.queryGroupBy(dimension: .city, filter: filter, sort: sort, limit: 50)
        async let slotsTask = sql.queryGroupBy(dimension: .slot, filter: filter, sort: sort, limit: 20)
        async let dailyTask = sql.queryDailySummaries(filter: filter)
        async let showsTask = sql.queryShows(
            date: singleDate,
            city: filter.city,
            cinema: filter.cinema,
            movie: filter.movie,
            limit: nil
        )

        let (k, m, c, ct, sl, dMap, rawShows) = await (kpiTask, moviesTask, cinemasTask, citiesTask, slotsTask, dailyTask, showsTask)
        if Task.isCancelled { return }

        kpi = k
        topMovies = m
        topCinemas = c
        topCities = ct
        slotBreakdown = sl
        dailySummaries = dMap

        if let allowed = filter.allowedDates {
            let allowedSet = Set(allowed)
            filteredShows = rawShows.filter { allowedSet.contains($0.date) }
        } else {
            filteredShows = rawShows
        }
    }

    func openDrilldown(title: String, movie: String? = nil, cinema: String? = nil, city: String? = nil, date: String? = nil) {
        drilldownTitle = title
        drilldownShows = []
        isDrilldownLoading = true

        let targetCity = city ?? selectedCity
        let targetCinema = cinema ?? selectedCinema
        let targetMovie = movie ?? selectedMovie
        let allowed = buildCurrentFilter().allowedDates

        Task {
            let rows = await sql.queryShows(
                date: date,
                city: targetCity,
                cinema: targetCinema,
                movie: targetMovie,
                limit: nil
            )
            if date == nil, let allowedSet = allowed.map(Set.init) {
                drilldownShows = rows.filter { allowedSet.contains($0.date) }
            } else {
                drilldownShows = rows
            }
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

        if useCustomRange {
            let low = min(customStartDate, customEndDate)
            let high = max(customStartDate, customEndDate)
            guard !low.isEmpty, !high.isEmpty else { return nil }
            return availableDates.filter { $0 >= low && $0 <= high }
        }

        if let fy = selectedFiscalYear {
            return availableDates.filter { $0 >= fy.start && $0 <= fy.end }
        }

        switch datePreset {
        case .all:
            return nil
        case .today:
            return [today]
        case .weekly:
            if let start = cal.date(byAdding: .day, value: -6, to: Date()) {
                let sStr = df.string(from: start)
                return availableDates.filter { $0 >= sStr && $0 <= today }
            }
            return Array(availableDates.prefix(7))
        case .monthly:
            let prefix = String(today.prefix(7))
            return availableDates.filter { $0.hasPrefix(prefix) }
        }
    }
}