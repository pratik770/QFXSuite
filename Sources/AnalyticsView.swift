import SwiftUI
import Charts

struct DailyTrendBarSelection: Identifiable, Equatable {
    let id: String
    let date: String
    let weekStart: String
    let weekEnd: String
    let series: String
    let gross: Double
    let sold: Int
    let shows: Int
}

struct NepaliYearRangeOption: Identifiable, Equatable {
    let bsYear: Int
    let startDate: String // yyyy-MM-dd (Baisakh 1)
    let endDate: String // yyyy-MM-dd (Chaitra end)

    var id: Int { bsYear }
    var label: String { "BS \(bsYear)" }

    /// Standard Bikram Sambat calendar year boundaries (Baisakh 1 – Chaitra end).
    static let allYears: [NepaliYearRangeOption] = [
        NepaliYearRangeOption(bsYear: 2080, startDate: "2023-04-14", endDate: "2024-04-12"),
        NepaliYearRangeOption(bsYear: 2081, startDate: "2024-04-13", endDate: "2025-04-13"),
        NepaliYearRangeOption(bsYear: 2082, startDate: "2025-04-14", endDate: "2026-04-13"),
        NepaliYearRangeOption(bsYear: 2083, startDate: "2026-04-14", endDate: "2027-04-13"),
        NepaliYearRangeOption(bsYear: 2084, startDate: "2027-04-14", endDate: "2028-04-12")
    ]

    func matchingDateCount(in availableDates: [String]) -> Int {
        availableDates.filter { $0 >= startDate && $0 <= endDate }.count
    }
}

enum DailyTrendSortOption: String, CaseIterable, Identifiable {
    case dateDesc = "Latest"
    case dateAsc = "Oldest"
    case grossDesc = "Gross ↓"
    case soldDesc = "Tickets ↓"
    case showsDesc = "Shows ↓"

    var id: String { rawValue }
}

enum DrilldownSortOption: String, CaseIterable, Identifiable {
    case grossDesc = "Gross ↓"
    case occDesc = "Occ ↓"
    case soldDesc = "Sold ↓"
    case timeAsc = "Time"

    var id: String { rawValue }
}

struct AnalyticsView: View {
    let onSelectShow: (ShowRecord) -> Void

    @StateObject private var vm = AnalyticsViewModel()
    @State private var showMoviePicker = false
    @State private var showCustomRangeSheet = false
    @State private var salesChartMode: DailySalesSeriesMode = .total
    @State private var salesSeriesPoints: [DailySalesSeriesPoint] = []
    @State private var isLoadingChart = false
    @State private var shareImageURL: URL? = nil
    @State private var selectedDayDetail: DailyTrendBarSelection? = nil
    @State private var isTopCinemasExpanded: Bool = false
    @State private var selectedNepaliYear: NepaliYearRangeOption? = nil
    @State private var trendSort: DailyTrendSortOption = .dateDesc

