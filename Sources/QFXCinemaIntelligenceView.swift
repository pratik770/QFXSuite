import SwiftUI
import Charts

// MARK: - Chart Aggregation Granularity (Subphase 3B)
private enum BIChartGranularity: String, CaseIterable, Identifiable {
    case daily = "Daily"
    case weekly = "Weekly"
    case monthly = "Monthly"
    var id: String { rawValue }
}

private enum BIMovieCompareMode: String, CaseIterable, Identifiable {
    case cumulative = "Cumulative"
    case daily = "Daily"
    case decay = "Decay"
    var id: String { rawValue }
}

private struct BIAggregatedPoint: Identifiable {
    var id: String { label }
    let label: String
    let dateKeys: Set<String>
    let gross: Double
    let net: Double
    let sold: Int
    let capacity: Int
    let shows: Int

    var occupancy: Double {
        capacity > 0 ? (Double(sold) / Double(capacity)) * 100.0 : 0
    }
}

private struct BINormalizedDayPoint: Identifiable {
    var id: String { "\(movie)|\(dayNumber)" }
    let movie: String
    let dayNumber: Int
    let dailyGross: Double
    let cumulativeGross: Double
}

private struct BISlotSummary: Identifiable {
    var id: String { slot }
    let slot: String
    let shows: Int
    let sold: Int
    let capacity: Int
    let gross: Double

    var occupancy: Double { capacity > 0 ? (Double(sold) / Double(capacity)) * 100.0 : 0 }
    var revPerShow: Double { shows > 0 ? gross / Double(shows) : 0 }
}

private struct BIChannelBranchRow: Identifiable {
    var id: String { branch }
    let branch: String
    let boSold: Int
    let onlSold: Int
    let otherSold: Int
    let boGross: Double
    let onlGross: Double
    let totalGross: Double

    var onlPct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(onlSold) / Double(tot)) * 100.0 : 0
    }
    var boPct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(boSold) / Double(tot)) * 100.0 : 0
    }
}

private struct BIChannelMovieRow: Identifiable {
    var id: String { movie }
    let movie: String
    let boSold: Int
    let onlSold: Int
    let totalGross: Double

    var onlPct: Double {
        let tot = boSold + onlSold
        return tot > 0 ? (Double(onlSold) / Double(tot)) * 100.0 : 0
    }
}

private struct BIScreenEfficiencyRow: Identifiable {
    var id: String { "\(branch)|\(hall)" }
    let branch: String
    let hall: String
    let shows: Int
    let sold: Int
    let capacity: Int
    let gross: Double

    var occupancy: Double { capacity > 0 ? (Double(sold) / Double(capacity)) * 100.0 : 0 }
    var revPAS: Double { capacity > 0 ? gross / Double(capacity) : 0 }
    var revPerShow: Double { shows > 0 ? gross / Double(shows) : 0 }
}

private func aggregateDailyPoints(_ daily: [BIDailyPoint], by granularity: BIChartGranularity) -> [BIAggregatedPoint] {
    if granularity == .daily {
        return daily.map {
            BIAggregatedPoint(
                label: $0.date,
                dateKeys: [$0.date],
                gross: $0.gross,
                net: $0.net,
                sold: $0.sold,
                capacity: $0.capacity,
                shows: $0.shows
            )
        }
    }

    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "yyyy-MM-dd"
    let cal = Calendar.current

    var buckets: [String: (keys: Set<String>, gross: Double, net: Double, sold: Int, cap: Int, shows: Int)] = [:]
    for pt in daily {
        let key: String
        if granularity == .monthly {
            key = String(pt.date.prefix(7)) // yyyy-MM
        } else if let d = df.date(from: pt.date) {
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
            key = String(format: "%04d-W%02d", comps.yearForWeekOfYear ?? 0, comps.weekOfYear ?? 0)
        } else {
            key = pt.date
        }
        var cur = buckets[key] ?? ([], 0, 0, 0, 0, 0)
        cur.keys.insert(pt.date)
        cur.gross += pt.gross
        cur.net += pt.net
        cur.sold += pt.sold
        cur.cap += pt.capacity
        cur.shows += pt.shows
        buckets[key] = cur
    }

    return buckets.map { k, v in
        BIAggregatedPoint(
            label: k,
            dateKeys: v.keys,
            gross: v.gross,
            net: v.net,
            sold: v.sold,
            capacity: v.cap,
            shows: v.shows
        )
    }.sorted { $0.label < $1.label }
}

private func computeNormalizedLifecycle(_ shows: [ShowRecord], movies: [String]) -> [BINormalizedDayPoint] {
    let deduped = QFXPricingAudit.deduplicate(shows)
    var out: [BINormalizedDayPoint] = []
    for movie in movies {
        let list = deduped.filter { $0.movie == movie }
        let daily = Dictionary(grouping: list, by: \.date)
            .map { ($0.key, $0.value.reduce(0) { $0 + max(0, $1.gross_npr) }) }
            .sorted { $0.0 < $1.0 }
        var running = 0.0
        for (idx, item) in daily.enumerated() {
            running += item.1
            out.append(BINormalizedDayPoint(
                movie: movie,
                dayNumber: idx + 1,
                dailyGross: item.1,
                cumulativeGross: running
            ))
        }
    }
    return out
}

// MARK: - Main View
struct QFXCinemaIntelligenceView: View {
    @ObservedObject private var storage = QFXStorage.shared
    @ObservedObject private var metaStore = BIMetadataStore.shared

    @State private var filter = BIGlobalFilter()
    @State private var showFilterSheet = false
    @State private var showCustomDates = false

    @State private var snapshot: BISnapshot = .empty
    @State private var isComputing = false
    @State private var exportedCSVURL: URL? = nil

    private var computeKey: String {
        "\(filter.signature)|\(storage.cachedShowsList.count)|\(metaStore.map.count)"
    }

