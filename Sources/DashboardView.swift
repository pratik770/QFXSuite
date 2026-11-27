import SwiftUI

struct DashboardView: View {
    let initialDate: String
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var selectedDate: String
    @State private var selectedCity: String = "ALL"
    @State private var selectedCinema: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var selectedStatus: String = "ALL"
    @State private var searchText: String = ""
    @State private var sortMode: Int = 0 // 0=Time, 1=Gross, 2=Occ%, 3=Sold
    @State private var showCalendar = false
    @State private var showCopyPicker = false
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var copiedBanner = false
    @State private var isImporting = false
    @State private var importAlertMsg: String?

    init(initialDate: String, onSelectShow: @escaping (ShowRecord) -> Void) {
        self.initialDate = initialDate
        self.onSelectShow = onSelectShow
        _selectedDate = State(initialValue: initialDate)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                let shows = filteredShows()
                let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
                let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
                let totalSold = shows.reduce(0) { $0 + $1.sold }
                let totalCap = shows.reduce(0) { $0 + $1.capacity }
                let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
                let totalONL = shows.reduce(0) { $0 + $1.online_sold }
                let occ = totalCap > 0 ? (Double(totalSold) / Double(totalCap)) * 100.0 : 0.0

                // Top KPI Summary Card
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("📅 \(selectedDate)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))
                        Spacer()
                        Button("📅 Cal") {
                            Task {
                                await storage.refreshCache()
                                showCalendar = true
                            }
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#2563EB"))
                        .cornerRadius(6)

                        Button("Reload") {
                            Task { await storage.refreshCache(force: true) }
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(6)

                        Button(copiedBanner ? "Copied!" : "Copy") {
                            copySummary(shows: shows)
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(6)

                        Button("CSV") {
                            exportCSV(shows: shows)
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#059669"))
                        .cornerRadius(6)
                    }

                    Text("Gross: NPR \(QFXHelpers.fmtNp(totalGross))  |  Net: NPR \(QFXHelpers.fmtNp(totalNet))")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: "#34D399"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text("Shows: \(shows.count)  •  Tickets: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)  •  BO: \(QFXHelpers.fmtNp(totalBO)) | ONL: \(QFXHelpers.fmtNp(totalONL))")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(10)
                .background(Color(hex: "#131926"))
                .cornerRadius(10)

                // Search & Sort Row with Clear (X) Button
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9CA3AF"))

                        TextField("Search movie, cinema, hall, ID...", text: $searchText)
                            .font(.system(size: 12))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)

                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(8)

                    Picker("Sort", selection: $sortMode) {
                        Text("Time").tag(0)
                        Text("Gross").tag(1)
                        Text("Occ%").tag(2)
                        Text("Sold").tag(3)
                    }
                    .pickerStyle(.menu)
                    .frame(height: 32)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
                }

                // Filter Pills Row
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Menu {
                            Button("City: ALL") { selectedCity = "ALL"; selectedCinema = "ALL" }
                            ForEach(distinctValues(for: \.city), id: \.self) { c in
                                Button(c) { selectedCity = c; selectedCinema = "ALL" }
                            }
                        } label: {
                            FilterChip(title: selectedCity == "ALL" ? "City: ALL" : selectedCity, active: selectedCity != "ALL")
                        }

                        Menu {
                            Button("Cinema: ALL") { selectedCinema = "ALL" }
                            ForEach(distinctCinemas(), id: \.self) { cin in
                                Button(cin) { selectedCinema = cin }
                            }
                        } label: {
                            FilterChip(title: selectedCinema == "ALL" ? "Cinema: ALL" : selectedCinema, active: selectedCinema != "ALL")
                        }

                        Menu {
                            Button("Movie: ALL") { selectedMovie = "ALL" }
                            ForEach(distinctValues(for: \.movie), id: \.self) { m in
                                Button(m) { selectedMovie = m }
                            }
                        } label: {
                            FilterChip(title: selectedMovie == "ALL" ? "Movie: ALL" : selectedMovie, active: selectedMovie != "ALL")
                        }

                        Menu {
                            ForEach(["ALL", "Running/Done", "Upcoming"], id: \.self) { st in
                                Button("Status: \(st)") { selectedStatus = st }
                            }
                        } label: {
                            FilterChip(title: selectedStatus == "ALL" ? "Status: ALL" : selectedStatus, active: selectedStatus != "ALL")
                        }

                        if selectedCity != "ALL" || selectedCinema != "ALL" || selectedMovie != "ALL" || selectedStatus != "ALL" || !searchText.isEmpty {
                            Button {
                                selectedCity = "ALL"
                                selectedCinema = "ALL"
                                selectedMovie = "ALL"
                                selectedStatus = "ALL"
                                searchText = ""
                            } label: {
                                Text("✕ Clear")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color(hex: "#FCA5A5"))
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(Color(hex: "#3F1D24"))
                                    .cornerRadius(7)
                            }
                        }
                    }
                }

                // Shows List
                if shows.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Text("No cached shows found for \(selectedDate).")
                            .font(.system(size: 13))
                            .foregroundColor(Color(hex: "#9CA3AF"))

