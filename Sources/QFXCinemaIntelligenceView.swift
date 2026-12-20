import SwiftUI
import Charts

struct QFXCinemaIntelligenceView: View {
    @ObservedObject private var storage = QFXStorage.shared
    @State private var preset: BIDatePreset = .last30
    @State private var customStart: String = QFXHelpers.todayString()
    @State private var customEnd: String = QFXHelpers.todayString()
    @State private var selectedCity: String = "ALL"
    @State private var selectedBranch: String = "ALL"
    @State private var showCustomDates = false

    @State private var snapshot: BISnapshot = .empty
    @State private var isComputing = false
    @State private var exportedCSVURL: URL? = nil

    private var availableCities: [String] {
        let cities = Set(storage.cachedShowsList.map(\.city).filter { !$0.isEmpty })
        return ["ALL"] + cities.sorted()
    }

    private var availableBranches: [String] {
        let pool = selectedCity == "ALL"
            ? storage.cachedShowsList
            : storage.cachedShowsList.filter { $0.city == selectedCity }
        let branches = Set(pool.map(\.cinema).filter { !$0.isEmpty })
        return ["ALL"] + branches.sorted()
    }

    private var computeKey: String {
        "\(preset.rawValue)|\(customStart)|\(customEnd)|\(selectedCity)|\(selectedBranch)|\(storage.cachedShowsList.count)"
    }