    var body: some View {
        VStack(spacing: 0) {
            filterHeaderBar
            tabStripBar
            selectedDateBanner

            if vm.isLoading && vm.kpi.showCount == 0 {
                Spacer()
                ProgressView("Querying SQLite Analytics...")
                    .tint(Color(hex: "#60A5FA"))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                Spacer()
            } else {
                contentBody
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("Box Office Analytics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    exportExecutiveShareCard()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .bold))
                }
            }
        }
        .task {
            await vm.bootstrap()
            await reloadSalesChart()
        }
        .onChange(of: salesChartMode) { _, _ in
            Task { await reloadSalesChart() }
        }
        .onChange(of: vm.kpi.showCount) { _, _ in
            Task { await reloadSalesChart() }
        }
        .sheet(isPresented: $showMoviePicker) {
            AnalyticsMovieFilterSheet(
                selectedMovie: $vm.selectedMovie,
                movies: vm.topMovies.map(\.key),
                onSelect: { vm.triggerReload() }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showCustomRangeSheet) {
            AnalyticsCustomRangeSheet(
                startDate: $vm.customStartDate,
                endDate: $vm.customEndDate,
                availableDates: vm.availableDates,
                onApply: {
                    selectedNepaliYear = nil
                    vm.useCustomRange = true
                    vm.triggerReload()
                }
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: Binding(
            get: { vm.drilldownTitle != nil },
            set: { if !$0 { vm.closeDrilldown() } }
        )) {
            AnalyticsDrilldownSheet(
                title: vm.drilldownTitle ?? "Shows",
                shows: vm.drilldownShows,
                isLoading: vm.isDrilldownLoading,
                onSelectShow: { show in
                    vm.closeDrilldown()
                    onSelectShow(show)
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { shareImageURL != nil },
            set: { if !$0 { shareImageURL = nil } }
        )) {
            if let url = shareImageURL {
                ShareActivitySheet(items: [url])
            }
        }
        .sheet(item: $selectedDayDetail) { detail in
            DailyTrendDetailSheet(
                detail: detail,
                mode: salesChartMode,
                onViewShows: {
                    selectedDayDetail = nil
                    let movieArg: String? = (salesChartMode == .byMovie && detail.series != "Others") ? detail.series : nil
                    let cinemaArg: String? = (salesChartMode == .byCinema && detail.series != "Others") ? detail.series : nil
                    vm.openDrilldown(
                        title: "📅 Shows on \(detail.date)",
                        movie: movieArg,
                        cinema: cinemaArg,
                        date: detail.date
                    )
                }
            )
            .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch vm.selectedTab {
        case .overview:
            ScrollView {
                VStack(spacing: 12) {
                    OverviewTabContent(
                        kpi: vm.kpi,
                        topMovies: vm.topMovies,
                        topCinemas: [],
                        slotBreakdown: vm.slotBreakdown,
                        onTapMovie: { title in
                            vm.openDrilldown(title: "🎬 \(title)", movie: title)
                        },
                        onTapCinema: { name in
                            vm.openDrilldown(title: "🏢 \(name)", cinema: name)
                        }
                    )

                    TopCinemasCardSection(
                        cinemas: vm.topCinemas,
                        isExpanded: $isTopCinemasExpanded,
                        onSelectCinema: { name in
                            vm.openDrilldown(title: "🏢 \(name)", cinema: name)
                        }
                    )

                    DailySalesChartSection(
                        mode: $salesChartMode,
                        sortOption: $trendSort,
                        points: salesSeriesPoints,
                        isLoading: isLoadingChart,
                        onSelectDay: { item in
                            selectedDayDetail = item
                        }
                    )
                }
                .padding(12)
            }

        case .calendar:
            ScrollView {
                CalendarPanelView(
                    dailySummaries: vm.dailySummaries,
                    onSelectDate: { dateStr in
                        vm.openDrilldown(title: "📅 Shows on \(dateStr)", date: dateStr)
                    }
                )
                .padding(12)
            }

        case .movies:
            ScrollView {
                MoviesTabContent(
                    rows: vm.sortedTopMovies,
                    sortField: vm.movieSortField,
                    ascending: vm.movieSortAscending,
                    onSelectSort: { vm.setMovieSort($0) },
                    onToggleDirection: { vm.toggleMovieSortDirection() },
                    onTapMovie: { movieTitle in
                        vm.openDrilldown(title: "🎬 \(movieTitle)", movie: movieTitle)
                    }
                )
                .padding(12)
            }

        case .cinemas:
            AnalyticsCinemasTab(
                shows: vm.filteredShows,
                sortMetric: vm.sortMetric,
                onSelectShow: onSelectShow
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)

        case .cities:
            AnalyticsCitiesTab(
                shows: vm.filteredShows,
                sortMetric: vm.sortMetric,
                onSelectShow: onSelectShow
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)

        case .timeSlots:
            AnalyticsSlotsTab(
                shows: vm.filteredShows,
                totalGross: vm.kpi.grossNPR,
                sortMetric: vm.sortMetric,
                onSelectShow: onSelectShow
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)

        case .channels:
            AnalyticsChannelTab(shows: vm.filteredShows)
                .padding(.horizontal, 12)
                .padding(.top, 8)
        }
    }

    private func reloadSalesChart() async {
        isLoadingChart = true
        defer { isLoadingChart = false }
        let pts = await SQLiteIndexEngine.shared.queryDailySalesSeries(
            filter: vm.currentSQLFilter,
            mode: salesChartMode,
            maxSeries: 5
        )
        salesSeriesPoints = pts
    }

    private var activeDateRangeLabel: String {
        if let ny = selectedNepaliYear { return ny.label }
        if vm.useCustomRange { return "\(vm.customStartDate) → \(vm.customEndDate)" }
        if let fy = vm.selectedFiscalYear { return fy.label }
        return vm.datePreset.rawValue
    }

    private var selectedDateBannerText: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"

        let display = DateFormatter()
        display.dateFormat = "d MMM yyyy"

        let fmt: (String) -> String = { raw in
            guard let d = df.date(from: raw) else { return raw }
            return display.string(from: d)
        }

        if let ny = selectedNepaliYear {
            return "\(ny.label): \(fmt(ny.startDate)) – \(fmt(ny.endDate))"
        }
        if vm.useCustomRange {
            let low = min(vm.customStartDate, vm.customEndDate)
            let high = max(vm.customStartDate, vm.customEndDate)
            if low == high {
                return "Selected Date: \(fmt(low))"
            }
            return "Range: \(fmt(low)) – \(fmt(high))"
        }
        if let fy = vm.selectedFiscalYear {
            return "\(fy.label): \(fmt(fy.start)) – \(fmt(fy.end))"
        }
        if !vm.kpi.minDate.isEmpty && !vm.kpi.maxDate.isEmpty {
            if vm.kpi.minDate == vm.kpi.maxDate {
                return "\(vm.datePreset.rawValue): \(fmt(vm.kpi.minDate))"
            }
            return "\(vm.datePreset.rawValue): \(fmt(vm.kpi.minDate)) – \(fmt(vm.kpi.maxDate))"
        }
        return "Selected: \(vm.datePreset.rawValue)"
    }

    private var selectedDateBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(hex: "#93C5FD"))
            Text(selectedDateBannerText)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(Color(hex: "#D1D5DB"))
                .lineLimit(1)
            Spacer()
            if vm.kpi.dayCount > 0 {
                Text("\(vm.kpi.dayCount)d")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: "#93C5FD"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(hex: "#111827"))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(Color(hex: "#1F2937")),
            alignment: .bottom
        )
    }

