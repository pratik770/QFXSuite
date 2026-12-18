import SwiftUI
import Charts

// MARK: - Drilldown Sort Types (Independent from Main Analytics Sort)

enum DrilldownSortOption: String, CaseIterable, Identifiable {
    case time = "Time"
    case ssidAsc = "SSID ↑"
    case ssidDesc = "SSID ↓"
    case grossDesc = "Gross ↓"
    case soldDesc = "Sold ↓"
    case occupancyDesc = "Occ % ↓"
    case atpDesc = "ATP ↓"
    case onlinePctDesc = "Online % ↓"

    var id: String { rawValue }
}

private enum DrilldownSorter {
    static func sort(_ shows: [ShowRecord], by option: DrilldownSortOption) -> [ShowRecord] {
        switch option {
        case .time:
            return shows.sorted { a, b in
                if a.date != b.date { return a.date < b.date }
                if a.show_time != b.show_time { return a.show_time < b.show_time }
                if a.cinema != b.cinema { return a.cinema < b.cinema }
                if a.hall != b.hall { return a.hall < b.hall }
                return a.ss_id < b.ss_id
            }
        case .ssidAsc:
            return shows.sorted { a, b in
                if a.ss_id != b.ss_id { return a.ss_id < b.ss_id }
                return a.show_time < b.show_time
            }
        case .ssidDesc:
            return shows.sorted { a, b in
                if a.ss_id != b.ss_id { return a.ss_id > b.ss_id }
                return a.show_time < b.show_time
            }
        case .grossDesc:
            return shows.sorted { a, b in
                if a.gross_npr != b.gross_npr { return a.gross_npr > b.gross_npr }
                return a.sold > b.sold
            }
        case .soldDesc:
            return shows.sorted { a, b in
                if a.sold != b.sold { return a.sold > b.sold }
                return a.gross_npr > b.gross_npr
            }
        case .occupancyDesc:
            return shows.sorted { a, b in
                if a.occupancy_pct != b.occupancy_pct { return a.occupancy_pct > b.occupancy_pct }
                return a.sold > b.sold
            }
        case .atpDesc:
            return shows.sorted { a, b in
                let atpA = a.sold > 0 ? (a.gross_npr / Double(a.sold)) : 0
                let atpB = b.sold > 0 ? (b.gross_npr / Double(b.sold)) : 0
                if atpA != atpB { return atpA > atpB }
                return a.gross_npr > b.gross_npr
            }
        case .onlinePctDesc:
            return shows.sorted { a, b in
                let totA = a.boxoffice_sold + a.online_sold
                let totB = b.boxoffice_sold + b.online_sold
                let pctA = totA > 0 ? (Double(a.online_sold) / Double(totA)) : 0
                let pctB = totB > 0 ? (Double(b.online_sold) / Double(totB)) : 0
                if pctA != pctB { return pctA > pctB }
                return a.online_sold > b.online_sold
            }
        }
    }
}

// MARK: - Main Analytics Tab Container

struct AnalyticsTabsPrimaryView: View {
    @ObservedObject var vm: AnalyticsViewModel
    @Binding var selectedShow: ShowRecord?
    let onClose: () -> Void

    @State private var showDateRangeCalendar = false
    @State private var calendarStartDate: String = QFXHelpers.todayString()
    @State private var calendarEndDate: String? = nil

