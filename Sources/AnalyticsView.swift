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
    @State private var heatmapSelectedDate: String = ""
    @State private var isTopCinemasExpanded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            filterHeaderBar
            tabStripBar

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
                        topCinemas: vm.topCinemas,
                        slotBreakdown: vm.slotBreakdown,
                        onTapMovie: { title in
                            vm.openDrilldown(title: "🎬 \(title)", movie: title)
                        },
                        onTapCinema: { name in
                            vm.openDrilldown(title: "🏢 \(name)", cinema: name)
                        }
                    )

                    ExpandableTopCinemasSection(
                        cinemas: vm.topCinemas,
                        totalGross: vm.kpi.grossNPR,
                        isExpanded: $isTopCinemasExpanded,
                        onSelectCinema: { name in
                            vm.openDrilldown(title: "🏢 \(name)", cinema: name)
                        }
                    )

                    DailySalesChartSection(
                        mode: $salesChartMode,
                        points: salesSeriesPoints,
                        isLoading: isLoadingChart,
                        onSelectDay: { item in
                            heatmapSelectedDate = item.date
                            selectedDayDetail = item
                        }
                    )

                    DailyMovieCinemaHeatmapSection(
                        shows: vm.filteredShows,
                        selectedDate: $heatmapSelectedDate,
                        onInspectCell: { dateStr, movie, cinema in
                            vm.openDrilldown(
                                title: "🔥 \(movie) • \(cinema) (\(dateStr))",
                                movie: movie,
                                cinema: cinema,
                                date: dateStr
                            )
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
                AnalyticsMoviesLeaderboard(
                    entries: vm.topMovies.map { toStatEntry($0) },
                    totalGross: vm.kpi.grossNPR,
                    sortMetric: vm.sortMetric,
                    onSelectMovie: { movieTitle in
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
        let latestDate = pts.map(\.date).max() ?? ""
        if heatmapSelectedDate.isEmpty || !pts.contains(where: { $0.date == heatmapSelectedDate }) {
            heatmapSelectedDate = latestDate
        }
    }

    private func exportExecutiveShareCard() {
        let titleRange: String = {
            if vm.useCustomRange { return "\(vm.customStartDate) → \(vm.customEndDate)" }
            if let fy = vm.selectedFiscalYear { return fy.label }
            return vm.datePreset.rawValue
        }()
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

    private var filterHeaderBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AnalyticsRangePreset.allCases) { preset in
                        let isActive = !vm.useCustomRange && vm.selectedFiscalYear == nil && vm.datePreset == preset
                        Button {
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
                        let isFYActive = !vm.useCustomRange && vm.selectedFiscalYear != nil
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

                    Button {
                        vm.selectedFiscalYear = nil
                        showCustomRangeSheet = true
                    } label: {
                        Text(vm.useCustomRange ? "Custom ✓" : "Custom")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(vm.useCustomRange ? .white : Color(hex: "#9CA3AF"))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(vm.useCustomRange ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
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
                            Button(m.rawValue) {
                                vm.sortMetric = m
                                vm.triggerReload()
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

// MARK: - Expandable Top Cinemas Card
struct ExpandableTopCinemasSection: View {
    let cinemas: [SQLRankedGroupRow]
    let totalGross: Double
    @Binding var isExpanded: Bool
    let onSelectCinema: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("🏢 All Top Cinemas (\(cinemas.count))")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Text(isExpanded ? "Collapse" : "Show All")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(hex: "#60A5FA"))
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(hex: "#60A5FA"))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                if cinemas.isEmpty {
                    Text("No cinema records for this filter.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(cinemas.enumerated()), id: \.element.id) { idx, cin in
                            let share = totalGross > 0 ? (cin.gross / totalGross) * 100.0 : 0.0
                            Button {
                                onSelectCinema(cin.key)
                            } label: {
                                HStack(alignment: .center, spacing: 8) {
                                    Text("#\(idx + 1)")
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(hex: "#60A5FA"))
                                        .frame(width: 28, alignment: .leading)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cin.key)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text("\(cin.shows) shows • \(QFXHelpers.fmtNp(cin.sold)) tix • Occ \(String(format: "%.1f", cin.occ))% (\(String(format: "%.1f", share))%)")
                                            .font(.system(size: 10.5))
                                            .foregroundColor(Color(hex: "#9CA3AF"))
                                    }

                                    Spacer()

                                    Text("NPR \(QFXHelpers.fmtNp(cin.gross))")
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(hex: "#34D399"))
                                }
                                .padding(9)
                                .background(Color(hex: "#161B26"))
                                .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
            return a.gross > b.gross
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

// MARK: - Daily Sales Bar Chart (Daily Bars Descending, <10d Individual Days vs >=10d Week Brackets)
private struct WeekBracketGroup: Identifiable, Equatable {
    let id: String
    let weekStart: String
    let weekEnd: String
    let datesDesc: [String]
    let label: String
}

struct DailySalesChartSection: View {
    @Binding var mode: DailySalesSeriesMode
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

    private var orderedDatesDesc: [String] {
        Array(Set(points.map(\.date))).sorted(by: >)
    }

    /// True when the date span is strictly less than 10 days
    private var isShortDateRange: Bool {
        let dates = orderedDatesDesc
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
        for d in orderedDatesDesc {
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
                datesDesc: entry.dates.sorted(by: >),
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
                let datesDesc = orderedDatesDesc
                let shortRange = isShortDateRange
                let groups = weekBracketGroups
                let orderedSeries = seriesNames
                let availableW = max(260, UIScreen.main.bounds.width - 56)

                // Dynamic column width so date labels never collide with neighbors or edges
                let colWidth: CGFloat = {
                    if shortRange {
                        let minNeeded = CGFloat(datesDesc.count) * 58 + 72
                        return max(54, minNeeded / CGFloat(max(1, datesDesc.count)))
                    } else {
                        return mode == .total ? 32 : 36
                    }
                }()
                let chartWidth = max(CGFloat(datesDesc.count) * colWidth + 96, availableW)
                let bottomAreaHeight: CGFloat = shortRange ? 22 : 26

                // When showing individual days, step tick stride if many days are dense
                let dayTickStride = max(1, Int(ceil(54.0 / colWidth)))
                let dayTicks = datesDesc.enumerated().compactMap { idx, d in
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
                    .chartXScale(domain: datesDesc)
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
                                    let halfStep: CGFloat = datesDesc.count > 1
                                        ? abs((proxy.position(forX: datesDesc[1]) ?? 0) - (proxy.position(forX: datesDesc[0]) ?? 0)) * 0.45
                                        : 16

                                    ForEach(groups) { grp in
                                        if let firstD = grp.datesDesc.first,
                                           let lastD = grp.datesDesc.last,
                                           let xA = proxy.position(forX: firstD),
                                           let xB = proxy.position(forX: lastD) {
                                            let leftX = frame.origin.x + min(xA, xB) - halfStep
                                            let rightX = frame.origin.x + max(xA, xB) + halfStep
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
                         ? "Latest date first • Individual days (<10d span) • Tap any bar"
                         : "Latest date first • |———(Date)———| Sun–Sat week span • Tap any bar")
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

// MARK: - Daily Movie × Cinema Heatmap (with City Summary)
private struct HeatmapCellStats: Identifiable {
    let id: String
    let movie: String
    let cinema: String
    let cities: String
    let gross: Double
    let sold: Int
    let cap: Int
    let shows: Int

    var occ: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }
}

struct DailyMovieCinemaHeatmapSection: View {
    let shows: [ShowRecord]
    @Binding var selectedDate: String
    let onInspectCell: (String, String, String) -> Void

    @State private var selectedCell: HeatmapCellStats? = nil

    private var availableDatesDesc: [String] {
        Array(Set(shows.map(\.date))).sorted(by: >)
    }

    private var activeDate: String {
        if !selectedDate.isEmpty && availableDatesDesc.contains(selectedDate) {
            return selectedDate
        }
        return availableDatesDesc.first ?? ""
    }

    private var dayShows: [ShowRecord] {
        guard !activeDate.isEmpty else { return [] }
        return shows.filter { $0.date == activeDate }
    }

    private var moviesRanked: [String] {
        var totals: [String: Double] = [:]
        for s in dayShows { totals[s.movie, default: 0] += s.gross_npr }
        return totals.sorted { $0.value > $1.value }.prefix(8).map(\.key)
    }

    private var cinemasRanked: [String] {
        var totals: [String: Double] = [:]
        for s in dayShows { totals[s.cinema, default: 0] += s.gross_npr }
        return totals.sorted { $0.value > $1.value }.prefix(6).map(\.key)
    }

    private var cellMap: [String: HeatmapCellStats] {
        var buckets: [String: (movie: String, cinema: String, cities: Set<String>, gross: Double, sold: Int, cap: Int, shows: Int)] = [:]
        for s in dayShows {
            let key = "\(s.movie)|\(s.cinema)"
            var cur = buckets[key] ?? (s.movie, s.cinema, [], 0, 0, 0, 0)
            if !s.city.isEmpty { cur.cities.insert(s.city) }
            cur.gross += s.gross_npr
            cur.sold += s.sold
            cur.cap += s.capacity
            cur.shows += 1
            buckets[key] = cur
        }

        var result: [String: HeatmapCellStats] = [:]
        for (k, v) in buckets {
            let cityStr = v.cities.sorted().joined(separator: ", ")
            result[k] = HeatmapCellStats(
                id: k,
                movie: v.movie,
                cinema: v.cinema,
                cities: cityStr.isEmpty ? "—" : cityStr,
                gross: v.gross,
                sold: v.sold,
                cap: v.cap,
                shows: v.shows
            )
        }
        return result
    }

    private var maxGrossInGrid: Double {
        cellMap.values.map(\.gross).max() ?? 1.0
    }

    private func heatColor(for gross: Double) -> Color {
        guard gross > 0, maxGrossInGrid > 0 else { return Color(hex: "#182030") }
        let ratio = min(1.0, gross / maxGrossInGrid)
        if ratio < 0.2 { return Color(hex: "#064E3B") }
        if ratio < 0.45 { return Color(hex: "#047857") }
        if ratio < 0.75 { return Color(hex: "#1D4ED8") }
        return Color(hex: "#2563EB")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("🔥 Daily Heatmap (Movie × Cinema)")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                if !availableDatesDesc.isEmpty {
                    Menu {
                        ForEach(availableDatesDesc, id: \.self) { d in
                            Button {
                                selectedDate = d
                                selectedCell = nil
                            } label: {
                                HStack {
                                    Text(d)
                                    if d == activeDate {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(activeDate)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(7)
                    }
                }
            }

            let movies = moviesRanked
            let cinemas = cinemasRanked

            if activeDate.isEmpty || movies.isEmpty || cinemas.isEmpty {
                Text("No show records available to build the daily heatmap.")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 5) {
                        // Column Header: Cinemas
                        HStack(spacing: 5) {
                            Text("Movie \\ Cinema")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                                .frame(width: 118, alignment: .leading)

                            ForEach(cinemas, id: \.self) { cin in
                                Text(cin)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundColor(Color(hex: "#D1D5DB"))
                                    .lineLimit(1)
                                    .frame(width: 78)
                            }
                        }

                        // Rows: Top Movies
                        ForEach(movies, id: \.self) { mov in
                            HStack(spacing: 5) {
                                Text(mov)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .frame(width: 118, alignment: .leading)

                                ForEach(cinemas, id: \.self) { cin in
                                    let stats = cellMap["\(mov)|\(cin)"]
                                    let grossVal = stats?.gross ?? 0
                                    let isSelected = selectedCell?.id == "\(mov)|\(cin)"

                                    Button {
                                        if let st = stats {
                                            selectedCell = st
                                        } else {
                                            selectedCell = HeatmapCellStats(
                                                id: "\(mov)|\(cin)",
                                                movie: mov,
                                                cinema: cin,
                                                cities: "—",
                                                gross: 0,
                                                sold: 0,
                                                cap: 0,
                                                shows: 0
                                            )
                                        }
                                    } label: {
                                        VStack(spacing: 1) {
                                            Text(grossVal > 0 ? shortNPR(grossVal) : "—")
                                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                                .foregroundColor(grossVal > 0 ? .white : Color(hex: "#6B7280"))
                                            if let st = stats, st.sold > 0 {
                                                Text("\(st.sold)t • \(String(format: "%.0f", st.occ))%")
                                                    .font(.system(size: 8.5, design: .monospaced))
                                                    .foregroundColor(Color(hex: "#E5E7EB"))
                                            }
                                        }
                                        .frame(width: 78, height: 38)
                                        .background(heatColor(for: grossVal))
                                        .cornerRadius(6)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 1.5)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let cell = selectedCell {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(cell.movie) • \(cell.cinema)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer()
                            Text("NPR \(QFXHelpers.fmtNp(cell.gross))")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#34D399"))
                        }

                        Text("City: \(cell.cities) • \(cell.shows) shows • \(QFXHelpers.fmtNp(cell.sold))/\(QFXHelpers.fmtNp(cell.cap)) tix (\(String(format: "%.1f", cell.occ))% occ)")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))

                        if cell.shows > 0 {
                            Button {
                                onInspectCell(activeDate, cell.movie, cell.cinema)
                            } label: {
                                Text("View \(cell.shows) Shows on \(activeDate)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color(hex: "#2563EB"))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(8)
                } else {
                    Text("Tap any heatmap tile to inspect gross, tickets, occupancy, and city.")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func shortNPR(_ val: Double) -> String {
        if val >= 10_000_000 { return String(format: "%.1fCr", val / 10_000_000) }
        if val >= 100_000 { return String(format: "%.1fL", val / 100_000) }
        if val >= 1_000 { return String(format: "%.0fK", val / 1_000) }
        return "\(Int(val))"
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
                VStack(alignment: .leading, spacing: 6) {
                    Text("Date: \(detail.date)  •  Week: \(detail.weekStart) → \(detail.weekEnd)")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#93C5FD"))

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
    @Binding var startDate: String
    @Binding var endDate: String
    let availableDates: [String]
    let onApply: () -> Void

    @Environment(\.dismiss) private var dismiss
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
        let minD = sorted.first.flatMap { Self.ymdFormatter.date(from: $0) } ?? Calendar.current.date(byAdding: .year, value: -5, to: Date())!
        let maxD = sorted.last.flatMap { Self.ymdFormatter.date(from: $0) } ?? Date()
        return minD <= maxD ? minD...maxD : maxD...minD
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(spacing: 12) {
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
                .padding(14)
                .background(Color(hex: "#161B26"))
                .cornerRadius(12)

                Button("Apply Custom Date Range") {
                    let low = min(startPickerDate, endPickerDate)
                    let high = max(startPickerDate, endPickerDate)
                    startDate = Self.ymdFormatter.string(from: low)
                    endDate = Self.ymdFormatter.string(from: high)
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
            .navigationTitle("Custom Date Range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                let bounds = dateBounds
                let parsedStart = Self.ymdFormatter.date(from: startDate) ?? bounds.lowerBound
                let parsedEnd = Self.ymdFormatter.date(from: endDate) ?? bounds.upperBound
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
                    List(shows) { show in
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
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}