    private func exportExecutiveShareCard() {
        let titleRange = activeDateRangeLabel
        let span = vm.kpi.minDate.isEmpty ? "—" : "\(vm.kpi.minDate) to \(vm.kpi.maxDate)"
        let entries = vm.topMovies.map { toStatEntry($0) }
        if let url = AnalyticsAggregator.renderExecutiveCard4x5(
            titleRange: titleRange,
            dateSpan: span,
            totalGross: vm.kpi.grossNPR,
            totalNet: vm.kpi.netNPR,
            totalSold: vm.kpi.sold,
            totalCap: vm.kpi.capacity,
            totalShows: vm.kpi.showCount,
            totalBO: vm.kpi.boSold,
            totalONL: vm.kpi.onlSold,
            topMovies: entries
        ) {
            shareImageURL = url
        }
    }

    private func toStatEntry(_ row: SQLRankedGroupRow) -> AnalyticsStatEntry {
        AnalyticsStatEntry(
            key: row.key,
            gross: row.gross,
            net: row.net,
            sold: row.sold,
            cap: row.cap,
            bo: row.bo,
            onl: row.onl,
            shows: row.shows,
            activeDays: row.activeDays,
            occ: row.occ
        )
    }

    private var availableNepaliYears: [NepaliYearRangeOption] {
        let matched = NepaliYearRangeOption.allYears.filter { $0.matchingDateCount(in: vm.availableDates) > 0 }
        return matched.isEmpty ? NepaliYearRangeOption.allYears : matched
    }