    var body: some View {
        ZStack {
            TabView {
                // 1. OVERVIEW
                BIOverviewTab(
                    filter: $filter,
                    allShowsForFilter: storage.cachedShowsList,
                    metaMap: metaStore.map,
                    kpi: snapshot.kpi,
                    daily: snapshot.daily,
                    movies: snapshot.movies,
                    branches: snapshot.branches,
                    filteredShows: snapshot.shows,
                    onCustomTap: { showCustomDates = true },
                    onOpenFilters: { showFilterSheet = true }
                )
                .tabItem { Label("Overview", systemImage: "chart.xyaxis.line") }

                // 2. BOX OFFICE & COMPARISON (Subphase 3C)
                BIBoxOfficeTab(shows: snapshot.shows, movies: snapshot.movies)
                    .tabItem { Label("Box Office", systemImage: "banknote") }

                // 3. MOVIES & LIFECYCLE (Subphase 3C)
                BIMoviesTab(movies: snapshot.movies, allShows: snapshot.shows)
                    .tabItem { Label("Movies", systemImage: "film") }

                // 4. SHOWTIME INTELLIGENCE (Subphase 3D)
                BIShowtimeTab(shows: snapshot.shows)
                    .tabItem { Label("Showtimes", systemImage: "clock.fill") }

                // 5. MORE (IndraDev Benchmark, Revenue & Seasonality, Channels, Branches, Market Intel, Data Explorer)
                List {
                    NavigationLink {
                        BIIndraDevBenchmarkTab(
                            shows: snapshot.shows,
                            branches: snapshot.branches,
                            kpi: snapshot.kpi
                        )
                        .navigationTitle("IndraDev Benchmark")
                    } label: {
                        Label("IndraDev Benchmark Simulator", systemImage: "slider.horizontal.below.rectangle")
                    }

                    NavigationLink {
                        BIRevenueIntelTab(
                            shows: snapshot.shows,
                            daily: snapshot.daily,
                            movies: snapshot.movies,
                            branches: snapshot.branches,
                            kpi: snapshot.kpi
                        )
                        .navigationTitle("Revenue & Seasonality")
                    } label: {
                        Label("Revenue & Seasonality (RevPAS)", systemImage: "chart.pie.fill")
                    }

                    NavigationLink {
                        BIChannelIntelTab(shows: snapshot.shows, kpi: snapshot.kpi)
                            .navigationTitle("Sales Channels")
                    } label: {
                        Label("Sales Channels (BO vs Online)", systemImage: "arrow.left.arrow.right.circle.fill")
                    }

                    NavigationLink {
                        BIBranchesTab(branches: snapshot.branches)
                            .navigationTitle("Cinema & Branches")
                    } label: {
                        Label("Cinema & Branches", systemImage: "building.2.fill")
                    }
                    
                    NavigationLink {
                        QFXGeoIntelligenceView()
                            .navigationTitle("Geo Map")
                    } label: {
                        Label("Geospatial Map", systemImage: "map.fill")
                    }

                    NavigationLink {
                        BIMarketIntelTab(movies: snapshot.movies)
                            .navigationTitle("Market Intelligence")
                    } label: {
                        Label("Market Intelligence", systemImage: "sparkles.rectangle.stack")
                    }

                    NavigationLink {
                        BIDataExplorerTab(shows: snapshot.shows)
                            .navigationTitle("Data Explorer")
                    } label: {
                        Label("Data Explorer", systemImage: "tablecells")
                    }
                }
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
            }

            if isComputing {
                ProgressView("Calculating...")
                    .padding(14)
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
            }
        }
        .navigationTitle("QFX Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .tint(QFXBITheme.accent)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showFilterSheet = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: filter.activeFilterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        if filter.activeFilterCount > 0 {
                            Text("\(filter.activeFilterCount)")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(.white)
                                .padding(3)
                                .background(QFXBITheme.warning)
                                .clipShape(Circle())
                                .offset(x: 6, y: -5)
                        }
                    }
                }

                if let url = exportedCSVURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                } else {
                    Button {
                        exportCurrentCSV()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(snapshot.shows.isEmpty)
                }
            }
        }
        .task(id: computeKey) {
            await reloadSnapshotAsync()
        }
        .sheet(isPresented: $showFilterSheet) {
            BIGlobalFilterSheet(
                filter: $filter,
                allShows: storage.cachedShowsList,
                metaMap: metaStore.map,
                onCustomDateTap: {
                    showFilterSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showCustomDates = true
                    }
                }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showCustomDates) {
            AnalyticsCustomRangeSheet(
                startDate: $filter.customStart,
                endDate: $filter.customEnd,
                availableDates: Array(storage.availableDates).sorted(),
                onApply: { filter.preset = .custom }
            )
            .presentationDetents([.medium])
        }
    }

    private func reloadSnapshotAsync() async {
        isComputing = true
        exportedCSVURL = nil
        let all = storage.cachedShowsList
        let activeFilter = filter
        let mMap = metaStore.map

        let result = await Task.detached(priority: .userInitiated) {
            QFXBIEngine.computeSnapshot(
                allShows: all,
                filter: activeFilter,
                metadataMap: mMap
            )
        }.value

        if !Task.isCancelled {
            snapshot = result
            exportedCSVURL = QFXBICSVExporter.writeTempCSV(
                for: result.shows,
                label: "\(activeFilter.preset.rawValue)_\(activeFilter.city)"
            )
            isComputing = false
        }
    }

    private func exportCurrentCSV() {
        exportedCSVURL = QFXBICSVExporter.writeTempCSV(
            for: snapshot.shows,
            label: "\(filter.preset.rawValue)_\(filter.city)"
        )
    }
}

// MARK: - Reusable Global Filter Sheet (Subphase 3A UI)
private struct BIGlobalFilterSheet: View {
    @Binding var filter: BIGlobalFilter
    let allShows: [ShowRecord]
    let metaMap: [String: BIMovieMetadata]
    let onCustomDateTap: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var cities: [String] {
        ["ALL"] + Set(allShows.map(\.city).filter { !$0.isEmpty }).sorted()
    }

    private var branches: [String] {
        let pool = filter.city == "ALL" ? allShows : allShows.filter { $0.city == filter.city }
        return ["ALL"] + Set(pool.map(\.cinema).filter { !$0.isEmpty }).sorted()
    }

    private var screens: [String] {
        var pool = allShows
        if filter.city != "ALL" { pool = pool.filter { $0.city == filter.city } }
        if filter.branch != "ALL" { pool = pool.filter { $0.cinema == filter.branch } }
        return ["ALL"] + Set(pool.map(\.hall).filter { !$0.isEmpty }).sorted()
    }

    private var movies: [String] {
        ["ALL"] + Set(allShows.map(\.movie).filter { !$0.isEmpty }).sorted()
    }

    private var languages: [String] {
        ["ALL"] + Set(metaMap.values.map(\.language).filter { !$0.isEmpty && $0 != "Unknown" }).sorted()
    }

    private var genres: [String] {
        ["ALL"] + Set(metaMap.values.map(\.genre).filter { !$0.isEmpty && $0 != "Unknown" }).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Date Range") {
                    Picker("Preset", selection: $filter.preset) {
                        ForEach(BIDatePreset.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)

                    if filter.preset == .nepalFY {
                        let fys = QFXBIEngine.availableNepalFYs(from: allShows)
                        Picker("Nepal Fiscal Year", selection: $filter.selectedNepalFY) {
                            Text("Current FY").tag("CURRENT")
                            ForEach(fys, id: \.self) { fy in
                                Text("FY \(fy)").tag(fy)
                            }
                        }
                    }

                    if filter.preset == .custom {
                        Button("Edit Custom Range (\(filter.customStart) → \(filter.customEnd))") {
                            onCustomDateTap()
                        }
                        .font(.caption.bold())
                    }
                }

                Section("Location & Screen") {
                    Picker("City", selection: $filter.city) {
                        ForEach(cities, id: \.self) { Text($0 == "ALL" ? "All Cities" : $0).tag($0) }
                    }
                    .onChange(of: filter.city) { _, _ in
                        if filter.branch != "ALL" && !branches.contains(filter.branch) {
                            filter.branch = "ALL"
                        }
                        if filter.screen != "ALL" && !screens.contains(filter.screen) {
                            filter.screen = "ALL"
                        }
                    }

                    Picker("Branch", selection: $filter.branch) {
                        ForEach(branches, id: \.self) { Text($0 == "ALL" ? "All Branches" : $0).tag($0) }
                    }
                    .onChange(of: filter.branch) { _, _ in
                        if filter.screen != "ALL" && !screens.contains(filter.screen) {
                            filter.screen = "ALL"
                        }
                    }

                    Picker("Screen", selection: $filter.screen) {
                        ForEach(screens, id: \.self) { Text($0 == "ALL" ? "All Screens" : $0).tag($0) }
                    }
                }

                Section("Content") {
                    Picker("Movie", selection: $filter.movie) {
                        ForEach(movies, id: \.self) { Text($0 == "ALL" ? "All Movies" : $0).tag($0) }
                    }

                    if languages.count > 1 {
                        Picker("Language", selection: $filter.language) {
                            ForEach(languages, id: \.self) { Text($0 == "ALL" ? "All Languages" : $0).tag($0) }
                        }
                    }

                    if genres.count > 1 {
                        Picker("Genre", selection: $filter.genre) {
                            ForEach(genres, id: \.self) { Text($0 == "ALL" ? "All Genres" : $0).tag($0) }
                        }
                    }
                }

                Section("Showtime & Channel") {
                    Picker("Showtime", selection: $filter.showtime) {
                        ForEach(BIShowtimeSlotFilter.allCases) { slot in
                            Text(slot == .all ? "All Slots" : slot.rawValue).tag(slot)
                        }
                    }

                    Picker("Sales Channel", selection: $filter.channel) {
                        ForEach(BISalesChannelFilter.allCases) { ch in
                            Text(ch == .all ? "All Channels" : ch.rawValue).tag(ch)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if filter.activeFilterCount > 0 {
                    Section {
                        Button(role: .destructive) {
                            filter.clearAll(keepDatePreset: true)
                        } label: {
                            Label("Clear All Filters (\(filter.activeFilterCount))", systemImage: "xmark.circle")
                        }
                    }
                }
            }
            .navigationTitle("Global Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .bold()
                }
            }
        }
    }
}