    @State private var drilldownSort: DrilldownSortOption = .time

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topFilterHeader
                Divider().background(Color(hex: "#1F2937"))
                tabContent
            }
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Analytics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reload") { vm.triggerReload() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { onClose() }
                }
            }
            .sheet(isPresented: $vm.showDrilldownSheet) {
                DrilldownShowsSheet(
                    title: vm.drilldownTitle,
                    shows: vm.drilldownShows,
                    isLoading: vm.isLoadingDrilldown,
                    sortOption: $drilldownSort,
                    onSelectShow: { show in
                        vm.showDrilldownSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            selectedShow = show
                        }
                    },
                    onClose: {
                        vm.showDrilldownSheet = false
                    }
                )
            }
            .sheet(isPresented: $showDateRangeCalendar, onDismiss: applyCalendarSelection) {
                CalendarModalView(
                    selectedDate: $calendarStartDate,
                    rangeEndDate: $calendarEndDate,
                    cachedDates: Set(vm.availableDates),
                    allowAllOption: true,
                    allowRangeOption: true
                )
                .presentationDetents([.medium])
            }
        }
    }

    private var mergedCalendarPillLabel: String {
        guard vm.useCustomRange else { return "Calendar" }
        if !vm.customStartDate.isEmpty,
           !vm.customEndDate.isEmpty,
           vm.customStartDate != vm.customEndDate {
            return "\(vm.customStartDate) → \(vm.customEndDate)"
        }
        return vm.customStartDate.isEmpty ? "Calendar" : vm.customStartDate
    }

    private func openCalendarModal() {
        calendarStartDate = vm.customStartDate.isEmpty ? QFXHelpers.todayString() : vm.customStartDate
        if vm.useCustomRange && !vm.customEndDate.isEmpty && vm.customEndDate != vm.customStartDate {
            calendarEndDate = vm.customEndDate
        } else {
            calendarEndDate = nil
        }
        showDateRangeCalendar = true
    }

    private func applyCalendarSelection() {
        if calendarStartDate == "ALL" {
            vm.useCustomRange = false
            vm.selectedFiscalYear = nil
            vm.datePreset = .all
            vm.triggerReload()
        } else if calendarStartDate.count == 10 {
            vm.selectedFiscalYear = nil
            vm.useCustomRange = true
            vm.customStartDate = calendarStartDate
            vm.customEndDate = calendarEndDate ?? calendarStartDate
            vm.triggerReload()
        }
    }

    private var topFilterHeader: some View {
        VStack(spacing: 8) {
            // Sub-tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AnalyticsSubTab.allCases) { tab in
                        Button {
                            vm.selectedTab = tab
                            vm.triggerReload()
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(vm.selectedTab == tab ? .white : Color(hex: "#9CA3AF"))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(vm.selectedTab == tab ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                                .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }

            // Date presets + merged Calendar/Custom pill (single date or range)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AnalyticsDatePreset.allCases) { preset in
                        let isActive = !vm.useCustomRange && vm.selectedFiscalYear == nil && vm.datePreset == preset
                        Button {
                            vm.useCustomRange = false
                            vm.selectedFiscalYear = nil
                            vm.datePreset = preset
                            vm.triggerReload()
                        } label: {
                            Text(preset.rawValue)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(isActive ? .white : Color(hex: "#9CA3AF"))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(isActive ? Color(hex: "#0F766E") : Color(hex: "#1F2937"))
                                .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        openCalendarModal()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar")
                                .font(.system(size: 11, weight: .bold))
                            Text(mergedCalendarPillLabel)
                                .font(.system(size: 11.5, weight: .bold, design: vm.useCustomRange ? .monospaced : .default))
                                .lineLimit(1)
                        }
                        .foregroundColor(vm.useCustomRange ? .white : Color(hex: "#9CA3AF"))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(vm.useCustomRange ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
            }

            // Dimension filters (City / Cinema / Movie / Slot)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    FilterPickerPill(label: "City", selection: $vm.selectedCity, options: vm.availableCities) {
                        vm.triggerReload()
                    }
                    FilterPickerPill(label: "Cinema", selection: $vm.selectedCinema, options: vm.availableCinemas) {
                        vm.triggerReload()
                    }
                    FilterPickerPill(label: "Movie", selection: $vm.selectedMovie, options: vm.availableMovies) {
                        vm.triggerReload()
                    }
                    FilterPickerPill(label: "Slot", selection: $vm.selectedSlot, options: ["ALL", "Morning", "Matinee", "Evening", "Night"]) {
                        vm.triggerReload()
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 8)
        .background(Color(hex: "#131926"))
    }

    @ViewBuilder
    private var tabContent: some View {
        if vm.isLoading && vm.kpi.showCount == 0 {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(Color(hex: "#60A5FA"))
                Text("Loading analytics...")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    kpiStrip
                    secondaryTabBody
                }
                .padding(12)
            }
        }
    }

    private var kpiStrip: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            kpiCard(title: "Gross", value: "NPR \(QFXHelpers.fmtNp(vm.kpi.grossNPR))", color: "#34D399")
            kpiCard(title: "Sold / Cap", value: "\(QFXHelpers.fmtNp(vm.kpi.sold)) / \(QFXHelpers.fmtNp(vm.kpi.capacity))", color: "#60A5FA")
            kpiCard(title: "Occupancy", value: String(format: "%.1f%%", vm.kpi.occupancyPct), color: "#FBBF24")
            kpiCard(title: "Shows", value: QFXHelpers.fmtNp(vm.kpi.showCount), color: "#A78BFA")
        }
    }

    private func kpiCard(title: String, value: String, color: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(hex: "#9CA3AF"))
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: color))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(hex: "#131926"))
        .cornerRadius(10)
    }

    @ViewBuilder
    private var secondaryTabBody: some View {
        switch vm.selectedTab {
        case .overview:
            overviewBody
        case .movies:
            rankedRowsSection(title: "Movies", rows: vm.movieRows)
        case .cinemas:
            rankedRowsSection(title: "Cinemas", rows: vm.cinemaRows)
        case .cities:
            rankedRowsSection(title: "Cities", rows: vm.cityRows)
        case .slots:
            rankedRowsSection(title: "Show Slots", rows: vm.slotRows)
        case .trends:
            trendsBody
        case .channels:
            channelsBody
        case .calendar:
            calendarTabBody
        case .benchmarks:
            benchmarksBody
        }
    }

    private var overviewBody: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Main Sort:")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                Picker("Sort", selection: $vm.sortMetric) {
                    ForEach(AnalyticsSortMetric.allCases) { metric in
                        Text(metric.rawValue).tag(metric)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: vm.sortMetric) { _, _ in vm.triggerReload() }
                Spacer()
            }
            rankedRowsSection(title: "Top Movies", rows: Array(vm.movieRows.prefix(8)))
        }
    }

    private func rankedRowsSection(title: String, rows: [SQLRankedGroupRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)

            ForEach(rows) { row in
                Button {
                    vm.openDrilldown(title: row.key, movieFilter: title == "Movies" ? row.key : nil, cinemaFilter: title == "Cinemas" ? row.key : nil, cityFilter: title == "Cities" ? row.key : nil)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.key)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text("\(row.shows) shows • \(QFXHelpers.fmtNp(row.sold))/\(QFXHelpers.fmtNp(row.cap)) (\(String(format: "%.1f%%", row.occ)))")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                        Spacer()
                        Text("NPR \(QFXHelpers.fmtNp(row.gross))")
                            .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                    .padding(10)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(9)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var trendsBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Daily Trends")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
            ForEach(vm.dailySummaryRows) { day in
                HStack {
                    Text(day.date)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(day.shows) shows • \(String(format: "%.1f%%", day.occupancy))")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                    Text("NPR \(QFXHelpers.fmtNp(day.gross))")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#34D399"))
                }
                .padding(9)
                .background(Color(hex: "#131926"))
                .cornerRadius(8)
            }
        }
    }

    private var channelsBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Booking Channels")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
            HStack {
                kpiCard(title: "Box Office Sold", value: QFXHelpers.fmtNp(vm.kpi.boSold), color: "#FBBF24")
                kpiCard(title: "Online Sold", value: QFXHelpers.fmtNp(vm.kpi.onlSold), color: "#60A5FA")
            }
        }
    }

    private var calendarTabBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Open Calendar (Single Date or Range)") {
                openCalendarModal()
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(.white)
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color(hex: "#2563EB"))
            .cornerRadius(9)
        }
    }

    private var benchmarksBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("City Benchmarks")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
            ForEach(vm.cityBenchmarks) { b in
                HStack {
                    Text(b.city)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("Avg NPR \(QFXHelpers.fmtNp(b.avgGrossPerShow))/show")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Color(hex: "#34D399"))
                }
                .padding(9)
                .background(Color(hex: "#131926"))
                .cornerRadius(8)
            }
        }
    }
}

