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
    @State private var shareImageURL: URL? = nil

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

                    DailySalesChartSection(
                        mode: $salesChartMode,
                        points: salesSeriesPoints,
                        isLoading: isLoadingChart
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

// MARK: - Daily Sales Bar Chart (Total Sales | By Movie | By Cinema)
struct DailySalesChartSection: View {
    @Binding var mode: DailySalesSeriesMode
    let points: [DailySalesSeriesPoint]
    let isLoading: Bool

    private var distinctDates: [String] {
        Array(Set(points.map(\.date))).sorted()
    }

    private var spansMultipleYears: Bool {
        let years = Set(distinctDates.compactMap { d -> String? in
            guard d.count >= 4 else { return nil }
            return String(d.prefix(4))
        })
        return years.count > 1
    }

    private var labelStride: Int {
        let count = distinctDates.count
        switch count {
        case 0...8: return 1
        case 9...16: return 2
        case 17...32: return 4
        case 33...75: return 7
        default: return max(10, count / 10)
        }
    }

    private var visibleAxisLabels: Set<String> {
        let dates = distinctDates
        guard !dates.isEmpty else { return [] }
        let step = labelStride
        var result = Set<String>()
        var idx = 0
        while idx < dates.count {
            result.insert(formatDateLabel(dates[idx]))
            idx += step
        }
        if let last = dates.last {
            result.insert(formatDateLabel(last))
        }
        return result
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
                let minBarSpacing: CGFloat = {
                    switch dates.count {
                    case 0...7: return 54
                    case 8...14: return 42
                    case 15...31: return 34
                    default: return 28
                    }
                }()
                let availableW = max(260, UIScreen.main.bounds.width - 56)
                let chartWidth = max(CGFloat(dates.count) * minBarSpacing + 24, availableW)
                let shownLabels = visibleAxisLabels

                ScrollView(.horizontal, showsIndicators: true) {
                    Chart(points) { pt in
                        BarMark(
                            x: .value("Date", formatDateLabel(pt.date)),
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
                            if let lbl = val.as(String.self), shownLabels.contains(lbl) {
                                AxisTick(stroke: StrokeStyle(lineWidth: 1))
                                    .foregroundStyle(Color(hex: "#4B5563"))
                                AxisValueLabel {
                                    Text(lbl)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                        }
                    }
                    .frame(width: chartWidth, height: 220)
                    .padding(.horizontal, 8)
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

    private func formatDateLabel(_ ymd: String) -> String {
        guard ymd.count >= 10 else { return ymd }
        let mmdd = String(ymd.suffix(5))
        if spansMultipleYears {
            let yy = String(ymd.dropFirst(2).prefix(2))
            return "\(mmdd)/\(yy)"
        }
        return mmdd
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