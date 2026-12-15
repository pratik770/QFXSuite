import SwiftUI
import Charts

struct AnalyticsView: View {
    let onSelectShow: (ShowRecord) -> Void

    @StateObject private var vm = AnalyticsViewModel()
    @State private var showMoviePicker = false
    @State private var showCustomRangeSheet = false
    @State private var salesChartMode: DailySalesSeriesMode = .total
    @State private var salesSeriesPoints: [DailySalesSeriesPoint] = []
    @State private var isLoadingChart = false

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
                ScrollView {
                    VStack(spacing: 12) {
                        switch vm.selectedTab {
                        case .overview:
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

                            DailySalesChartSection(
                                mode: $salesChartMode,
                                points: salesSeriesPoints,
                                isLoading: isLoadingChart
                            )

                        case .calendar:
                            CalendarPanelView(
                                dailySummaries: vm.dailySummaries,
                                onSelectDate: { dateStr in
                                    vm.openDrilldown(title: "📅 Shows on \(dateStr)", date: dateStr)
                                }
                            )

                        case .movies:
                            RankedEntityListSection(
                                title: "Movies Leaderboard",
                                icon: "🎬",
                                entries: vm.topMovies.map { toStatEntry($0) },
                                sortMetric: vm.sortMetric,
                                onSelectEntry: { entry in
                                    vm.openDrilldown(title: "🎬 \(entry.name)", movie: entry.name)
                                }
                            )

                        case .cinemas:
                            RankedEntityListSection(
                                title: "Cinemas Leaderboard",
                                icon: "🏢",
                                entries: vm.topCinemas.map { toStatEntry($0) },
                                sortMetric: vm.sortMetric,
                                onSelectEntry: { entry in
                                    vm.openDrilldown(title: "🏢 \(entry.name)", cinema: entry.name)
                                }
                            )

                        case .cities:
                            RankedEntityListSection(
                                title: "Cities Breakdown",
                                icon: "🌆",
                                entries: vm.topCities.map { toStatEntry($0) },
                                sortMetric: vm.sortMetric,
                                onSelectEntry: { entry in
                                    vm.openDrilldown(title: "🌆 \(entry.name)", city: entry.name)
                                }
                            )

                        case .timeSlots:
                            RankedEntityListSection(
                                title: "Showtime Slots Performance",
                                icon: "⏰",
                                entries: vm.slotBreakdown.map { toStatEntry($0) },
                                sortMetric: vm.sortMetric,
                                onSelectEntry: { _ in }
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("Box Office Analytics")
        .navigationBarTitleDisplayMode(.inline)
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
                    vm.datePreset = .customRange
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

    private func toStatEntry(_ row: SQLRankedGroupRow) -> AnalyticsStatEntry {
        AnalyticsStatEntry(
            name: row.key,
            subtitle: "\(row.activeDays)d • \(QFXHelpers.fmtNp(row.shows)) shows",
            shows: row.shows,
            sold: row.sold,
            capacity: row.cap,
            gross: row.gross,
            net: row.net,
            boSold: row.bo,
            onlSold: row.onl,
            boGross: row.boGross,
            onlGross: row.onlGross
        )
    }

    private var filterHeaderBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AnalyticsDatePreset.allCases) { preset in
                        Button {
                            if preset == .customRange {
                                showCustomRangeSheet = true
                            } else {
                                vm.datePreset = preset
                                vm.triggerReload()
                            }
                        } label: {
                            Text(preset.rawValue)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(vm.datePreset == preset ? .white : Color(hex: "#9CA3AF"))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(vm.datePreset == preset ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                                .cornerRadius(7)
                        }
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

// MARK: - Daily Sales Bar Chart (Total Sales | By Movie | By Cinema)
struct DailySalesChartSection: View {
    @Binding var mode: DailySalesSeriesMode
    let points: [DailySalesSeriesPoint]
    let isLoading: Bool

    private var distinctDates: [String] {
        Array(Set(points.map(\.date))).sorted()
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
                let dates = distinctDates
                let chartWidth = max(CGFloat(dates.count) * (mode == .total ? 26 : 30), UIScreen.main.bounds.width - 48)

                ScrollView(.horizontal, showsIndicators: true) {
                    Chart(points) { pt in
                        BarMark(
                            x: .value("Date", shortDateLabel(pt.date)),
                            y: .value("Gross NPR", pt.gross)
                        )
                        .foregroundStyle(by: .value("Series", pt.series))
                        .cornerRadius(3)
                    }
                    .chartLegend(mode == .total ? .hidden : .visible)
                    .chartYAxis {
                        AxisMarks(position: .leading) { val in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                .foregroundStyle(Color(hex: "#1F2937"))
                            AxisValueLabel {
                                if let num = val.as(Double.self) {
                                    Text(compactNPR(num))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks { val in
                            AxisValueLabel {
                                if let lbl = val.as(String.self) {
                                    Text(lbl)
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                            }
                        }
                    }
                    .frame(width: chartWidth, height: 215)
                    .padding(.top, 6)
                }

                if mode != .total {
                    let topList = seriesNames.prefix(6)
                    Text("Showing top \(min(5, topList.count)) \(mode == .byMovie ? "movies" : "cinemas") stacked daily (remaining grouped into Others).")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func shortDateLabel(_ ymd: String) -> String {
        guard ymd.count >= 10 else { return ymd }
        return String(ymd.suffix(5))
    }

    private func compactNPR(_ val: Double) -> String {
        if val >= 10_000_000 { return String(format: "%.1fCr", val / 10_000_000) }
        if val >= 100_000 { return String(format: "%.1fL", val / 100_000) }
        if val >= 1_000 { return String(format: "%.0fK", val / 1_000) }
        return "\(Int(val))"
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

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Start Date (YYYY-MM-DD)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                    TextField("YYYY-MM-DD", text: $startDate)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .padding(10)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("End Date (YYYY-MM-DD)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                    TextField("YYYY-MM-DD", text: $endDate)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .padding(10)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                        .foregroundColor(.white)
                }

                Button("Apply Custom Date Range") {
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
        }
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