                        Button("📄 Pick JSON/ZIP Files to Import") {
                            showCopyPicker = true
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Color(hex: "#2563EB"))
                        .cornerRadius(9)
                    }
                    Spacer()
                } else {
                    List(shows) { show in
                        Button {
                            onSelectShow(show)
                        } label: {
                            ShowRowCard(show: show)
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                        .listRowInsets(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            if isImporting {
                Color.black.opacity(0.65).ignoresSafeArea()
                ProgressView("Importing QFX data...")
                    .padding(22)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("QFX Dashboard")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCalendar) {
            CalendarModalView(selectedDate: $selectedDate, cachedDates: storage.availableDates)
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
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareActivitySheet(items: shareItems)
        }
        .alert("QFX Dashboard", isPresented: Binding(
            get: { importAlertMsg != nil },
            set: { if !$0 { importAlertMsg = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importAlertMsg ?? "")
        }
        .task {
            await storage.refreshCache()
            if !storage.availableDates.contains(selectedDate), let latest = storage.availableDates.sorted(by: >).first {
                selectedDate = latest
            }
        }
    }

    static func checkShowStarted(dateStr: String, timeStr: String) -> Bool {
        let today = QFXHelpers.todayString()
        if dateStr < today { return true }
        if dateStr > today { return false }
        let cal = Calendar.current
        let now = Date()
        let nowMins = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        return nowMins >= QFXHelpers.parseTimeMinutes(timeStr)
    }

    private func dateShows() -> [ShowRecord] {
        storage.cachedShowsList.filter { $0.date == selectedDate }
    }

    private func distinctValues(for kp: KeyPath<ShowRecord, String>) -> [String] {
        Array(Set(dateShows().map { $0[keyPath: kp] }.filter { !$0.isEmpty })).sorted()
    }

    private func distinctCinemas() -> [String] {
        let base = selectedCity == "ALL" ? dateShows() : dateShows().filter { $0.city == selectedCity }
        return Array(Set(base.map(\.cinema).filter { !$0.isEmpty })).sorted()
    }

    private func filteredShows() -> [ShowRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = dateShows().filter { s in
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedCinema != "ALL" && s.cinema != selectedCinema { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            if selectedStatus == "Running/Done" && !Self.checkShowStarted(dateStr: s.date, timeStr: s.show_time) { return false }
            if selectedStatus == "Upcoming" && Self.checkShowStarted(dateStr: s.date, timeStr: s.show_time) { return false }
            if !q.isEmpty {
                let hay = "\(s.movie) \(s.cinema) \(s.hall) \(s.city) \(s.ss_id)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }

        return filtered.sorted { a, b in
            switch sortMode {
            case 1: return a.gross_npr > b.gross_npr
            case 2: return a.occupancy_pct > b.occupancy_pct
            case 3: return a.sold > b.sold
            default:
                if a.cinema != b.cinema { return a.cinema < b.cinema }
                let ha = QFXHelpers.hallSortKey(a.hall), hb = QFXHelpers.hallSortKey(b.hall)
                if ha != hb { return ha < hb }
                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
            }
        }
    }

    private func copySummary(shows: [ShowRecord]) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100.0 : 0.0
        var lines = [
            "🎬 QFX Box Office (\(selectedDate))",
            "Shows: \(shows.count) | Sold: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)",
            "Gross: NPR \(QFXHelpers.fmtNp(totalGross))",
            ""
        ]
        for s in shows {
            lines.append("• \(s.cinema) | \(s.hall) | \(s.show_time) | \(s.movie): \(s.sold)/\(s.capacity) (NPR \(QFXHelpers.fmtNp(s.gross_npr)))")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedBanner = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedBanner = false
        }
    }

    private func exportCSV(shows: [ShowRecord]) {
        var rows = ["date,city,cinema,hall,movie,show_time,ss_id,sold,capacity,occupancy_pct,gross_npr,net_npr,bo_sold,onl_sold"]
        for s in shows {
            let safeMovie = "\"\(s.movie.replacingOccurrences(of: "\"", with: "\"\""))\""
            rows.append("\(s.date),\(s.city),\(s.cinema),\(s.hall),\(safeMovie),\(s.show_time),\(s.ss_id),\(s.sold),\(s.capacity),\(String(format: "%.1f", s.occupancy_pct)),\(Int(s.gross_npr)),\(Int(s.net_npr)),\(s.boxoffice_sold),\(s.online_sold)")
        }
        let csvURL = FileManager.default.temporaryDirectory.appendingPathComponent("qfx_dashboard_\(selectedDate).csv")
        try? rows.joined(separator: "\n").data(using: .utf8)?.write(to: csvURL)
        shareItems = [csvURL]
        showShareSheet = true
    }
}

struct FilterChip: View {
    let title: String
    let active: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(active ? Color(hex: "#1D4ED8") : Color(hex: "#161B26"))
            .cornerRadius(7)
    }
}

struct ShowRowCard: View {
    let show: ShowRecord

    var body: some View {
        let started = DashboardView.checkShowStarted(dateStr: show.date, timeStr: show.show_time)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(started ? "✅" : "⏳") \(show.cinema) • \(show.hall) • \(show.show_time)")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))
                Spacer()
                if show.has_seat_snapshot {
                    Text("SNAP")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(hex: "#065F46"))
                        .cornerRadius(4)
                }
            }

            Text(show.movie)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)

            HStack {
                Text("\(QFXHelpers.fmtNp(show.sold))/\(QFXHelpers.fmtNp(show.capacity)) (\(String(format: "%.1f", show.occupancy_pct))%) • BO:\(show.boxoffice_sold) ONL:\(show.online_sold)")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                Spacer()
                Text("NPR \(QFXHelpers.fmtNp(show.gross_npr))")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(Color(hex: "#34D399"))
            }
        }
        .padding(.vertical, 3)
    }
}