    private var filterHeaderBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AnalyticsRangePreset.allCases) { preset in
                        let isActive = !vm.useCustomRange && vm.selectedFiscalYear == nil && selectedNepaliYear == nil && vm.datePreset == preset
                        Button {
                            selectedNepaliYear = nil
                            vm.useCustomRange = false
                            vm.selectedFiscalYear = nil
                            vm.datePreset = preset
                            vm.triggerReload()
                        } label: {
                            Text(preset.rawValue)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(isActive ? .white : Color(hex: "#9CA3AF"))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(isActive ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                                .cornerRadius(7)
                        }
                    }

                    Menu {
                        if vm.availableFiscalYears.isEmpty {
                            Text("No fiscal year data available")
                        } else {
                            ForEach(vm.availableFiscalYears) { fy in
                                Button {
                                    selectedNepaliYear = nil
                                    vm.useCustomRange = false
                                    vm.selectedFiscalYear = fy
                                    vm.triggerReload()
                                } label: {
                                    HStack {
                                        Text("\(fy.label) (\(fy.matchingDates.count)d)")
                                        if vm.selectedFiscalYear?.id == fy.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        let isFYActive = !vm.useCustomRange && vm.selectedFiscalYear != nil && selectedNepaliYear == nil
                        HStack(spacing: 4) {
                            Text(vm.selectedFiscalYear?.label ?? "Fiscal Year")
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(isFYActive ? .white : Color(hex: "#9CA3AF"))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(isFYActive ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                        .cornerRadius(7)
                    }

                    Menu {
                        ForEach(availableNepaliYears) { ny in
                            let dayCount = ny.matchingDateCount(in: vm.availableDates)
                            Button {
                                selectedNepaliYear = ny
                                vm.selectedFiscalYear = nil
                                vm.customStartDate = ny.startDate
                                vm.customEndDate = ny.endDate
                                vm.useCustomRange = true
                                vm.triggerReload()
                            } label: {
                                HStack {
                                    Text(dayCount > 0 ? "\(ny.label) (\(dayCount)d)" : ny.label)
                                    if selectedNepaliYear?.id == ny.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        let isNYActive = vm.useCustomRange && selectedNepaliYear != nil
                        HStack(spacing: 4) {
                            Text(selectedNepaliYear?.label ?? "Nepali Year")
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(isNYActive ? .white : Color(hex: "#9CA3AF"))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(isNYActive ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                        .cornerRadius(7)
                    }

                    Button {
                        vm.selectedFiscalYear = nil
                        selectedNepaliYear = nil
                        showCustomRangeSheet = true
                    } label: {
                        let isCustomActive = vm.useCustomRange && selectedNepaliYear == nil
                        Text(isCustomActive ? "Custom ✓" : "Custom")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(isCustomActive ? .white : Color(hex: "#9CA3AF"))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(isCustomActive ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                            .cornerRadius(7)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Menu {
                        Button("All Cities") {
                            vm.selectedCity = "ALL"
                            vm.selectedCinema = "ALL"
                            vm.triggerReload()
                        }
                        ForEach(vm.availableCities, id: \.self) { city in
                            Button(city) {
                                vm.selectedCity = city
                                vm.selectedCinema = "ALL"
                                vm.triggerReload()
                            }
                        }
                    } label: {
                        filterChipLabel(
                            icon: "🌆",
                            text: vm.selectedCity == "ALL" ? "All Cities" : vm.selectedCity,
                            active: vm.selectedCity != "ALL"
                        )
                    }

                    Menu {
                        Button("All Cinemas") {
                            vm.selectedCinema = "ALL"
                            vm.triggerReload()
                        }
                        ForEach(vm.availableCinemas, id: \.self) { cin in
                            Button(cin) {
                                vm.selectedCinema = cin
                                vm.triggerReload()
                            }
                        }
                    } label: {
                        filterChipLabel(
                            icon: "🏢",
                            text: vm.selectedCinema == "ALL" ? "All Cinemas" : vm.selectedCinema,
                            active: vm.selectedCinema != "ALL"
                        )
                    }

                    Button {
                        showMoviePicker = true
                    } label: {
                        filterChipLabel(
                            icon: "🎬",
                            text: vm.selectedMovie == "ALL" ? "All Movies" : vm.selectedMovie,
                            active: vm.selectedMovie != "ALL"
                        )
                    }

                    Menu {
                        ForEach(AnalyticsSortMetric.allCases) { m in
                            Button {
                                vm.sortMetric = m
                                vm.triggerReload()
                            } label: {
                                HStack {
                                    Text(m.rawValue)
                                    if vm.sortMetric == m {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        filterChipLabel(
                            icon: "⇅",
                            text: "Sort: \(vm.sortMetric.rawValue)",
                            active: false
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: "#131926"))
    }

    private func filterChipLabel(icon: String, text: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Text(icon)
            Text(text)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .bold))
        }
        .font(.system(size: 11, weight: .bold))
        .foregroundColor(active ? .white : Color(hex: "#D1D5DB"))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(active ? Color(hex: "#059669") : Color(hex: "#1F2937"))
        .cornerRadius(7)
    }

    private var tabStripBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(AnalyticsTab.allCases) { tab in
                    Button {
                        vm.selectedTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Text(tab.icon)
                            Text(tab.rawValue)
                        }
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(vm.selectedTab == tab ? .white : Color(hex: "#9CA3AF"))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(vm.selectedTab == tab ? Color(hex: "#7C3AED") : Color(hex: "#111827"))
                        .cornerRadius(8)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(Color(hex: "#0F172A"))
    }
}

// MARK: - Unified Top Cinemas Card (Top 5 Visible + Expandable Remaining List)
struct TopCinemasCardSection: View {
    let cinemas: [SQLRankedGroupRow]
    @Binding var isExpanded: Bool
    let onSelectCinema: (String) -> Void

    var body: some View {
        let visibleCinemas = isExpanded ? cinemas : Array(cinemas.prefix(5))
        let hiddenCount = max(0, cinemas.count - 5)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("🏢 Top Cinemas")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                if cinemas.count > 5 {
                    Text("\(visibleCinemas.count) of \(cinemas.count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
            }

            if cinemas.isEmpty {
                Text("No cinema records for this filter.")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(visibleCinemas.enumerated()), id: \.element.id) { idx, cin in
                        Button {
                            onSelectCinema(cin.key)
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#60A5FA"))
                                    .frame(width: 28, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cin.key)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text("\(cin.shows) shows • \(QFXHelpers.fmtNp(cin.sold)) tix • Occ \(String(format: "%.1f", cin.occ))%")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }

                                Spacer()

                                Text("NPR \(QFXHelpers.fmtNp(cin.gross))")
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#34D399"))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if hiddenCount > 0 {
                    Divider().background(Color(hex: "#1F2937"))

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Spacer()
                            Text(isExpanded ? "Show Less" : "Show \(hiddenCount) More Cinemas")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(Color(hex: "#60A5FA"))
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color(hex: "#60A5FA"))
                            Spacer()
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }
}

// MARK: - Movies Leaderboard Section
struct AnalyticsMoviesLeaderboard: View {
    let entries: [AnalyticsStatEntry]
    let totalGross: Double
    let sortMetric: AnalyticsSortMetric
    let onSelectMovie: (String) -> Void

    var body: some View {
        let sorted = entries.sorted { a, b in
            let va = a.metricNumericValue(for: sortMetric)
            let vb = b.metricNumericValue(for: sortMetric)
            if va != vb { return va > vb }
            if a.gross != b.gross { return a.gross > b.gross }
            if a.sold != b.sold { return a.sold > b.sold }
            if a.shows != b.shows { return a.shows > b.shows }
            return a.key.localizedCaseInsensitiveCompare(b.key) == .orderedAscending
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("🎬 \(sortMetric.chartHeading)")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(.white)

            if sorted.isEmpty {
                Text("No movie records found for this filter.")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                ForEach(Array(sorted.enumerated()), id: \.element.id) { idx, item in
                    let share = totalGross > 0 ? (item.gross / totalGross) * 100.0 : 0.0
                    Button {
                        onSelectMovie(item.key)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("#\(idx + 1) \(item.key) (\(String(format: "%.1f", share))%)")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.formattedMetricValue(for: sortMetric))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#34D399"))
                            }

                            Text("\(item.activeDays)d • NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • ATP \(item.atp) • ONL \(item.onlPct)%")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                                .multilineTextAlignment(.leading)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: "#161B26"))
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Daily Sales Bar Chart (Daily Bars, <10d Individual Days vs >=10d Week Brackets)
private struct WeekBracketGroup: Identifiable, Equatable {
    let id: String
    let weekStart: String
    let weekEnd: String
    let datesOrdered: [String]
    let label: String
}

struct DailySalesChartSection: View {
    @Binding var mode: DailySalesSeriesMode
    @Binding var sortOption: DailyTrendSortOption
    let points: [DailySalesSeriesPoint]
    let isLoading: Bool
    let onSelectDay: (DailyTrendBarSelection) -> Void

    private static let palette: [Color] = [
        Color(hex: "#3B82F6"),
        Color(hex: "#10B981"),
        Color(hex: "#F59E0B"),
        Color(hex: "#A855F7"),
        Color(hex: "#EF4444"),
        Color(hex: "#06B6D4"),
        Color(hex: "#EC4899")
    ]

    private static let ymdFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let monDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM dd"
        return df
    }()

    private static var sunToSatCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 1 // Sunday = 1, Saturday = 7
        return cal
    }

    private func sunSatBounds(for ymd: String) -> (start: String, end: String) {
        guard let date = Self.ymdFormatter.date(from: ymd) else { return (ymd, ymd) }
        let cal = Self.sunToSatCalendar
        let weekday = cal.component(.weekday, from: date) // 1 = Sun ... 7 = Sat
        let daysFromSunday = weekday - 1
        guard let sunday = cal.date(byAdding: .day, value: -daysFromSunday, to: date),
              let saturday = cal.date(byAdding: .day, value: 6, to: sunday) else {
            return (ymd, ymd)
        }
        return (Self.ymdFormatter.string(from: sunday), Self.ymdFormatter.string(from: saturday))
    }

    private func formattedMonthDay(_ ymd: String) -> String {
        guard let date = Self.ymdFormatter.date(from: ymd) else {
            return ymd.count >= 10 ? String(ymd.suffix(5)) : ymd
        }
        return Self.monDayFormatter.string(from: date)
    }

    private var orderedDates: [String] {
        var grossByDate: [String: Double] = [:]
        var soldByDate: [String: Int] = [:]
        var showsByDate: [String: Int] = [:]
        for pt in points {
            grossByDate[pt.date, default: 0] += pt.gross
            soldByDate[pt.date, default: 0] += pt.sold
            showsByDate[pt.date, default: 0] += pt.shows
        }
        let uniqueDates = Array(grossByDate.keys)
        return uniqueDates.sorted { a, b in
            switch sortOption {
            case .dateDesc:
                return a > b
            case .dateAsc:
                return a < b
            case .grossDesc:
                let ga = grossByDate[a, default: 0]
                let gb = grossByDate[b, default: 0]
                return ga != gb ? ga > gb : a > b
            case .soldDesc:
                let sa = soldByDate[a, default: 0]
                let sb = soldByDate[b, default: 0]
                return sa != sb ? sa > sb : a > b
            case .showsDesc:
                let sha = showsByDate[a, default: 0]
                let shb = showsByDate[b, default: 0]
                return sha != shb ? sha > shb : a > b
            }
        }
    }

    private var isShortDateRange: Bool {
        let dates = orderedDates.sorted(by: >)
        guard let newestStr = dates.first,
              let oldestStr = dates.last,
              let newest = Self.ymdFormatter.date(from: newestStr),
              let oldest = Self.ymdFormatter.date(from: oldestStr) else {
            return dates.count < 10
        }
        let spanDays = max(1, Calendar.current.dateComponents([.day], from: oldest, to: newest).day.map { $0 + 1 } ?? dates.count)
        return spanDays < 10
    }

    private var weekBracketGroups: [WeekBracketGroup] {
        var byWeekStart: [String: (weekEnd: String, dates: [String])] = [:]
        for d in orderedDates {
            let bounds = sunSatBounds(for: d)
            var entry = byWeekStart[bounds.start] ?? (bounds.end, [])
            entry.dates.append(d)
            byWeekStart[bounds.start] = entry
        }
        return byWeekStart.keys.sorted(by: >).compactMap { wkStart in
            guard let entry = byWeekStart[wkStart], !entry.dates.isEmpty else { return nil }
            let lbl = "(\(formattedMonthDay(wkStart)))-(\(formattedMonthDay(entry.weekEnd)))"
            return WeekBracketGroup(
                id: wkStart,
                weekStart: wkStart,
                weekEnd: entry.weekEnd,
                datesOrdered: entry.dates,
                label: lbl
            )
        }
    }

    private var seriesNames: [String] {
        var totals: [String: Double] = [:]
        for p in points { totals[p.series, default: 0] += p.gross }
        return totals.sorted { a, b in
            if a.key == "Others" { return false }
            if b.key == "Others" { return true }
            return a.value > b.value
        }.map(\.key)
    }

    private func colorForSeries(_ name: String) -> Color {
        if mode == .total { return Color(hex: "#3B82F6") }
        if name == "Others" { return Color(hex: "#6B7280") }
        let idx = seriesNames.firstIndex(of: name) ?? 0
        return Self.palette[idx % Self.palette.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("📈 Daily Sales Trend")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                if isLoading {
                    ProgressView()
                        .tint(Color(hex: "#60A5FA"))
                        .scaleEffect(0.75)
                }
                Menu {
                    ForEach(DailyTrendSortOption.allCases) { opt in
                        Button {
                            sortOption = opt
                        } label: {
                            HStack {
                                Text(opt.rawValue)
                                if sortOption == opt {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(sortOption.rawValue)
                    }
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(6)
                }
            }

            Picker("Chart Mode", selection: $mode) {
                ForEach(DailySalesSeriesMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if points.isEmpty {
                Text("No daily sales data available for the active filter.")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                let datesOrdered = orderedDates
                let shortRange = isShortDateRange
                let groups = weekBracketGroups
                let orderedSeries = seriesNames
                let availableW = max(260, UIScreen.main.bounds.width - 56)

                let colWidth: CGFloat = {
                    if shortRange {
                        let minNeeded = CGFloat(datesOrdered.count) * 58 + 72
                        return max(54, minNeeded / CGFloat(max(1, datesOrdered.count)))
                    } else {
                        return mode == .total ? 32 : 36
                    }
                }()
                let chartWidth = max(CGFloat(datesOrdered.count) * colWidth + 96, availableW)
                let bottomAreaHeight: CGFloat = shortRange ? 22 : 26

                let dayTickStride = max(1, Int(ceil(54.0 / colWidth)))
                let dayTicks = datesOrdered.enumerated().compactMap { idx, d in
                    idx % dayTickStride == 0 ? d : nil
                }

                ScrollView(.horizontal, showsIndicators: true) {
                    Chart(points) { pt in
                        BarMark(
                            x: .value("Date", pt.date),
                            y: .value("Gross NPR", pt.gross)
                        )
                        .foregroundStyle(by: .value("Series", pt.series))
                        .cornerRadius(3)
                    }
                    .chartXScale(domain: datesOrdered)
                    .chartForegroundStyleScale(
                        domain: orderedSeries,
                        range: orderedSeries.map { colorForSeries($0) }
                    )
                    .chartXAxis(shortRange ? .automatic : .hidden)
                    .chartLegend(.hidden)
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            ZStack(alignment: .topLeading) {
                                Rectangle()
                                    .fill(Color.clear)
                                    .contentShape(Rectangle())
                                    .onTapGesture { location in
                                        guard let plotFrame = proxy.plotFrame else { return }
                                        let frame = geo[plotFrame]
                                        let xInPlot = location.x - frame.origin.x
                                        let yInPlot = location.y - frame.origin.y
                                        guard xInPlot >= 0, xInPlot <= frame.width,
                                              yInPlot >= 0, yInPlot <= frame.height,
                                              let tappedDate: String = proxy.value(atX: xInPlot),
                                              let tappedGross: Double = proxy.value(atY: yInPlot, as: Double.self) else {
                                            return
                                        }

                                        let dayMatches = points.filter { $0.date == tappedDate }
                                        guard !dayMatches.isEmpty else { return }

                                        let bounds = sunSatBounds(for: tappedDate)
                                        let chosen: DailySalesSeriesPoint
                                        if mode == .total {
                                            chosen = dayMatches.first!
                                        } else {
                                            var running = 0.0
                                            var picked: DailySalesSeriesPoint? = nil
                                            for seg in dayMatches.reversed() {
                                                running += seg.gross
                                                if tappedGross <= running {
                                                    picked = seg
                                                    break
                                                }
                                            }
                                            chosen = picked ?? dayMatches.first!
                                        }

                                        onSelectDay(
                                            DailyTrendBarSelection(
                                                id: "\(chosen.date)|\(chosen.series)",
                                                date: chosen.date,
                                                weekStart: bounds.start,
                                                weekEnd: bounds.end,
                                                series: chosen.series,
                                                gross: chosen.gross,
                                                sold: chosen.sold,
                                                shows: chosen.shows
                                            )
                                        )
                                    }

                                if !shortRange, let plotFrame = proxy.plotFrame {
                                    let frame = geo[plotFrame]
                                    let halfStep: CGFloat = datesOrdered.count > 1
                                        ? abs((proxy.position(forX: datesOrdered[1]) ?? 0) - (proxy.position(forX: datesOrdered[0]) ?? 0)) * 0.45
                                        : 16

                                    ForEach(groups) { grp in
                                        let xs = grp.datesOrdered.compactMap { proxy.position(forX: $0) }
                                        if let minX = xs.min(), let maxX = xs.max() {
                                            let leftX = frame.origin.x + minX - halfStep
                                            let rightX = frame.origin.x + maxX + halfStep
                                            let spanW = max(24, rightX - leftX)
                                            let topY = frame.maxY + 4

                                            WeekBracketView(label: grp.label)
                                                .frame(width: spanW, height: bottomAreaHeight)
                                                .position(x: leftX + spanW / 2, y: topY + bottomAreaHeight / 2)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { val in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                .foregroundStyle(Color(hex: "#1F2937"))
                            AxisValueLabel {
                                if let num = val.as(Double.self) {
                                    Text(compactNPR(num))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                        .fixedSize()
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        if shortRange {
                            AxisMarks(values: dayTicks) { val in
                                if let d = val.as(String.self) {
                                    AxisTick(stroke: StrokeStyle(lineWidth: 1))
                                        .foregroundStyle(Color(hex: "#6B7280"))
                                    AxisValueLabel(centered: true, collisionResolution: .greedy(minimumSpacing: 12)) {
                                        Text(formattedMonthDay(d))
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .foregroundColor(Color(hex: "#E5E7EB"))
                                            .lineLimit(1)
                                            .fixedSize()
                                            .padding(.top, 4)
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: chartWidth, height: 195)
                    .padding(.bottom, shortRange ? 0 : bottomAreaHeight + 6)
                    .padding(.leading, 8)
                    .padding(.trailing, 28)
                    .padding(.top, 6)
                }

                if mode != .total && !orderedSeries.isEmpty {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 130), spacing: 8, alignment: .leading)],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(orderedSeries, id: \.self) { name in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(colorForSeries(name))
                                    .frame(width: 8, height: 8)
                                Text(name)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(Color(hex: "#D1D5DB"))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }

                HStack {
                    Text(shortRange
                        ? "Sorted by \(sortOption.rawValue) • Individual days (<10d span) • Tap any bar"
                        : "Sorted by \(sortOption.rawValue) • |———(Date)———| Sun–Sat week span • Tap any bar")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                    Spacer()
                }

                if mode != .total {
                    Text("Showing top \(min(5, orderedSeries.filter { $0 != "Others" }.count)) \(mode == .byMovie ? "movies" : "cinemas") stacked daily (remaining grouped into Others).")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func compactNPR(_ val: Double) -> String {
        if val >= 10_000_000 { return String(format: "%.1fCr", val / 10_000_000) }
        if val >= 100_000 { return String(format: "%.1fL", val / 100_000) }
        if val >= 1_000 { return String(format: "%.0fK", val / 1_000) }
        return "\(Int(val))"
    }
}

private struct WeekBracketView: View {
    let label: String

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color(hex: "#9CA3AF"))
                .frame(width: 1.5, height: 8)

            Rectangle()
                .fill(Color(hex: "#4B5563"))
                .frame(height: 1)

            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(Color(hex: "#E5E7EB"))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 4)

            Rectangle()
                .fill(Color(hex: "#4B5563"))
                .frame(height: 1)

            Rectangle()
                .fill(Color(hex: "#9CA3AF"))
                .frame(width: 1.5, height: 8)
        }
    }
}

struct DailyTrendDetailSheet: View {
    let detail: DailyTrendBarSelection
    let mode: DailySalesSeriesMode
    let onViewShows: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var atp: Int {
        detail.sold > 0 ? Int((detail.gross / Double(detail.sold)).rounded()) : 0
    }

    private var grossPerShow: Double {
        detail.shows > 0 ? detail.gross / Double(detail.shows) : 0.0
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Label(detail.date, systemImage: "calendar")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(hex: "#1D4ED8"))
                            .cornerRadius(6)

                        Text("Week: \(detail.weekStart) → \(detail.weekEnd)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(Color(hex: "#93C5FD"))
                    }

                    Text(mode == .total ? "Daily Sales" : detail.series)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)

                    Text("NPR \(QFXHelpers.fmtNp(detail.gross))")
                        .font(.system(size: 24, weight: .heavy, design: .monospaced))
                        .foregroundColor(Color(hex: "#34D399"))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: "#161B26"))
                .cornerRadius(12)

                VStack(spacing: 10) {
                    detailRow(label: "Tickets Sold", value: "\(QFXHelpers.fmtNp(detail.sold)) tix")
                    Divider().background(Color(hex: "#1F2937"))
                    detailRow(label: "Shows", value: "\(QFXHelpers.fmtNp(detail.shows))")
                    Divider().background(Color(hex: "#1F2937"))
                    detailRow(label: "Gross / Show", value: "NPR \(QFXHelpers.fmtNp(grossPerShow))")
                    Divider().background(Color(hex: "#1F2937"))
                    detailRow(label: "Average Ticket Price", value: "NPR \(atp)")
                }
                .padding(14)
                .background(Color(hex: "#161B26"))
                .cornerRadius(12)

                Button {
                    onViewShows()
                } label: {
                    Text("Inspect Shows on \(detail.date)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Color(hex: "#2563EB"))
                        .cornerRadius(10)
                }

                Spacer()
            }
            .padding(16)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Daily Breakdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#9CA3AF"))
            Spacer()
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
        }
    }
}

// MARK: - Supporting Filter & Drilldown Sheets
struct AnalyticsMovieFilterSheet: View {
    @Binding var selectedMovie: String
    let movies: [String]
    let onSelect: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = trimmed.isEmpty ? movies : movies.filter { $0.lowercased().contains(trimmed) }

        NavigationStack {
            VStack(spacing: 8) {
                TextField("Search movie...", text: $query)
                    .padding(10)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(9)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)

                List {
                    Button("All Movies") {
                        selectedMovie = "ALL"
                        onSelect()
                        dismiss()
                    }
                    .foregroundColor(.white)
                    .listRowBackground(Color(hex: "#161B26"))

                    ForEach(filtered, id: \.self) { m in
                        Button {
                            selectedMovie = m
                            onSelect()
                            dismiss()
                        } label: {
                            HStack {
                                Text(m)
                                    .foregroundColor(.white)
                                Spacer()
                                if selectedMovie == m {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(Color(hex: "#34D399"))
                                }
                            }
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Filter by Movie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

struct AnalyticsCustomRangeSheet: View {
    enum SelectionMode: String, CaseIterable, Identifiable {
        case single = "Single Date"
        case range = "Date Range"
        var id: String { rawValue }
    }

    @Binding var startDate: String
    @Binding var endDate: String
    let availableDates: [String]
    let onApply: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: SelectionMode = .single
    @State private var singlePickerDate: Date = Date()
    @State private var startPickerDate: Date = Date()
    @State private var endPickerDate: Date = Date()

    private static let ymdFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private var dateBounds: ClosedRange<Date> {
        let sorted = availableDates.sorted()
        let minD = sorted.first.flatMap { Self.ymdFormatter.date(from: $0) }
            ?? Calendar.current.date(byAdding: .year, value: -5, to: Date())!
        let maxD = max(sorted.last.flatMap { Self.ymdFormatter.date(from: $0) } ?? Date(), Date())
        return minD <= maxD ? minD...maxD : maxD...minD
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("Selection Mode", selection: $mode) {
                    ForEach(SelectionMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _, newMode in
                    if newMode == .single {
                        let bounds = dateBounds
                        singlePickerDate = min(max(Date(), bounds.lowerBound), bounds.upperBound)
                    }
                }

                VStack(spacing: 12) {
                    if mode == .single {
                        DatePicker(
                            "Select Date",
                            selection: $singlePickerDate,
                            in: dateBounds,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .tint(Color(hex: "#3B82F6"))
                        .foregroundColor(.white)
                    } else {
                        DatePicker(
                            "Start Date",
                            selection: $startPickerDate,
                            in: dateBounds,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .tint(Color(hex: "#3B82F6"))
                        .foregroundColor(.white)

                        Divider().background(Color(hex: "#1F2937"))

                        DatePicker(
                            "End Date",
                            selection: $endPickerDate,
                            in: dateBounds,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .tint(Color(hex: "#3B82F6"))
                        .foregroundColor(.white)
                    }
                }
                .padding(14)
                .background(Color(hex: "#161B26"))
                .cornerRadius(12)

                Button(mode == .single ? "Apply Selected Date" : "Apply Custom Date Range") {
                    if mode == .single {
                        let dStr = Self.ymdFormatter.string(from: singlePickerDate)
                        startDate = dStr
                        endDate = dStr
                    } else {
                        let low = min(startPickerDate, endPickerDate)
                        let high = max(startPickerDate, endPickerDate)
                        startDate = Self.ymdFormatter.string(from: low)
                        endDate = Self.ymdFormatter.string(from: high)
                    }
                    onApply()
                    dismiss()
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Color(hex: "#2563EB"))
                .cornerRadius(10)

                Spacer()
            }
            .padding(16)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Select Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                let bounds = dateBounds
                let todayClamped = min(max(Date(), bounds.lowerBound), bounds.upperBound)
                singlePickerDate = todayClamped

                let parsedStart = Self.ymdFormatter.date(from: startDate) ?? bounds.lowerBound
                let parsedEnd = Self.ymdFormatter.date(from: endDate) ?? todayClamped
                startPickerDate = min(max(parsedStart, bounds.lowerBound), bounds.upperBound)
                endPickerDate = min(max(parsedEnd, bounds.lowerBound), bounds.upperBound)
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct AnalyticsDrilldownSheet: View {
    let title: String
    let shows: [ShowRecord]
    let isLoading: Bool
    let onSelectShow: (ShowRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sortOption: DrilldownSortOption = .grossDesc

    private var sortedShows: [ShowRecord] {
        shows.sorted { a, b in
            switch sortOption {
            case .grossDesc:
                return a.gross_npr > b.gross_npr
            case .occDesc:
                return a.occupancy_pct > b.occupancy_pct
            case .soldDesc:
                return a.sold > b.sold
            case .timeAsc:
                if a.date != b.date { return a.date < b.date }
                return a.show_time < b.show_time
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Loading shows...")
                        .tint(Color(hex: "#60A5FA"))
                } else if shows.isEmpty {
                    Text("No shows found for this selection.")
                        .foregroundColor(Color(hex: "#9CA3AF"))
                } else {
                    VStack(spacing: 0) {
                        Picker("Sort Shows", selection: $sortOption) {
                            ForEach(DrilldownSortOption.allCases) { opt in
                                Text(opt.rawValue).tag(opt)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(hex: "#131926"))

                        List(sortedShows) { show in
                            Button {
                                onSelectShow(show)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(show.movie)
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("NPR \(QFXHelpers.fmtNp(show.gross_npr))")
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundColor(Color(hex: "#34D399"))
                                    }

                                    Text("\(show.date) • \(show.show_time) • \(show.cinema) (\(show.hall))")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#9CA3AF"))

                                    Text("Sold: \(show.sold)/\(show.capacity) (\(String(format: "%.1f", show.occupancy_pct))%) • BO: \(show.boxoffice_sold) • ONL: \(show.online_sold)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                }
                                .padding(.vertical, 3)
                            }
                            .listRowBackground(Color(hex: "#161B26"))
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}