import SwiftUI

struct AnalyticsView: View {
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var rangePreset: AnalyticsRangePreset = .all
    @State private var selectedCity: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var sortMetric: AnalyticsSortMetric = .gross
    @State private var searchQuery: String = ""
    @State private var selectedTab: Int = 0
    @State private var pickedCalDate: String? = nil
    @State private var copiedBanner = false

    var body: some View {
        VStack(spacing: 8) {
            let shows = filteredShows()
            let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
            let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
            let totalSold = shows.reduce(0) { $0 + $1.sold }
            let totalCap = shows.reduce(0) { $0 + $1.capacity }
            let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
            let totalONL = shows.reduce(0) { $0 + $1.online_sold }
            let occ = totalCap > 0 ? (Double(totalSold) / Double(totalCap)) * 100.0 : 0.0
            let distinctDays = Set(shows.map(\.date)).count
            let avgDailyGross = distinctDays > 0 ? totalGross / Double(distinctDays) : 0.0

            // Top Executive KPI Card
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("NPR \(QFXHelpers.fmtNp(totalGross))")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(Color(hex: "#34D399"))
                    Spacer()
                    Text("Net: \(QFXHelpers.fmtNp(totalNet))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }

                Text("\(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) tix (\(String(format: "%.1f", occ))%) • \(shows.count) shows across \(distinctDays) day(s)")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text("Avg/Day: NPR \(QFXHelpers.fmtNp(avgDailyGross)) • BO: \(QFXHelpers.fmtNp(totalBO)) vs ONL: \(QFXHelpers.fmtNp(totalONL))")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#60A5FA"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            // Date Range Presets: All, Today, Weekly, 7D, 15D, 30D
            HStack(spacing: 5) {
                ForEach(AnalyticsRangePreset.allCases) { preset in
                    Button {
                        rangePreset = preset
                        pickedCalDate = nil
                    } label: {
                        Text(preset.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .background(rangePreset == preset ? Color(hex: "#7C3AED") : Color(hex: "#1F2937"))
                            .cornerRadius(7)
                    }
                }
            }

            // City, Movie & Sort Filter Bar
            HStack(spacing: 6) {
                Menu {
                    Button("All Cities") { selectedCity = "ALL" }
                    ForEach(allCities(), id: \.self) { city in
                        Button(city) { selectedCity = city }
                    }
                } label: {
                    FilterChipLabel(
                        title: selectedCity == "ALL" ? "City: ALL" : String(selectedCity.prefix(10)),
                        active: selectedCity != "ALL"
                    )
                }

                Menu {
                    Button("All Movies") { selectedMovie = "ALL" }
                    ForEach(allMovies(), id: \.self) { movie in
                        Button(movie) { selectedMovie = movie }
                    }
                } label: {
                    FilterChipLabel(
                        title: selectedMovie == "ALL" ? "Movie: ALL" : String(selectedMovie.prefix(10)),
                        active: selectedMovie != "ALL"
                    )
                }

                Menu {
                    ForEach(AnalyticsSortMetric.allCases) { metric in
                        Button("Sort: \(metric.rawValue)") { sortMetric = metric }
                    }
                } label: {
                    FilterChipLabel(
                        title: "Sort: \(sortMetric.rawValue)",
                        active: true,
                        customColor: Color(hex: "#1E3A8A")
                    )
                }
            }

            // Search Input
            TextField("Search movie, cinema, hall, city, or channel...", text: $searchQuery)
                .font(.system(size: 13))
                .padding(8)
                .background(Color(hex: "#161B26"))
                .cornerRadius(8)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            // 5 Tabs matching QFXAnalyticsApp
            Picker("Analytics Tab", selection: $selectedTab) {
                Text("Movies").tag(0)
                Text("Calendar").tag(1)
                Text("BO vs ONL").tag(2)
                Text("Cinemas").tag(3)
                Text("Cities").tag(4)
            }
            .pickerStyle(.segmented)

            Group {
                switch selectedTab {
                case 0:
                    AnalyticsMoviesTab(
                        shows: shows,
                        totalGross: totalGross,
                        sortMetric: sortMetric
                    )
                case 1:
                    CalendarPanelView(
                        shows: shows,
                        availableDates: storage.availableDates,
                        pickedCalDate: $pickedCalDate,
                        onSelectShow: onSelectShow
                    )
                case 2:
                    AnalyticsChannelTab(shows: shows)
                case 3:
                    AnalyticsCinemasTab(
                        shows: shows,
                        sortMetric: sortMetric
                    )
                default:
                    AnalyticsCitiesTab(
                        shows: shows,
                        sortMetric: sortMetric,
                        onSelectShow: onSelectShow
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle(copiedBanner ? "Copied Report!" : "QFX Analytics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Copy") {
                    copyAnalyticsReport(shows: filteredShows())
                }
                Button("Reset") {
                    rangePreset = .all
                    selectedCity = "ALL"
                    selectedMovie = "ALL"
                    searchQuery = ""
                    pickedCalDate = nil
                }
                Button("Reload") {
                    Task { await storage.refreshCache(force: true) }
                }
            }
        }
        .task {
            await storage.refreshCache()
        }
    }

    private func allCities() -> [String] {
        Array(Set(storage.cachedShowsList.map(\.city).filter { !$0.isEmpty })).sorted()
    }

    private func allMovies() -> [String] {
        Array(Set(storage.cachedShowsList.map(\.movie).filter { !$0.isEmpty })).sorted()
    }

    private func allowedDateSet() -> Set<String>? {
        let sortedDates = Array(storage.availableDates).sorted(by: >)
        switch rangePreset {
        case .all:
            return nil
        case .today:
            let today = QFXHelpers.todayString()
            if storage.availableDates.contains(today) { return [today] }
            return sortedDates.first.map { [$0] } ?? []
        case .weekly, .last7:
            return Set(sortedDates.prefix(7))
        case .last15:
            return Set(sortedDates.prefix(15))
        case .last30:
            return Set(sortedDates.prefix(30))
        }
    }

    private func filteredShows() -> [ShowRecord] {
        let allowedDates = allowedDateSet()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return storage.cachedShowsList.filter { s in
            if let allowed = allowedDates, !allowed.contains(s.date) { return false }
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            if !q.isEmpty {
                let hay = "\(s.ss_id) \(s.date) \(s.city) \(s.cinema) \(s.hall) \(s.movie) \(s.channel_breakdown)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private func copyAnalyticsReport(shows: [ShowRecord]) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100.0 : 0.0
        let days = Set(shows.map(\.date)).count

        var lines = [
            "📈 QFX Analytics Report (\(rangePreset.rawValue) | City: \(selectedCity) | Movie: \(selectedMovie))",
            "Days: \(days) | Shows: \(shows.count) | Tickets: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)",
            "Gross: NPR \(QFXHelpers.fmtNp(totalGross)) | Net: NPR \(QFXHelpers.fmtNp(totalNet)) | BO: \(QFXHelpers.fmtNp(totalBO)) vs ONL: \(QFXHelpers.fmtNp(totalONL))",
            ""
        ]
        for (idx, item) in AnalyticsAggregator.aggregate(shows: shows, by: \.movie, sortBy: sortMetric).enumerated() {
            lines.append("\(idx + 1). \(item.key): NPR \(QFXHelpers.fmtNp(item.gross)) | \(QFXHelpers.fmtNp(item.sold)) tix (\(String(format: "%.1f", item.occ))%)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedBanner = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedBanner = false
        }
    }
}