    var body: some View {
        ZStack {
            TabView {
                // 1. OVERVIEW
                BIOverviewTab(
                    preset: $preset,
                    selectedCity: $selectedCity,
                    selectedBranch: $selectedBranch,
                    availableCities: availableCities,
                    availableBranches: availableBranches,
                    kpi: snapshot.kpi,
                    daily: snapshot.daily,
                    movies: snapshot.movies,
                    branches: snapshot.branches,
                    onCustomTap: { showCustomDates = true }
                )
                .tabItem { Label("Overview", systemImage: "chart.xyaxis.line") }

                // 2. BOX OFFICE & COMPARISON
                BIBoxOfficeTab(shows: snapshot.shows, movies: snapshot.movies)
                    .tabItem { Label("Box Office", systemImage: "banknote") }

                // 3. MOVIES & LIFECYCLE
                BIMoviesTab(movies: snapshot.movies, allShows: snapshot.shows)
                    .tabItem { Label("Movies", systemImage: "film") }

                // 4. SHOWTIME ANALYTICS HEATMAP
                BIShowtimeTab(shows: snapshot.shows)
                    .tabItem { Label("Showtimes", systemImage: "clock.fill") }

                // 5. MORE (Branches, Market Intelligence, Data Explorer)
                List {
                    NavigationLink {
                        BIBranchesTab(branches: snapshot.branches)
                            .navigationTitle("Cinema & Branches")
                    } label: {
                        Label("Cinema & Branches", systemImage: "building.2.fill")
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
            ToolbarItem(placement: .topBarTrailing) {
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
        .onChange(of: selectedCity) { _, _ in
            if selectedBranch != "ALL" && !availableBranches.contains(selectedBranch) {
                selectedBranch = "ALL"
            }
        }
        .task(id: computeKey) {
            await reloadSnapshotAsync()
        }
        .sheet(isPresented: $showCustomDates) {
            AnalyticsCustomRangeSheet(
                startDate: $customStart,
                endDate: $customEnd,
                availableDates: Array(storage.availableDates).sorted(),
                onApply: { preset = .custom }
            )
            .presentationDetents([.medium])
        }
    }

    private func reloadSnapshotAsync() async {
        isComputing = true
        exportedCSVURL = nil
        let all = storage.cachedShowsList
        let p = preset
        let cs = customStart
        let ce = customEnd
        let city = selectedCity
        let branch = selectedBranch

        let result = await Task.detached(priority: .userInitiated) {
            QFXBIEngine.computeSnapshot(
                allShows: all,
                preset: p,
                customStart: cs,
                customEnd: ce,
                city: city,
                branch: branch
            )
        }.value

        if !Task.isCancelled {
            snapshot = result
            exportedCSVURL = QFXBICSVExporter.writeTempCSV(
                for: result.shows,
                label: "\(p.rawValue)_\(city)"
            )
            isComputing = false
        }
    }

    private func exportCurrentCSV() {
        exportedCSVURL = QFXBICSVExporter.writeTempCSV(
            for: snapshot.shows,
            label: "\(preset.rawValue)_\(selectedCity)"
        )
    }
}

// MARK: - 1. Overview Tab
private struct BIOverviewTab: View {
    @Binding var preset: BIDatePreset
    @Binding var selectedCity: String
    @Binding var selectedBranch: String
    let availableCities: [String]
    let availableBranches: [String]
    let kpi: BIOverviewKPI
    let daily: [BIDailyPoint]
    let movies: [BIMovieMetric]
    let branches: [BIBranchMetric]
    let onCustomTap: () -> Void

    @State private var selectedChartDate: String? = nil

    private var activePoint: BIDailyPoint? {
        guard let d = selectedChartDate else { return nil }
        return daily.first { $0.date == d }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // Date Preset Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(BIDatePreset.allCases) { p in
                            let active = preset == p
                            Button {
                                if p == .custom { onCustomTap() } else { preset = p }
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
                }

                // City & Branch Filter Pills (Phase 3)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(availableCities, id: \.self) { city in
                                Button(city == "ALL" ? "All Cities" : city) {
                                    selectedCity = city
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "mappin.and.ellipse")
                                Text(selectedCity == "ALL" ? "City: All" : selectedCity)
                                Image(systemName: "chevron.down").font(.system(size: 9))
                            }
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(selectedCity == "ALL" ? .primary : .white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(selectedCity == "ALL" ? QFXBITheme.surface : QFXBITheme.accent)
                            .cornerRadius(8)
                        }

                        Menu {
                            ForEach(availableBranches, id: \.self) { branch in
                                Button(branch == "ALL" ? "All Branches" : branch) {
                                    selectedBranch = branch
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "building.2")
                                Text(selectedBranch == "ALL" ? "Branch: All" : selectedBranch)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down").font(.system(size: 9))
                            }
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(selectedBranch == "ALL" ? .primary : .white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(selectedBranch == "ALL" ? QFXBITheme.surface : Color.indigo)
                            .cornerRadius(8)
                        }

                        if selectedCity != "ALL" || selectedBranch != "ALL" {
                            Button("Reset") {
                                selectedCity = "ALL"
                                selectedBranch = "ALL"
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

                // KPI Cards
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    BIKPICard(title: "Total Gross", value: QFXBITheme.fmtNPR(kpi.totalGross, compact: true), subtitle: "Net: \(QFXBITheme.fmtNPR(kpi.totalNet, compact: true))", accentColor: QFXBITheme.positive)
                    BIKPICard(title: "Tickets Sold", value: QFXBITheme.fmtInt(kpi.totalSold), subtitle: "Cap: \(QFXBITheme.fmtInt(kpi.totalCapacity))", accentColor: QFXBITheme.accent)
                    BIKPICard(title: "Avg Occupancy", value: QFXBITheme.fmtPct(kpi.avgOccupancy), subtitle: "\(kpi.totalShows) shows • \(kpi.moviesTracked) movies")
                    BIKPICard(
                        title: "Avg Ticket (ATP)",
                        value: QFXBITheme.fmtNPR(kpi.avgTicketPrice),
                        subtitle: "Rev/show: \(QFXBITheme.fmtNPR(kpi.avgRevenuePerShow, compact: true))",
                        badge: kpi.pricePendingShows > 0 ? "\(kpi.pricePendingShows) pending" : nil
                    )
                }

                // BO vs. Online Channel Split (Phase 3)
                BISectionCard(title: "BO vs. Online Channel Split", subtitle: "Walk-in Box Office vs Online ticket share") {
                    VStack(spacing: 8) {
                        GeometryReader { geo in
                            let boWidth = geo.size.width * CGFloat(max(0, min(1, kpi.boSharePct / 100.0)))
                            HStack(spacing: 0) {
                                Rectangle()
                                    .fill(Color.orange)
                                    .frame(width: boWidth)
                                Rectangle()
                                    .fill(QFXBITheme.accent)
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

                // Highlights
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

                // Interactive Daily Gross & Net Trend (Phase 3 Tooltip)
                BISectionCard(title: "Daily Gross & Net Trend", subtitle: "Tap or drag across chart to inspect a date") {
                    VStack(spacing: 8) {
                        if let pt = activePoint {
                            HStack {
                                Text(pt.date)
                                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                Spacer()
                                Text("Gross \(QFXBITheme.fmtNPR(pt.gross, compact: true))")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(QFXBITheme.positive)
                                Text("• \(QFXBITheme.fmtInt(pt.sold)) tix • \(pt.shows) sh")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(QFXBITheme.surfaceElevated)
                            .cornerRadius(8)
                        }

                        Chart(daily) { pt in
                            LineMark(x: .value("Date", pt.date), y: .value("Gross", pt.gross))
                                .foregroundStyle(QFXBITheme.positive)
                            LineMark(x: .value("Date", pt.date), y: .value("Net", pt.net))
                                .foregroundStyle(QFXBITheme.accent)
                            if let selected = selectedChartDate, selected == pt.date {
                                RuleMark(x: .value("Selected", selected))
                                    .foregroundStyle(Color.white.opacity(0.4))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                PointMark(x: .value("Date", pt.date), y: .value("Gross", pt.gross))
                                    .foregroundStyle(QFXBITheme.positive)
                                    .symbolSize(60)
                            }
                        }
                        .frame(height: 190)
                        .chartXAxis(.hidden)
                        .chartXSelection(value: $selectedChartDate)
                    }
                }

                // Weekday vs Weekend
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

                // Top 10 Movies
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
    }
}

// MARK: - 2. Box Office & Day-1 Cumulative Comparison
private struct BIBoxOfficeTab: View {
    let shows: [ShowRecord]
    let movies: [BIMovieMetric]
    @State private var selectedCompare: Set<String> = []

    var body: some View {
        let compareList = selectedCompare.isEmpty ? Array(movies.prefix(3).map(\.movie)) : Array(selectedCompare)
        let cumPoints = QFXBIEngine.computeNormalizedCumulative(shows, movies: compareList)

        ScrollView {
            VStack(spacing: 12) {
                BISectionCard(title: "Normalized Cumulative Curve (Day 1, Day 2…)", subtitle: "Compares movies regardless of actual release date") {
                    Chart(cumPoints) { pt in
                        LineMark(x: .value("Day", pt.dayNumber), y: .value("Cumulative", pt.cumulativeGross))
                            .foregroundStyle(by: .value("Movie", pt.movie))
                    }
                    .frame(height: 220)
                }

                BISectionCard(title: "Select Movies to Compare") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(movies.prefix(12)) { m in
                                let isOn = compareList.contains(m.movie)
                                Button {
                                    if isOn { selectedCompare.remove(m.movie) } else { selectedCompare.insert(m.movie) }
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
            }
            .padding(12)
        }
        .background(QFXBITheme.canvas)
    }
}

// MARK: - 3. Movies & Lifecycle Profiles
private struct BIMoviesTab: View {
    let movies: [BIMovieMetric]
    let allShows: [ShowRecord]
    @State private var search = ""

    var body: some View {
        let filtered = search.isEmpty ? movies : movies.filter { $0.movie.localizedCaseInsensitiveContains(search) }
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

// MARK: - 4. Showtime Analytics Heatmap
private struct BIShowtimeTab: View {
    let shows: [ShowRecord]

    var body: some View {
        let cells = QFXBIEngine.computeShowtimeHeatmap(shows)
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let buckets = ["Morn", "Matinee", "Aftn", "Eve", "Night"]

        ScrollView {
            VStack(spacing: 12) {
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

// MARK: - 5. Cinema & Branches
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

// MARK: - 6. Market Intelligence (Bubble Scatter)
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

// MARK: - 7. Paginated Data Explorer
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