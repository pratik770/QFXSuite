import SwiftUI

struct DashboardView: View {
    let initialDate: String
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var selectedDate: String = "ALL"
    @State private var selectedCity: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var statusFilter: String = "ALL"
    @State private var searchQuery: String = ""
    @State private var tabIndex: Int = 0
    @State private var showDateCalendar = false
    @State private var showCopyPicker = false
    @State private var isImporting = false
    @State private var importAlertMsg: String?

    private let statusModes = ["ALL", "STARTED", "UPCOMING"]

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                let filtered = filteredShows()
                let totalGross = filtered.reduce(0.0) { $0 + $1.gross_npr }
                let totalNet = filtered.reduce(0.0) { $0 + $1.net_npr }
                let totalSold = filtered.reduce(0) { $0 + $1.sold }
                let totalBO = filtered.reduce(0) { $0 + $1.boxoffice_sold }
                let totalONL = filtered.reduce(0) { $0 + $1.online_sold }
                let totalCap = filtered.reduce(0) { $0 + $1.capacity }
                let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100 : 0
                let startedCnt = filtered.filter { QFXHelpers.isShowStarted(dateStr: $0.date, timeStr: $0.show_time) }.count

                VStack(alignment: .leading, spacing: 4) {
                    Text("Gross: NPR \(QFXHelpers.fmtNp(totalGross))  (Net: \(QFXHelpers.fmtNp(totalNet)))")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Color(hex: "#34D399"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    let chKpi = (totalBO > 0 || totalONL > 0) ? " • BO:\(QFXHelpers.fmtNp(totalBO)) / ONL:\(QFXHelpers.fmtNp(totalONL))" : ""
                    Text("\(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)\(chKpi) • \(filtered.count) shows (\(startedCnt) started, \(filtered.count - startedCnt) left)")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    let aggChannels = aggregateChannels(filtered)
                    if !aggChannels.isEmpty {
                        Text("Channels: \(aggChannels)")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "#60A5FA"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                HStack(spacing: 6) {
                    // Interactive Calendar Button for Date Filter
                    Button {
                        showDateCalendar = true
                    } label: {
                        FilterChipLabel(
                            title: selectedDate == "ALL" ? "📅 All" : "📅 \(selectedDate.suffix(5))",
                            active: selectedDate != "ALL"
                        )
                    }

                    Menu {
                        Button("ALL") { selectedCity = "ALL" }
                        ForEach(validCities(), id: \.self) { c in Button(c) { selectedCity = c } }
                    } label: {
                        FilterChipLabel(title: selectedCity == "ALL" ? "City: ALL" : String(selectedCity.prefix(9)), active: selectedCity != "ALL")
                    }

                    Menu {
                        Button("ALL") { selectedMovie = "ALL" }
                        ForEach(validMovies(), id: \.self) { m in Button(m) { selectedMovie = m } }
                    } label: {
                        FilterChipLabel(title: selectedMovie == "ALL" ? "Movie: ALL" : String(selectedMovie.prefix(9)), active: selectedMovie != "ALL")
                    }

                    Button {
                        let next = (statusModes.firstIndex(of: statusFilter)! + 1) % statusModes.count
                        statusFilter = statusModes[next]
                    } label: {
                        FilterChipLabel(
                            title: statusFilter == "ALL" ? "All Shows" : (statusFilter == "STARTED" ? "Started" : "Upcoming"),
                            active: statusFilter != "ALL",
                            customColor: statusFilter == "STARTED" ? Color(hex: "#047857") : (statusFilter == "UPCOMING" ? Color(hex: "#B45309") : nil)
                        )
                    }
                }

                TextField("Filter cinema, movie, hall, channel, ss_id, or time...", text: $searchQuery)
                    .font(.system(size: 13))
                    .padding(9)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(8)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Picker("Tab", selection: $tabIndex) {
                    Text("Movies").tag(0)
                    Text("Cities").tag(1)
                    Text("Cinemas").tag(2)
                    Text("Shows").tag(3)
                }
                .pickerStyle(.segmented)

                List {
                    if tabIndex == 0 {
                        ForEach(Array(aggregateMovies(filtered).enumerated()), id: \.element.key) { idx, item in
                            Button {
                                selectedMovie = item.key
                                tabIndex = 3
                            } label: {
                                AggRowView(title: "#\(idx + 1) \(item.key)", stats: item.value)
                            }
                            .listRowBackground(Color(hex: "#161B26"))
                        }
                    } else if tabIndex == 1 {
                        ForEach(Array(aggregateCities(filtered).enumerated()), id: \.element.key) { idx, item in
                            Button {
                                selectedCity = item.key
                                searchQuery = ""
                                tabIndex = 2
                            } label: {
                                AggRowView(title: "#\(idx + 1) \(item.key)", stats: item.value)
                            }
                            .listRowBackground(Color(hex: "#161B26"))
                        }
                    } else if tabIndex == 2 {
                        ForEach(Array(aggregateCinemas(filtered).enumerated()), id: \.element.key) { idx, item in
                            Button {
                                searchQuery = item.cinema
                                tabIndex = 3
                            } label: {
                                AggRowView(title: "#\(idx + 1) \(item.cinema) (\(item.city))", stats: item.stats)
                            }
                            .listRowBackground(Color(hex: "#161B26"))
                        }
                    } else {
                        ForEach(groupedShowsByCinema(filtered), id: \.header) { group in
                            Section(header: Text(group.header).font(.system(size: 11, weight: .bold)).foregroundColor(Color(hex: "#93C5FD"))) {
                                ForEach(group.shows) { s in
                                    let started = QFXHelpers.isShowStarted(dateStr: s.date, timeStr: s.show_time)
                                    Button {
                                        onSelectShow(s)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("\(s.date) • \(s.hall) • \(s.show_time) — \(s.movie) (\(s.format))\(s.is_new ? " [NEW]" : "")\(s.has_seat_snapshot ? " [SNAP]" : "")")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(started ? Color(hex: "#9CA3AF") : Color(hex: "#F3F4F6"))
                                            let ch = (s.boxoffice_sold > 0 || s.online_sold > 0) ? " | BO:\(s.boxoffice_sold) ONL:\(s.online_sold)" : ""
                                            Text("[\(started ? "● STARTED" : "○ UPCOMING")] ID:\(s.ss_id) • \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%)\(ch) | NPR \(QFXHelpers.fmtNp(s.gross_npr))")
                                                .font(.system(size: 11))
                                                .foregroundColor(Color(hex: "#9CA3AF"))
                                        }
                                    }
                                    .listRowBackground(Color(hex: "#161B26"))
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(.horizontal, 12)

            if isImporting {
                Color.black.opacity(0.65).ignoresSafeArea()
                ProgressView("Extracting & importing QFX data...")
                    .padding(22)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("QFX Box Office")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Copy") { copySummary(filteredShows()) }
                Button("Reset") { resetFilters() }
                Button("Reload") {
                    Task { await storage.refreshCache(force: true) }
                }
                Button("Import") { showCopyPicker = true }
            }
        }
        .sheet(isPresented: $showDateCalendar) {
            CalendarModalView(
                selectedDate: $selectedDate,
                cachedDates: storage.availableDates,
                allowAllOption: true
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showCopyPicker) {
            CopyDocumentPicker { urls in
                showCopyPicker = false
                guard !urls.isEmpty else { return }
                isImporting = true
                Task {
                    let msg = await storage.importPickedURLs(urls)
                    isImporting = false
                    importAlertMsg = msg
                    let dates = validDates()
                    if let first = dates.first, !dates.contains(selectedDate) {
                        selectedDate = first
                    }
                }
            }
        }
        .alert("Import Complete", isPresented: Binding(
            get: { importAlertMsg != nil },
            set: { if !$0 { importAlertMsg = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importAlertMsg ?? "")
        }
        .task {
            await storage.refreshCache()
            let dates = validDates()
            if dates.contains(initialDate) {
                selectedDate = initialDate
            } else if let first = dates.first {
                selectedDate = first
            }
        }
    }

    private func resetFilters() {
        selectedDate = validDates().first ?? "ALL"
        selectedCity = "ALL"
        selectedMovie = "ALL"
        statusFilter = "ALL"
        searchQuery = ""
        tabIndex = 0
    }

    private func validDates() -> [String] { Array(Set(storage.cachedShowsList.map(\.date))).sorted(by: >) }
    private func validCities() -> [String] {
        Array(Set(storage.cachedShowsList.filter { (selectedDate == "ALL" || $0.date == selectedDate) && (selectedMovie == "ALL" || $0.movie == selectedMovie) }.map(\.city))).sorted()
    }
    private func validMovies() -> [String] {
        Array(Set(storage.cachedShowsList.filter { (selectedDate == "ALL" || $0.date == selectedDate) && (selectedCity == "ALL" || $0.city == selectedCity) }.map(\.movie))).sorted()
    }

    private func filteredShows() -> [ShowRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Date()
        return storage.cachedShowsList.filter { s in
            if selectedDate != "ALL" && s.date != selectedDate { return false }
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            let started = QFXHelpers.isShowStarted(dateStr: s.date, timeStr: s.show_time, now: now)
            if statusFilter == "STARTED" && !started { return false }
            if statusFilter == "UPCOMING" && started { return false }
            if !q.isEmpty {
                let hay = "\(s.ss_id) \(s.date) \(s.city) \(s.cinema) \(s.hall) \(s.movie) \(s.show_time) \(s.format) \(s.channel_breakdown)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private func aggregateChannels(_ shows: [ShowRecord]) -> String {
        var counts: [String: Int] = [:]
        for s in shows {
            let map = s.channel_counts.isEmpty ? QFXHelpers.parseChannelBreakdownString(s.channel_breakdown) : s.channel_counts
            for (k, v) in map { counts[k, default: 0] += v }
        }
        return QFXHelpers.formatChannelBreakdown(counts)
    }

    struct AggStats {
        var shows = 0, sold = 0, bo = 0, onl = 0, cap = 0
        var gross = 0.0
    }

    private func aggregateMovies(_ shows: [ShowRecord]) -> [(key: String, value: AggStats)] {
        var map: [String: AggStats] = [:]
        for s in shows {
            var st = map[s.movie, default: AggStats()]
            st.shows += 1; st.sold += s.sold; st.bo += s.boxoffice_sold; st.onl += s.online_sold; st.cap += s.capacity; st.gross += s.gross_npr
            map[s.movie] = st
        }
        return map.sorted { $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.value.sold > $1.value.sold }
    }

    private func aggregateCities(_ shows: [ShowRecord]) -> [(key: String, value: AggStats)] {
        var map: [String: AggStats] = [:]
        for s in shows {
            var st = map[s.city, default: AggStats()]
            st.shows += 1; st.sold += s.sold; st.bo += s.boxoffice_sold; st.onl += s.online_sold; st.cap += s.capacity; st.gross += s.gross_npr
            map[s.city] = st
        }
        return map.sorted { $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.key < $1.key }
    }

    private func aggregateCinemas(_ shows: [ShowRecord]) -> [(key: String, cinema: String, city: String, stats: AggStats)] {
        var map: [String: (cinema: String, city: String, stats: AggStats)] = [:]
        for s in shows {
            let k = "\(s.city)|\(s.cinema)"
            var entry = map[k, default: (s.cinema, s.city, AggStats())]
            entry.stats.shows += 1; entry.stats.sold += s.sold; entry.stats.bo += s.boxoffice_sold; entry.stats.onl += s.online_sold; entry.stats.cap += s.capacity; entry.stats.gross += s.gross_npr
            map[k] = entry
        }
        return map.map { ($0.key, $0.value.cinema, $0.value.city, $0.value.stats) }
            .sorted { $0.stats.gross > $1.stats.gross }
    }

    private func groupedShowsByCinema(_ shows: [ShowRecord]) -> [(header: String, shows: [ShowRecord])] {
        let grouped = Dictionary(grouping: shows) { "\($0.cinema) (\($0.city))" }
        return grouped.keys.sorted().map { key in
            let list = grouped[key]!.sorted { a, b in
                if a.date != b.date { return a.date < b.date }
                let ha = QFXHelpers.hallSortKey(a.hall), hb = QFXHelpers.hallSortKey(b.hall)
                if ha != hb { return ha < hb }
                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
            }
            let sold = list.reduce(0) { $0 + $1.sold }
            let cap = list.reduce(0) { $0 + $1.capacity }
            let gross = list.reduce(0.0) { $0 + $1.gross_npr }
            let occ = cap > 0 ? Int((Double(sold) / Double(cap) * 100).rounded()) : 0
            return ("\(key) • \(QFXHelpers.fmtNp(sold))/\(QFXHelpers.fmtNp(cap)) (\(occ)%) • NPR \(QFXHelpers.fmtNp(gross))", list)
        }
    }

    private func copySummary(_ shows: [ShowRecord]) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100 : 0
        let onlPct = totalSold > 0 ? Double(totalONL) / Double(totalSold) * 100 : 0

        var lines = [
            "🎬 QFX Box Office (\(selectedDate) | City: \(selectedCity) | \(statusFilter))",
            "Total: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%) | BO: \(QFXHelpers.fmtNp(totalBO)) vs Online: \(QFXHelpers.fmtNp(totalONL)) (\(String(format: "%.1f", onlPct))%) | Gross: NPR \(QFXHelpers.fmtNp(totalGross))",
            ""
        ]
        for (idx, item) in aggregateMovies(shows).enumerated() {
            let m = item.value
            let ch = (m.bo > 0 || m.onl > 0) ? " [BO:\(QFXHelpers.fmtNp(m.bo)) / ONL:\(QFXHelpers.fmtNp(m.onl))]" : ""
            lines.append("\(idx + 1). \(item.key): \(QFXHelpers.fmtNp(m.sold)) tix\(ch) | NPR \(QFXHelpers.fmtNp(m.gross)) (\(m.shows) shows)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
    }
}

struct FilterChipLabel: View {
    let title: String
    let active: Bool
    var customColor: Color? = nil

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(customColor ?? (active ? Color(hex: "#1D4ED8") : Color(hex: "#1F2937")))
            .cornerRadius(8)
    }
}

struct AggRowView: View {
    let title: String
    let stats: DashboardView.AggStats

    var body: some View {
        let occ = stats.cap > 0 ? Double(stats.sold) / Double(stats.cap) * 100 : 0
        let tot = stats.bo + stats.onl
        let ch = tot > 0 ? " | BO:\(QFXHelpers.fmtNp(stats.bo)) ONL:\(QFXHelpers.fmtNp(stats.onl)) (\(Int((Double(stats.onl) / Double(tot) * 100).rounded()))%)" : ""
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color(hex: "#F3F4F6"))
            Text("NPR \(QFXHelpers.fmtNp(stats.gross))  |  \(QFXHelpers.fmtNp(stats.sold))/\(QFXHelpers.fmtNp(stats.cap)) (\(String(format: "%.1f", occ))%)\(ch)  |  \(stats.shows) shows")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#9CA3AF"))
        }
        .padding(.vertical, 2)
    }
}