// MARK: - 1. Overview Tab
private struct BIOverviewTab: View {
    @Binding var filter: BIGlobalFilter
    let allShowsForFilter: [ShowRecord]
    let metaMap: [String: BIMovieMetadata]
    let kpi: BIOverviewKPI
    let daily: [BIDailyPoint]
    let movies: [BIMovieMetric]
    let branches: [BIBranchMetric]
    let filteredShows: [ShowRecord]
    let onCustomTap: () -> Void
    let onOpenFilters: () -> Void

    @State private var granularity: BIChartGranularity = .daily
    @State private var showGrossSeries = true
    @State private var showNetSeries = true
    @State private var selectedLabel: String? = nil
    @State private var showFullScreenChart = false
    @State private var drillDownPoint: BIAggregatedPoint? = nil

    private var chartPoints: [BIAggregatedPoint] {
        aggregateDailyPoints(daily, by: granularity)
    }

    private var activePoint: BIAggregatedPoint? {
        guard let lbl = selectedLabel else { return nil }
        return chartPoints.first { $0.label == lbl }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(BIDatePreset.allCases) { p in
                            let active = filter.preset == p
                            if p == .nepalFY {
                                let fys = QFXBIEngine.availableNepalFYs(from: allShowsForFilter)
                                Menu {
                                    ForEach(fys, id: \.self) { fy in
                                        Button {
                                            filter.selectedNepalFY = fy
                                            filter.preset = .nepalFY
                                        } label: {
                                            if active && filter.selectedNepalFY == fy {
                                                Label("FY \(fy)", systemImage: "checkmark")
                                            } else {
                                                Text("FY \(fy)")
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Text(active && filter.selectedNepalFY != "CURRENT" ? "FY \(filter.selectedNepalFY)" : p.rawValue)
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundColor(active ? .white : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(active ? QFXBITheme.accent : QFXBITheme.surface)
                                    .cornerRadius(8)
                                }
                            } else {
                                Button {
                                    if p == .custom { onCustomTap() } else { filter.preset = p }
                                } label: {
                                    Text(p.rawValue)
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundColor(active ? .white : .secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(active ? QFXBITheme.accent : QFXBITheme.surface)
                                        .cornerRadius(8)
                                }
                            }
                        }

                        Button {
                            onOpenFilters()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3")
                                Text(filter.activeFilterCount > 0 ? "Filters (\(filter.activeFilterCount))" : "Filters")
                            }
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(filter.activeFilterCount > 0 ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(filter.activeFilterCount > 0 ? Color.indigo : QFXBITheme.surface)
                            .cornerRadius(8)
                        }

                        if filter.activeFilterCount > 0 {
                            Button("Clear") {
                                filter.clearAll(keepDatePreset: true)
                            }
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(QFXBITheme.warning)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(QFXBITheme.surface)
                            .cornerRadius(8)
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    BIKPICard(title: "Total Gross", value: QFXBITheme.fmtNPR(kpi.totalGross, compact: true), subtitle: "Net: \(QFXBITheme.fmtNPR(kpi.totalNet, compact: true))", accentColor: QFXBITheme.positive)
                    BIKPICard(title: "Tickets Sold", value: QFXBITheme.fmtInt(kpi.totalSold), subtitle: "Cap: \(QFXBITheme.fmtInt(kpi.totalCapacity))", accentColor: QFXBITheme.accent)
                    BIKPICard(title: "Avg Occupancy", value: QFXBITheme.fmtPct(kpi.avgOccupancy), subtitle: "\(kpi.totalShows) shows • \(kpi.moviesTracked) movies")
                    BIKPICard(
                        title: "Avg Ticket (ATP)",
                        value: QFXBITheme.fmtNPR(kpi.avgTicketPrice),
                        subtitle: "RevPAS: \(QFXBITheme.fmtNPR(kpi.revPerAvailableSeat))",
                        badge: kpi.pricePendingShows > 0 ? "\(kpi.pricePendingShows) pending" : nil
                    )
                }

                BISectionCard(title: "BO vs. Online Channel Split", subtitle: "Walk-in Box Office vs Online ticket share") {
                    VStack(spacing: 8) {
                        GeometryReader { geo in
                            let boWidth = geo.size.width * CGFloat(max(0, min(1, kpi.boSharePct / 100.0)))
                            HStack(spacing: 0) {
                                Rectangle().fill(Color.orange).frame(width: boWidth)
                                Rectangle().fill(QFXBITheme.accent)
                            }
                            .cornerRadius(6)
                        }
                        .frame(height: 12)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Box Office: \(QFXBITheme.fmtPct(kpi.boSharePct))")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.orange)
                                Text("\(QFXBITheme.fmtInt(kpi.boSold)) tix")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Online: \(QFXBITheme.fmtPct(kpi.onlSharePct))")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(QFXBITheme.accent)
                                Text("\(QFXBITheme.fmtInt(kpi.onlSold)) tix")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                BISectionCard(title: "Gross & Net Trend", subtitle: "Scrub chart to inspect • Tap 'View Shows' to drill down") {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Picker("Granularity", selection: $granularity) {
                                ForEach(BIChartGranularity.allCases) { g in
                                    Text(g.rawValue).tag(g)
                                }
                            }
                            .pickerStyle(.segmented)
                            .onChange(of: granularity) { _, _ in selectedLabel = nil }

                            Button {
                                showFullScreenChart = true
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .padding(6)
                                    .background(QFXBITheme.surfaceElevated)
                                    .cornerRadius(6)
                            }
                        }

                        HStack(spacing: 8) {
                            Button { showGrossSeries.toggle() } label: {
                                Label("Gross", systemImage: showGrossSeries ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(showGrossSeries ? QFXBITheme.positive : .secondary)
                            }
                            Button { showNetSeries.toggle() } label: {
                                Label("Net", systemImage: showNetSeries ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(showNetSeries ? QFXBITheme.accent : .secondary)
                            }
                            Spacer()
                        }

                        // Chart FIRST so scrubbing never jumps vertically
                        trendChartBody(height: 200)

                        // Detail popup BELOW the chart
                        if let pt = activePoint {
                            VStack(spacing: 6) {
                                HStack {
                                    Text(pt.label).font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                    Spacer()
                                    Text("Gross \(QFXBITheme.fmtNPR(pt.gross, compact: true))")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundColor(QFXBITheme.positive)
                                }
                                HStack {
                                    Text("Net \(QFXBITheme.fmtNPR(pt.net, compact: true)) • \(QFXBITheme.fmtInt(pt.sold)) tix • \(QFXBITheme.fmtPct(pt.occupancy))")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("View Shows") { drillDownPoint = pt }
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundColor(QFXBITheme.accent)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(QFXBITheme.surfaceElevated)
                            .cornerRadius(8)
                        }
                    }
                }

                if let bm = kpi.bestMovie {
                    BISectionCard(title: "Highlights") {
                        VStack(spacing: 6) {
                            HStack { Text("Best Movie").foregroundColor(.secondary); Spacer(); Text("\(bm.name) (\(QFXBITheme.fmtNPR(bm.gross, compact: true)))").bold().lineLimit(1) }
                            if let bd = kpi.bestDay {
                                HStack { Text("Best Day").foregroundColor(.secondary); Spacer(); Text("\(bd.date) (\(QFXBITheme.fmtNPR(bd.gross, compact: true)))").bold() }
                            }
                            if let bb = kpi.bestBranch {
                                HStack { Text("Best Branch").foregroundColor(.secondary); Spacer(); Text("\(bb.name) (\(QFXBITheme.fmtNPR(bb.gross, compact: true)))").bold().lineLimit(1) }
                            }
                        }
                        .font(.system(size: 12))
                    }
                }

                BISectionCard(title: "Weekday vs Weekend (Fri–Sat)") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading) {
                            Text("Weekday").font(.caption).foregroundColor(.secondary)
                            Text(QFXBITheme.fmtNPR(kpi.weekdayGross, compact: true)).font(.subheadline.bold().monospaced())
                            Text("\(kpi.weekdayShows) shows").font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("Weekend (Fri–Sat)").font(.caption).foregroundColor(.secondary)
                            Text(QFXBITheme.fmtNPR(kpi.weekendGross, compact: true)).font(.subheadline.bold().monospaced()).foregroundColor(QFXBITheme.positive)
                            Text("\(kpi.weekendShows) shows").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }

                BISectionCard(title: "Top 10 Movies by Gross") {
                    ForEach(Array(movies.prefix(10).enumerated()), id: \.element.id) { idx, m in
                        HStack {
                            Text("#\(idx + 1)").font(.caption.monospaced().bold()).foregroundColor(QFXBITheme.accent).frame(width: 26, alignment: .leading)
                            Text(m.movie).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Text(QFXBITheme.fmtNPR(m.totalGross, compact: true)).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(QFXBITheme.positive)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
        .sheet(isPresented: $showFullScreenChart) {
            NavigationStack {
                VStack(spacing: 12) {
                    Picker("Granularity", selection: $granularity) {
                        ForEach(BIChartGranularity.allCases) { g in
                            Text(g.rawValue).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)

                    trendChartBody(height: 360).padding()

                    if let pt = activePoint {
                        HStack {
                            Text(pt.label).bold().monospaced()
                            Spacer()
                            Text("Gross \(QFXBITheme.fmtNPR(pt.gross, compact: true))").foregroundColor(QFXBITheme.positive).bold()
                            Button("View Shows") { drillDownPoint = pt }
                                .font(.caption.bold())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(QFXBITheme.surfaceElevated)
                        .cornerRadius(8)
                        .padding(.horizontal)
                    }

                    Spacer()
                }
                .navigationTitle("Trend Explorer")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showFullScreenChart = false }.bold()
                    }
                }
            }
        }
        .sheet(item: $drillDownPoint) { pt in
            let subset = filteredShows.filter { pt.dateKeys.contains($0.date) }
                .sorted { $0.gross_npr > $1.gross_npr }
            NavigationStack {
                List(subset.prefix(150)) { s in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(s.movie).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                            Spacer()
                            Text(QFXBITheme.fmtNPR(s.gross_npr)).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(QFXBITheme.positive)
                        }
                        Text("\(s.date) • \(s.show_time) • \(s.cinema) (\(s.hall))")
                            .font(.caption).foregroundColor(.secondary)
                        Text("Sold \(s.sold)/\(s.capacity) (\(QFXBITheme.fmtPct(s.occupancy_pct))) • BO \(s.boxoffice_sold) • ONL \(s.online_sold)")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                }
                .navigationTitle("\(pt.label) (\(subset.count) shows)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Close") { drillDownPoint = nil }.bold()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func trendChartBody(height: CGFloat) -> some View {
        Chart(chartPoints) { pt in
            if showGrossSeries {
                LineMark(x: .value("Period", pt.label), y: .value("Gross", pt.gross))
                    .foregroundStyle(QFXBITheme.positive)
            }
            if showNetSeries {
                LineMark(x: .value("Period", pt.label), y: .value("Net", pt.net))
                    .foregroundStyle(QFXBITheme.accent)
            }
            if let selected = selectedLabel, selected == pt.label {
                RuleMark(x: .value("Selected", selected))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                if showGrossSeries {
                    PointMark(x: .value("Period", pt.label), y: .value("Gross", pt.gross))
                        .foregroundStyle(QFXBITheme.positive)
                        .symbolSize(60)
                }
            }
        }
        .frame(height: height)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color.white.opacity(0.12))
                AxisValueLabel {
                    if let val = value.as(Double.self) {
                        Text(formatAxisNPR(val))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
        }
        .chartXSelection(value: $selectedLabel)
    }

    private func formatAxisNPR(_ value: Double) -> String {
        if value <= 0 { return "0" }
        if value >= 10_000_000 { // Crore (1 Cr = 1e7)
            let cr = value / 10_000_000
            return cr.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0fCr", cr)
                : String(format: "%.1fCr", cr)
        }
        if value >= 100_000 { // Lakh (1 L = 1e5)
            let l = value / 100_000
            return l.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0fL", l)
                : String(format: "%.1fL", l)
        }
        if value >= 1_000 {
            return String(format: "%.0fK", value / 1_000)
        }
        return String(format: "%.0f", value)
    }
}

// MARK: - 2. Box Office & 10-Movie Comparison (Subphase 3C)
private struct BIBoxOfficeTab: View {
    let shows: [ShowRecord]
    let movies: [BIMovieMetric]
    @State private var selectedCompare: Set<String> = []
    @State private var mode: BIMovieCompareMode = .cumulative

    var body: some View {
        let compareList = selectedCompare.isEmpty ? Array(movies.prefix(3).map(\.movie)) : Array(selectedCompare)
        let compareMetrics = movies.filter { compareList.contains($0.movie) }
        let normPoints = computeNormalizedLifecycle(shows, movies: compareList)

        ScrollView {
            VStack(spacing: 12) {
                Picker("Mode", selection: $mode) {
                    ForEach(BIMovieCompareMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                if mode == .cumulative {
                    BISectionCard(title: "Normalized Cumulative Curve (Day 1, Day 2…)", subtitle: "Aligned by each movie's first recorded day") {
                        Chart(normPoints) { pt in
                            LineMark(x: .value("Day", pt.dayNumber), y: .value("Cumulative", pt.cumulativeGross))
                                .foregroundStyle(by: .value("Movie", pt.movie))
                        }
                        .frame(height: 220)
                    }
                } else if mode == .daily {
                    BISectionCard(title: "Normalized Daily Collection (Day 1, Day 2…)", subtitle: "Compares day-by-day velocity since release") {
                        Chart(normPoints) { pt in
                            LineMark(x: .value("Day", pt.dayNumber), y: .value("Daily", pt.dailyGross))
                                .foregroundStyle(by: .value("Movie", pt.movie))
                        }
                        .frame(height: 220)
                    }
                } else {
                    BISectionCard(title: "Weekly Revenue Decay", subtitle: "Week 1 → Week 2 → Week 3 → Remaining") {
                        VStack(spacing: 10) {
                            ForEach(compareMetrics) { m in
                                let maxW = max(1, m.week1Gross)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(m.movie).font(.system(size: 12, weight: .bold)).lineLimit(1)
                                        Spacer()
                                        Text("WoW \(QFXBITheme.fmtPct(m.wowRetentionPct))")
                                            .font(.caption2.monospaced().bold())
                                            .foregroundColor(m.wowRetentionPct >= 50 ? QFXBITheme.positive : QFXBITheme.warning)
                                    }
                                    HStack(spacing: 4) {
                                        decayBar(label: "W1", val: m.week1Gross, maxVal: maxW, color: QFXBITheme.positive)
                                        decayBar(label: "W2", val: m.week2Gross, maxVal: maxW, color: QFXBITheme.accent)
                                        decayBar(label: "W3", val: m.week3Gross, maxVal: maxW, color: .orange)
                                        decayBar(label: "Rem", val: m.remainingGross, maxVal: maxW, color: .purple)
                                    }
                                }
                            }
                        }
                    }
                }

                BISectionCard(title: "Select Movies to Compare (\(compareList.count)/10)") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(movies.prefix(20)) { m in
                                let isOn = compareList.contains(m.movie)
                                Button {
                                    if isOn {
                                        selectedCompare.remove(m.movie)
                                    } else if selectedCompare.count < 10 {
                                        selectedCompare.insert(m.movie)
                                    }
                                } label: {
                                    Text(m.movie)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(isOn ? QFXBITheme.accent : QFXBITheme.surfaceElevated)
                                        .foregroundColor(isOn ? .white : .primary)
                                        .cornerRadius(7)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }

                BISectionCard(title: "Comparison Matrix", subtitle: "Scroll horizontally for all metrics") {
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 12) {
                                Text("Movie").frame(width: 120, alignment: .leading).bold()
                                Text("Op. Day").frame(width: 68, alignment: .trailing).bold()
                                Text("Op. Wknd").frame(width: 68, alignment: .trailing).bold()
                                Text("Week 1").frame(width: 68, alignment: .trailing).bold()
                                Text("Total Gross").frame(width: 74, alignment: .trailing).bold()
                                Text("Net").frame(width: 70, alignment: .trailing).bold()
                                Text("Sold").frame(width: 56, alignment: .trailing).bold()
                                Text("Occ%").frame(width: 48, alignment: .trailing).bold()
                                Text("ATP").frame(width: 56, alignment: .trailing).bold()
                                Text("Shows").frame(width: 46, alignment: .trailing).bold()
                                Text("Rev/Sh").frame(width: 66, alignment: .trailing).bold()
                                Text("WoW%").frame(width: 50, alignment: .trailing).bold()
                            }
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.secondary)

                            Divider()

                            ForEach(compareMetrics) { m in
                                let revShow = m.totalShows > 0 ? m.totalGross / Double(m.totalShows) : 0
                                HStack(spacing: 12) {
                                    Text(m.movie).frame(width: 120, alignment: .leading).lineLimit(1).bold()
                                    Text(QFXBITheme.fmtNPR(m.openingDayGross, compact: true)).frame(width: 68, alignment: .trailing)
                                    Text(QFXBITheme.fmtNPR(m.openingWeekendGross, compact: true)).frame(width: 68, alignment: .trailing)
                                    Text(QFXBITheme.fmtNPR(m.week1Gross, compact: true)).frame(width: 68, alignment: .trailing)
                                    Text(QFXBITheme.fmtNPR(m.totalGross, compact: true)).frame(width: 74, alignment: .trailing).foregroundColor(QFXBITheme.positive).bold()
                                    Text(QFXBITheme.fmtNPR(m.totalNet, compact: true)).frame(width: 70, alignment: .trailing)
                                    Text(QFXBITheme.fmtInt(m.totalSold)).frame(width: 56, alignment: .trailing)
                                    Text(QFXBITheme.fmtPct(m.occupancy)).frame(width: 48, alignment: .trailing)
                                    Text(QFXBITheme.fmtNPR(m.atp)).frame(width: 56, alignment: .trailing)
                                    Text("\(m.totalShows)").frame(width: 46, alignment: .trailing)
                                    Text(QFXBITheme.fmtNPR(revShow, compact: true)).frame(width: 66, alignment: .trailing)
                                    Text(QFXBITheme.fmtPct(m.wowRetentionPct)).frame(width: 50, alignment: .trailing)
                                }
                                .font(.system(size: 11, design: .monospaced))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }

    @ViewBuilder
    private func decayBar(label: String, val: Double, maxVal: Double, color: Color) -> some View {
        let ratio = max(0, min(1, val / maxVal))
        VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(QFXBITheme.surfaceElevated).frame(height: 28)
                RoundedRectangle(cornerRadius: 3).fill(color).frame(height: max(2, 28 * ratio))
            }
            Text(label).font(.system(size: 8.5, weight: .bold)).foregroundColor(.secondary)
            Text(QFXBITheme.fmtNPR(val, compact: true)).font(.system(size: 8, design: .monospaced))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 3. Movies & Lifecycle Profiles (Subphase 3C)
private struct BIMoviesTab: View {
    let movies: [BIMovieMetric]
    let allShows: [ShowRecord]
    @State private var search = ""
    @State private var longevityFilter: String = "All"

    private let classes = ["All", "Long-Runner", "Steady Performer", "Front-Loaded"]

    var body: some View {
        let byClass = longevityFilter == "All" ? movies : movies.filter { $0.classification == longevityFilter }
        let filtered = search.isEmpty ? byClass : byClass.filter { $0.movie.localizedCaseInsensitiveContains(search) }

        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(classes, id: \.self) { cls in
                        let active = longevityFilter == cls
                        Button(cls) { longevityFilter = cls }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(active ? .white : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? QFXBITheme.accent : QFXBITheme.surface)
                            .cornerRadius(7)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }

            List(filtered) { m in
                NavigationLink {
                    BIMovieProfileView(metric: m, shows: allShows.filter { $0.movie == m.movie })
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(m.movie).font(.system(size: 14, weight: .bold)).lineLimit(1)
                            Spacer()
                            Text(QFXBITheme.fmtNPR(m.totalGross, compact: true)).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundColor(QFXBITheme.positive)
                        }
                        Text("\(m.activeDays)d • Occ \(QFXBITheme.fmtPct(m.occupancy)) • ATP \(QFXBITheme.fmtNPR(m.atp)) • ONL \(Int(m.onlSharePct.rounded()))% • \(m.classification)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: "Search movies")
        }
    }
}

private struct BIMovieProfileView: View {
    let metric: BIMovieMetric
    let shows: [ShowRecord]
    @ObservedObject private var metaStore = BIMetadataStore.shared

    var body: some View {
        let daily = QFXBIEngine.computeDailySeries(shows)
        let meta = metaStore.metadata(for: metric.movie)

        ScrollView {
            VStack(spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    BIKPICard(title: "Total Gross", value: QFXBITheme.fmtNPR(metric.totalGross, compact: true), subtitle: "Net: \(QFXBITheme.fmtNPR(metric.totalNet, compact: true))", accentColor: QFXBITheme.positive)
                    BIKPICard(title: "Opening Day", value: QFXBITheme.fmtNPR(metric.openingDayGross, compact: true), subtitle: "Weekend: \(QFXBITheme.fmtNPR(metric.openingWeekendGross, compact: true))")
                    BIKPICard(title: "Longevity Score", value: String(format: "%.0f / 100", metric.longevityScore), subtitle: "\(metric.classification) • WoW \(QFXBITheme.fmtPct(metric.wowRetentionPct))")
                    BIKPICard(title: "Best Showtime", value: metric.bestShowtime, subtitle: "Best day: \(metric.bestDay)")
                }

                BISectionCard(title: "Theatrical Lifecycle") {
                    VStack(spacing: 6) {
                        HStack { Text("Week 1"); Spacer(); Text(QFXBITheme.fmtNPR(metric.week1Gross)).bold().monospaced() }
                        HStack { Text("Week 2"); Spacer(); Text(QFXBITheme.fmtNPR(metric.week2Gross)).bold().monospaced() }
                        HStack { Text("Week 3"); Spacer(); Text(QFXBITheme.fmtNPR(metric.week3Gross)).bold().monospaced() }
                        HStack { Text("Remaining Run"); Spacer(); Text(QFXBITheme.fmtNPR(metric.remainingGross)).bold().monospaced() }
                    }
                    .font(.caption)
                }

                BISectionCard(title: "Daily Gross Curve") {
                    Chart(daily) { pt in
                        BarMark(x: .value("Date", pt.date), y: .value("Gross", pt.gross))
                            .foregroundStyle(QFXBITheme.accent)
                    }
                    .frame(height: 180)
                    .chartXAxis(.hidden)
                }

                BISectionCard(title: "Metadata Tagging", subtitle: "Optional local tag (does not modify scraped JSONs)") {
                    HStack {
                        Text("Industry: \(meta.industry) • Lang: \(meta.language)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Menu("Tag") {
                            Button("Nepali") { metaStore.update(movie: metric.movie, language: "Nepali", industry: "Nepali", genre: meta.genre) }
                            Button("Bollywood") { metaStore.update(movie: metric.movie, language: "Hindi", industry: "Bollywood", genre: meta.genre) }
                            Button("Hollywood") { metaStore.update(movie: metric.movie, language: "English", industry: "Hollywood", genre: meta.genre) }
                        }
                        .font(.caption.bold())
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
        .navigationTitle(metric.movie)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. Showtime Intelligence (Subphase 3D)
private struct BIShowtimeTab: View {
    let shows: [ShowRecord]

    private var slotSummaries: [BISlotSummary] {
        let deduped = QFXPricingAudit.deduplicate(shows).filter { $0.capacity > 0 }
        let order = ["Morning", "Matinee", "Evening", "Night"]
        var map: [String: (shows: Int, sold: Int, cap: Int, gross: Double)] = [:]
        for s in deduped {
            let slot = BIShowtimeSlotFilter.classify(showTime: s.show_time).rawValue
            var cur = map[slot] ?? (0, 0, 0, 0)
            cur.shows += 1
            cur.sold += s.sold
            cur.cap += s.capacity
            cur.gross += max(0, s.gross_npr)
            map[slot] = cur
        }
        return order.compactMap { key in
            guard let v = map[key] else { return nil }
            return BISlotSummary(slot: key, shows: v.shows, sold: v.sold, capacity: v.cap, gross: v.gross)
        }
    }

    var body: some View {
        let cells = QFXBIEngine.computeShowtimeHeatmap(shows)
        let slots = slotSummaries
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let buckets = ["Morn", "Matinee", "Aftn", "Eve", "Night"]

        ScrollView {
            VStack(spacing: 12) {
                BISectionCard(title: "Revenue by Time of Day", subtitle: "Uses actual screen capacity for occupancy %") {
                    Chart(slots) { item in
                        BarMark(x: .value("Slot", item.slot), y: .value("Gross", item.gross))
                            .foregroundStyle(QFXBITheme.positive)
                    }
                    .frame(height: 170)
                }

                BISectionCard(title: "Showtime Slot Performance") {
                    VStack(spacing: 6) {
                        HStack {
                            Text("Slot").frame(maxWidth: .infinity, alignment: .leading).bold()
                            Text("Shows").frame(width: 48, alignment: .trailing).bold()
                            Text("Occ%").frame(width: 48, alignment: .trailing).bold()
                            Text("Rev/Sh").frame(width: 66, alignment: .trailing).bold()
                            Text("Gross").frame(width: 68, alignment: .trailing).bold()
                        }
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)

                        Divider()

                        ForEach(slots) { s in
                            HStack {
                                Text(s.slot).frame(maxWidth: .infinity, alignment: .leading).bold()
                                Text("\(s.shows)").frame(width: 48, alignment: .trailing)
                                Text(QFXBITheme.fmtPct(s.occupancy)).frame(width: 48, alignment: .trailing)
                                Text(QFXBITheme.fmtNPR(s.revPerShow, compact: true)).frame(width: 66, alignment: .trailing)
                                Text(QFXBITheme.fmtNPR(s.gross, compact: true)).frame(width: 68, alignment: .trailing).foregroundColor(QFXBITheme.positive).bold()
                            }
                            .font(.system(size: 11, design: .monospaced))
                        }
                    }
                }

                BISectionCard(title: "Occupancy Heatmap (Day × Time)", subtitle: "Color intensity reflects average seat occupancy %") {
                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Text("").frame(width: 36)
                            ForEach(buckets, id: \.self) { b in
                                Text(b).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).frame(maxWidth: .infinity)
                            }
                        }

                        ForEach(0..<7, id: \.self) { wd in
                            HStack(spacing: 4) {
                                Text(days[wd]).font(.system(size: 10.5, weight: .bold)).frame(width: 36, alignment: .leading)
                                ForEach([9, 12, 15, 18, 21], id: \.self) { b in
                                    let cell = cells.first { $0.weekdayIndex == wd && $0.hourBucket == b }
                                    let occ = cell?.avgOccupancy ?? 0
                                    VStack(spacing: 1) {
                                        Text("\(Int(occ.rounded()))%")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundColor(occ > 40 ? .black : .primary)
                                        Text("\(cell?.showCount ?? 0)")
                                            .font(.system(size: 8))
                                            .foregroundColor(occ > 40 ? .black.opacity(0.75) : .secondary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(QFXBITheme.heatColor(occupancy: occ))
                                    .cornerRadius(6)
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }
}

// MARK: - 5. IndraDev Benchmark Simulator (Subphase 3F)
private struct BIIndraDevBenchmarkTab: View {
    let shows: [ShowRecord]
    let branches: [BIBranchMetric]
    let kpi: BIOverviewKPI

    @State private var indraSeats: Double = 320
    @State private var indraShowsPerDay: Double = 4
    @State private var indraATP: Double = 350
    @State private var benchmarkBranch: String = "ALL"

    private var benchmarkStats: (label: String, occ: Double, revPAS: Double, atp: Double) {
        if benchmarkBranch == "ALL" {
            return ("All Filtered QFX", kpi.avgOccupancy, kpi.revPerAvailableSeat, kpi.avgTicketPrice)
        }
        if let b = branches.first(where: { $0.branch == benchmarkBranch }) {
            let bShows = QFXPricingAudit.deduplicate(shows).filter { $0.cinema == b.branch && $0.capacity > 0 }
            let cap = bShows.reduce(0) { $0 + $1.capacity }
            let gross = bShows.reduce(0) { $0 + max(0, $1.gross_npr) }
            let sold = bShows.reduce(0) { $0 + $1.sold }
            let revPAS = cap > 0 ? gross / Double(cap) : 0
            let atp = sold > 0 && gross > 0 ? gross / Double(sold) : kpi.avgTicketPrice
            return (b.branch, b.occupancy, revPAS, atp)
        }
        return ("All Filtered QFX", kpi.avgOccupancy, kpi.revPerAvailableSeat, kpi.avgTicketPrice)
    }

    var body: some View {
        let bm = benchmarkStats
        let dailyCap = indraSeats * indraShowsPerDay
        let parityOcc = max(5, min(100, bm.occ))
        let consOcc = max(5, parityOcc - 10)
        let outOcc = min(100, parityOcc + 10)

        let parityDailyGross = dailyCap * (parityOcc / 100.0) * indraATP
        let consDailyGross = dailyCap * (consOcc / 100.0) * indraATP
        let outDailyGross = dailyCap * (outOcc / 100.0) * indraATP
        let indraRevPAS = (parityOcc / 100.0) * indraATP

        ScrollView {
            VStack(spacing: 12) {
                BISectionCard(title: "IndraDev Cinema Parameters", subtitle: "Adjust capacity, daily shows, and target ATP") {
                    VStack(spacing: 10) {
                        HStack {
                            Text("Benchmark Baseline")
                                .font(.caption.bold())
                            Spacer()
                            Picker("Branch", selection: $benchmarkBranch) {
                                Text("All Filtered QFX").tag("ALL")
                                ForEach(branches) { b in
                                    Text(b.branch).tag(b.branch)
                                }
                            }
                            .pickerStyle(.menu)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text("Total Seats"); Spacer(); Text("\(Int(indraSeats)) seats").bold().monospaced() }
                                .font(.caption)
                            Slider(value: $indraSeats, in: 100...600, step: 10)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text("Shows / Day"); Spacer(); Text("\(Int(indraShowsPerDay)) shows").bold().monospaced() }
                                .font(.caption)
                            Slider(value: $indraShowsPerDay, in: 1...8, step: 1)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text("Target ATP"); Spacer(); Text(QFXBITheme.fmtNPR(indraATP)).bold().monospaced() }
                                .font(.caption)
                            Slider(value: $indraATP, in: 150...800, step: 10)
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    BIKPICard(title: "QFX Benchmark Occ", value: QFXBITheme.fmtPct(bm.occ), subtitle: bm.label, accentColor: QFXBITheme.accent)
                    BIKPICard(title: "IndraDev RevPAS (Parity)", value: QFXBITheme.fmtNPR(indraRevPAS), subtitle: "QFX: \(QFXBITheme.fmtNPR(bm.revPAS))", accentColor: indraRevPAS >= bm.revPAS ? QFXBITheme.positive : QFXBITheme.warning)
                }

                BISectionCard(title: "Projected Box Office Scenarios", subtitle: "Based on \(Int(dailyCap)) daily available seats") {
                    VStack(spacing: 8) {
                        scenarioRow(label: "Conservative (\(Int(consOcc))% Occ)", daily: consDailyGross, color: .orange)
                        scenarioRow(label: "Parity (\(Int(parityOcc))% Occ)", daily: parityDailyGross, color: QFXBITheme.accent)
                        scenarioRow(label: "Outperform (\(Int(outOcc))% Occ)", daily: outDailyGross, color: QFXBITheme.positive)
                    }
                }

                BISectionCard(title: "RevPAS Comparison") {
                    Chart {
                        BarMark(x: .value("Entity", bm.label), y: .value("RevPAS", bm.revPAS))
                            .foregroundStyle(QFXBITheme.accent)
                        BarMark(x: .value("Entity", "IndraDev (Parity)"), y: .value("RevPAS", indraRevPAS))
                            .foregroundStyle(QFXBITheme.positive)
                    }
                    .frame(height: 160)
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }

    @ViewBuilder
    private func scenarioRow(label: String, daily: Double, color: Color) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 12, weight: .bold)).foregroundColor(color)
                Text("Weekly: \(QFXBITheme.fmtNPR(daily * 7, compact: true)) • Monthly: \(QFXBITheme.fmtNPR(daily * 30, compact: true))")
                    .font(.caption2.monospaced()).foregroundColor(.secondary)
            }
            Spacer()
            Text(QFXBITheme.fmtNPR(daily, compact: true) + "/d")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 6. Revenue & Seasonality (Subphase 3E)
private struct BIRevenueIntelTab: View {
    let shows: [ShowRecord]
    let daily: [BIDailyPoint]
    let movies: [BIMovieMetric]
    let branches: [BIBranchMetric]
    let kpi: BIOverviewKPI

    private var monthlyPoints: [BIAggregatedPoint] {
        aggregateDailyPoints(daily, by: .monthly)
    }

    private var topScreens: [BIScreenEfficiencyRow] {
        let deduped = QFXPricingAudit.deduplicate(shows).filter { $0.capacity > 0 }
        let grouped = Dictionary(grouping: deduped) { "\($0.cinema)|\($0.hall)" }
        return grouped.compactMap { _, list in
            guard let first = list.first else { return nil }
            return BIScreenEfficiencyRow(
                branch: first.cinema,
                hall: first.hall,
                shows: list.count,
                sold: list.reduce(0) { $0 + $1.sold },
                capacity: list.reduce(0) { $0 + $1.capacity },
                gross: list.reduce(0) { $0 + max(0, $1.gross_npr) }
            )
        }.sorted { $0.revPAS > $1.revPAS }
    }

    private func shareOfTop(_ n: Int) -> Double {
        let total = max(1, kpi.totalGross)
        let topSum = movies.prefix(n).reduce(0) { $0 + $1.totalGross }
        return (topSum / total) * 100.0
    }

    var body: some View {
        let top5 = shareOfTop(5)
        let top10 = shareOfTop(10)
        let top20 = shareOfTop(20)

        ScrollView {
            VStack(spacing: 12) {
                BISectionCard(title: "Revenue Concentration (Pareto)", subtitle: "Share of total box office held by top titles") {
                    VStack(spacing: 10) {
                        concRow(label: "Top 5 Movies", pct: top5, color: QFXBITheme.positive)
                        concRow(label: "Top 10 Movies", pct: top10, color: QFXBITheme.accent)
                        concRow(label: "Top 20 Movies", pct: top20, color: .purple)
                    }
                }

                BISectionCard(title: "Monthly Revenue Trend", subtitle: "Aggregated Gross by month (yyyy-MM)") {
                    Chart(monthlyPoints) { pt in
                        BarMark(x: .value("Month", pt.label), y: .value("Gross", pt.gross))
                            .foregroundStyle(QFXBITheme.accent)
                    }
                    .frame(height: 180)
                }

                BISectionCard(title: "Top Screens by RevPAS", subtitle: "Revenue per Available Seat (actual hall capacity)") {
                    ForEach(topScreens.prefix(12)) { sc in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(sc.branch) — \(sc.hall)").font(.system(size: 12, weight: .bold)).lineLimit(1)
                                Text("\(sc.shows) shows • Occ \(QFXBITheme.fmtPct(sc.occupancy)) • Rev/Sh \(QFXBITheme.fmtNPR(sc.revPerShow, compact: true))")
                                    .font(.caption2).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(QFXBITheme.fmtNPR(sc.revPAS))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(QFXBITheme.positive)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }

    @ViewBuilder
    private func concRow(label: String, pct: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(QFXBITheme.fmtPct(pct)).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(color)
            }
            GeometryReader { geo in
                let w = geo.size.width * CGFloat(max(0, min(1, pct / 100.0)))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(QFXBITheme.surfaceElevated)
                    RoundedRectangle(cornerRadius: 4).fill(color).frame(width: w)
                }
            }
            .frame(height: 8)
        }
    }
}

// MARK: - 7. Sales Channel Intelligence (Subphase 3D)
private struct BIChannelIntelTab: View {
    let shows: [ShowRecord]
    let kpi: BIOverviewKPI

    private var branchRows: [BIChannelBranchRow] {
        let deduped = QFXPricingAudit.deduplicate(shows).filter { $0.capacity > 0 }
        let grouped = Dictionary(grouping: deduped, by: \.cinema)
        return grouped.map { branch, list in
            BIChannelBranchRow(
                branch: branch,
                boSold: list.reduce(0) { $0 + $1.boxoffice_sold },
                onlSold: list.reduce(0) { $0 + $1.online_sold },
                otherSold: list.reduce(0) { $0 + $1.other_sold },
                boGross: list.reduce(0) { $0 + max(0, $1.boxoffice_gross) },
                onlGross: list.reduce(0) { $0 + max(0, $1.online_gross) },
                totalGross: list.reduce(0) { $0 + max(0, $1.gross_npr) }
            )
        }.sorted { $0.totalGross > $1.totalGross }
    }

    private var movieRows: [BIChannelMovieRow] {
        let deduped = QFXPricingAudit.deduplicate(shows).filter { $0.capacity > 0 }
        let grouped = Dictionary(grouping: deduped, by: \.movie)
        return grouped.map { movie, list in
            BIChannelMovieRow(
                movie: movie,
                boSold: list.reduce(0) { $0 + $1.boxoffice_sold },
                onlSold: list.reduce(0) { $0 + $1.online_sold },
                totalGross: list.reduce(0) { $0 + max(0, $1.gross_npr) }
            )
        }.sorted { $0.totalGross > $1.totalGross }
    }

    var body: some View {
        let channelSum = kpi.boSold + kpi.onlSold + kpi.otherSold
        let boATP = kpi.boSold > 0 && kpi.boGross > 0 ? kpi.boGross / Double(kpi.boSold) : 0
        let onlATP = kpi.onlSold > 0 && kpi.onlGross > 0 ? kpi.onlGross / Double(kpi.onlSold) : 0

        ScrollView {
            VStack(spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    BIKPICard(title: "Box Office (Walk-in)", value: QFXBITheme.fmtPct(kpi.boSharePct), subtitle: "\(QFXBITheme.fmtInt(kpi.boSold)) tix • ATP \(QFXBITheme.fmtNPR(boATP))", accentColor: .orange)
                    BIKPICard(title: "Online Channel", value: QFXBITheme.fmtPct(kpi.onlSharePct), subtitle: "\(QFXBITheme.fmtInt(kpi.onlSold)) tix • ATP \(QFXBITheme.fmtNPR(onlATP))", accentColor: QFXBITheme.accent)
                }

                BISectionCard(title: "Reconciliation Check (No Double-Counting)") {
                    VStack(spacing: 4) {
                        HStack { Text("BO + Online + Other"); Spacer(); Text(QFXBITheme.fmtInt(channelSum)).bold().monospaced() }
                        HStack { Text("Total Tickets Sold"); Spacer(); Text(QFXBITheme.fmtInt(kpi.totalSold)).bold().monospaced() }
                    }
                    .font(.caption)
                }

                BISectionCard(title: "Branch-wise Channel Split") {
                    ForEach(branchRows.prefix(15)) { b in
                        HStack {
                            Text(b.branch).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Text("BO \(Int(b.boPct.rounded()))% / ONL \(Int(b.onlPct.rounded()))%")
                                .font(.caption.monospaced().bold())
                                .foregroundColor(QFXBITheme.accent)
                        }
                    }
                }

                BISectionCard(title: "Movie-wise Online Share (Top 15)") {
                    ForEach(movieRows.prefix(15)) { m in
                        HStack {
                            Text(m.movie).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Text("ONL \(Int(m.onlPct.rounded()))%")
                                .font(.caption.monospaced().bold())
                                .foregroundColor(QFXBITheme.positive)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }
}

// MARK: - 8. Cinema & Branches
private struct BIBranchesTab: View {
    let branches: [BIBranchMetric]

    var body: some View {
        List(branches) { b in
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(b.branch).font(.system(size: 14, weight: .bold))
                    Spacer()
                    Text(QFXBITheme.fmtNPR(b.gross, compact: true)).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundColor(QFXBITheme.positive)
                }
                Text("\(b.city) • \(b.screenCount) screens • Occ \(QFXBITheme.fmtPct(b.occupancy)) • Rev/Screen \(QFXBITheme.fmtNPR(b.revPerScreen, compact: true))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("BO \(Int(b.boSharePct.rounded()))% / ONL \(Int(b.onlSharePct.rounded()))% • Top: \(b.topMovie)")
                    .font(.caption2)
                    .foregroundColor(QFXBITheme.accent)
            }
        }
    }
}

// MARK: - 9. Market Intelligence (Bubble Scatter)
private struct BIMarketIntelTab: View {
    let movies: [BIMovieMetric]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                BISectionCard(title: "Show Allocation Bubble Plot", subtitle: "X: Shows • Y: Avg Occupancy % • Size: Total Gross") {
                    Chart(movies.prefix(25)) { m in
                        PointMark(
                            x: .value("Shows", m.totalShows),
                            y: .value("Occupancy %", m.occupancy)
                        )
                        .symbolSize(max(25, min(320, m.totalGross / 500_000)))
                        .foregroundStyle(m.classification == "Long-Runner" ? QFXBITheme.positive : QFXBITheme.accent.opacity(0.75))
                    }
                    .frame(height: 240)
                }

                BISectionCard(title: "High Occupancy / Fewer Shows Opportunities", subtitle: "Films generating strong demand per show") {
                    ForEach(movies.filter { $0.occupancy >= 45 && $0.totalShows <= 150 }.prefix(8)) { m in
                        HStack {
                            Text(m.movie).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Text("\(m.totalShows) sh • \(QFXBITheme.fmtPct(m.occupancy))")
                                .font(.caption.monospaced().bold())
                                .foregroundColor(QFXBITheme.positive)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }
}

// MARK: - 10. Paginated Data Explorer
private struct BIDataExplorerTab: View {
    let shows: [ShowRecord]
    @State private var query = ""
    @State private var page = 0
    private let pageSize = 40

    var body: some View {
        let filtered = query.isEmpty ? shows : shows.filter {
            $0.movie.localizedCaseInsensitiveContains(query) ||
            $0.cinema.localizedCaseInsensitiveContains(query) ||
            $0.date.contains(query)
        }
        let maxPage = max(0, (filtered.count - 1) / pageSize)
        let slice = Array(filtered.dropFirst(page * pageSize).prefix(pageSize))

        VStack(spacing: 0) {
            List(slice) { s in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(s.movie).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                        Spacer()
                        switch QFXPricingAudit.classify(s) {
                        case .pricePending:
                            Text("PRICE PENDING").font(.system(size: 9, weight: .bold)).foregroundColor(QFXBITheme.warning)
                        case .freeOrComp:
                            Text("FREE / COMP").font(.system(size: 9, weight: .bold)).foregroundColor(.cyan)
                        case .cancelledOrInvalid:
                            Text("CANCELLED").font(.system(size: 9, weight: .bold)).foregroundColor(.red)
                        default:
                            Text(QFXBITheme.fmtNPR(s.gross_npr)).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(QFXBITheme.positive)
                        }
                    }
                    Text("\(s.date) • \(s.show_time) • \(s.cinema) (\(s.hall))")
                        .font(.caption).foregroundColor(.secondary)
                    Text("Sold \(s.sold)/\(s.capacity) (\(QFXBITheme.fmtPct(s.occupancy_pct))) • BO \(s.boxoffice_sold) • ONL \(s.online_sold)")
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            .searchable(text: $query, prompt: "Search movie, branch, date")

            HStack {
                Button("Prev") { if page > 0 { page -= 1 } }.disabled(page == 0)
                Spacer()
                Text("Page \(page + 1) / \(maxPage + 1) • \(filtered.count) rows").font(.caption.monospaced())
                Spacer()
                Button("Next") { if page < maxPage { page += 1 } }.disabled(page >= maxPage)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(QFXBITheme.surface)
        }
    }
}