// MARK: - Independent Drilldown Shows Sheet

struct DrilldownShowsSheet: View {
    let title: String
    let shows: [ShowRecord]
    let isLoading: Bool
    @Binding var sortOption: DrilldownSortOption
    let onSelectShow: (ShowRecord) -> Void
    let onClose: () -> Void

    private var sortedShows: [ShowRecord] {
        DrilldownSorter.sort(shows, by: sortOption)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sortBar
                Divider().background(Color(hex: "#1F2937"))

                if isLoading {
                    Spacer()
                    ProgressView("Loading shows...")
                        .tint(Color(hex: "#60A5FA"))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                    Spacer()
                } else if sortedShows.isEmpty {
                    Spacer()
                    Text("No shows found.")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(sortedShows) { show in
                                Button {
                                    onSelectShow(show)
                                } label: {
                                    showRow(show)
                                }
                                .buttonStyle(.plain)
                                Divider().background(Color(hex: "#1F2937"))
                            }
                        }
                    }
                }
            }
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("🎬 \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { onClose() }
                }
            }
        }
    }

    private var sortBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(DrilldownSortOption.allCases) { option in
                    let active = sortOption == option
                    Button {
                        sortOption = option
                    } label: {
                        Text(option.rawValue)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(active ? .white : Color(hex: "#9CA3AF"))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(active ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(hex: "#131926"))
    }

    private func showRow(_ show: ShowRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(show.movie)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer()
                Text("NPR \(QFXHelpers.fmtNp(show.gross_npr))")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: "#34D399"))
            }

            HStack(spacing: 4) {
                Text("\(show.date) • \(show.show_time) • \(show.cinema) (\(show.hall))")
                    .lineLimit(1)
                if sortOption == .ssidAsc || sortOption == .ssidDesc {
                    Text("• ID \(show.ss_id)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#93C5FD"))
                }
            }
            .font(.system(size: 11.5))
            .foregroundColor(Color(hex: "#9CA3AF"))

            HStack {
                Text("Sold: \(QFXHelpers.fmtNp(show.sold))/\(QFXHelpers.fmtNp(show.capacity)) (\(String(format: "%.1f", show.occupancy_pct))%) • BO: \(QFXHelpers.fmtNp(show.boxoffice_sold)) • ONL: \(QFXHelpers.fmtNp(show.online_sold))")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                Spacer()
                if sortOption == .atpDesc && show.sold > 0 {
                    Text("ATP \(QFXHelpers.fmtNp(show.gross_npr / Double(show.sold)))")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#FBBF24"))
                } else if sortOption == .onlinePctDesc {
                    let tot = show.boxoffice_sold + show.online_sold
                    let pct = tot > 0 ? Int((Double(show.online_sold) / Double(tot) * 100.0).rounded()) : 0
                    Text("ONL \(pct)%")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#60A5FA"))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

private struct FilterPickerPill: View {
    let label: String
    @Binding var selection: String
    let options: [String]
    let onChange: () -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { opt in
                Button(opt) {
                    selection = opt
                    onChange()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(label): \(selection)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundColor(selection == "ALL" ? Color(hex: "#D1D5DB") : Color(hex: "#93C5FD"))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color(hex: "#1F2937"))
            .cornerRadius(8)
        }
    }
}