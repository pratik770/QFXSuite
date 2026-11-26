import SwiftUI
import WebKit
import AudioToolbox

@MainActor
final class QFXWebSession: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published var isLoaded = false

    private static let jsFindToken = """
    (function() {
      const stores = [window.localStorage, window.sessionStorage];
      for (const store of stores) {
        if (!store) continue;
        for (let i = 0; i < store.length; i++) {
          const val = store.getItem(store.key(i)) || '';
          if (val.startsWith('eyJ') && val.split('.').length === 3) return val;
          try {
            const parsed = JSON.parse(val);
            for (const v of Object.values(parsed || {})) {
              if (typeof v === 'string' && v.startsWith('eyJ') && v.split('.').length === 3) return v;
            }
          } catch (e) {}
        }
      }
      return '';
    })();
    """

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 667), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
    }

    func ensureSessionReady() async {
        if !isLoaded {
            if let url = URL(string: "https://www.qfxcinemas.com/") {
                webView.load(URLRequest(url: url))
            }
            for _ in 0..<80 {
                if isLoaded { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            if let urlStr = webView.url?.absoluteString, urlStr.contains("qfxcinemas.com") {
                self.isLoaded = true
            }
        }
    }

    func extractToken() async -> String {
        let res = (try? await webView.evaluateJavaScript(Self.jsFindToken)) as? String ?? ""
        return res.isEmpty ? QFXConfig.defaultAuthToken : res
    }

    func fetchJSON(url: String, token: String, retries: Int = 3) async throws -> [String: Any] {
        var lastError: Error = URLError(.badServerResponse)

        for attempt in 1...retries {
            let reqId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let urlJSON = String(data: try JSONEncoder().encode(url), encoding: .utf8)!
            let tokenJSON = String(data: try JSONEncoder().encode(token), encoding: .utf8)!
            let reqJSON = String(data: try JSONEncoder().encode(reqId), encoding: .utf8)!

            let inject = """
            (function() {
              window.__qfxbResults = window.__qfxbResults || {};
              window.__qfxbErrors = window.__qfxbErrors || {};
              const reqId = \(reqJSON);
              delete window.__qfxbResults[reqId];
              delete window.__qfxbErrors[reqId];
              const headers = { 'Accept': 'application/json, text/plain, */*' };
              const auth = \(tokenJSON);
              if (auth) headers['Authorization'] = auth;
              fetch(\(urlJSON), { method: 'GET', headers: headers })
                .then(r => {
                  if (!r.ok) throw new Error('HTTP ' + r.status);
                  return r.text();
                })
                .then(txt => { window.__qfxbResults[reqId] = txt; })
                .catch(err => { window.__qfxbErrors[reqId] = String(err); });
            })();
            """
            _ = try? await webView.evaluateJavaScript(inject)

            for _ in 0..<75 {
                try await Task.sleep(nanoseconds: 150_000_000)
                if let err = (try? await webView.evaluateJavaScript("(window.__qfxbErrors && window.__qfxbErrors[\(reqJSON)]) || ''")) as? String, !err.isEmpty {
                    lastError = NSError(domain: "QFXAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: err])
                    break
                }
                if let body = (try? await webView.evaluateJavaScript("(window.__qfxbResults && window.__qfxbResults[\(reqJSON)]) || ''")) as? String, !body.isEmpty {
                    _ = try? await webView.evaluateJavaScript("delete window.__qfxbResults[\(reqJSON)];")
                    if let data = body.data(using: .utf8),
                       let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        return obj
                    }
                }
            }
            if attempt < retries {
                let delaySec = lastError.localizedDescription.contains("403") || lastError.localizedDescription.contains("429") ? 2.5 * Double(attempt) : 0.8 * Double(attempt)
                try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
            }
        }
        throw lastError
    }
}

@MainActor
final class QFXScraperEngine: ObservableObject {
    @Published var isScanning = false
    @Published var statusBanner = ""
    @Published var logs: [String] = []
    @Published var lastCompletedDate: String?

    let webSession = QFXWebSession()
    private var scanTask: Task<Void, Never>?

    func cancelScan() {
        scanTask?.cancel()
        isScanning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func runScan(targetDate: String, optimized: Bool, onComplete: @escaping (String) -> Void) {
        guard !isScanning else { return }
        isScanning = true
        logs.removeAll()
        let modeLabel = optimized ? "Optimized Scan" : "Full Scan"
        statusBanner = "⏳ \(modeLabel): Initializing QFX session..."
        UIApplication.shared.isIdleTimerDisabled = true

        scanTask = Task {
            let tStart = Date()
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                isScanning = false
            }

            let storage = QFXStorage.shared
            let savedShows = storage.loadDailyState(date: targetDate)
            var existingLayoutPaths = storage.indexSeatLayoutIDs(for: targetDate)
            var discoveredShows = savedShows
            var failedFetches: [String] = []
            var linkLogLines: [String] = []
            var newShowsCount = 0
            var fetchedLiveCount = 0

            appendLog("[QFXB] Initializing \(modeLabel) for \(targetDate) (cached: \(savedShows.count), seat files: \(existingLayoutPaths.count))...")

            await webSession.ensureSessionReady()
            let token = await webSession.extractToken()

            do {
                statusBanner = "📡 Fetching QFX cities & cinemas..."
                let cinemasPayload = try await webSession.fetchJSON(url: QFXConfig.cinemasURL, token: token)
                let cinemaRecords = cinemasPayload["Records"] as? [[String: Any]] ?? []

                var cities: [Int: String] = [:]
                for c in cinemaRecords {
                    if let cid = c["city_id"] as? Int {
                        cities[cid] = (c["city_name"] as? String) ?? "City_\(cid)"
                    }
                }

                let sortedCities = cities.sorted { $0.value < $1.value }
                appendLog("[QFXB] Scanning \(sortedCities.count) cities across \(cinemaRecords.count) cinemas (\(modeLabel))...")

                var sn = 0
                for (idx, (cityId, cityName)) in sortedCities.enumerated() {
                    if Task.isCancelled { return }
                    statusBanner = "🔎 [\(modeLabel)] City \(idx + 1)/\(sortedCities.count) (\(cityName))..."
                    try? await Task.sleep(nanoseconds: optimized ? 250_000_000 : 350_000_000)

                    let nsURL = "\(QFXConfig.nowShowingURL)?city_id=\(cityId)"
                    guard let nsPayload = try? await webSession.fetchJSON(url: nsURL, token: token) else {
                        failedFetches.append("now-showing city=\(cityName)")
                        continue
                    }

                    var movieList: [[String: Any]] = []
                    if let recDict = nsPayload["Records"] as? [String: Any], let dataArr = recDict["data"] as? [[String: Any]] {
                        movieList = dataArr
                    } else if let recArr = nsPayload["Records"] as? [[String: Any]] {
                        movieList = recArr
                    }

                    let movieIds = Array(Set(movieList.compactMap { $0["movie_id"] as? Int })).sorted()

                    for movieId in movieIds {
                        if Task.isCancelled { return }
                        try? await Task.sleep(nanoseconds: optimized ? 200_000_000 : 300_000_000)

                        let showsURL = "\(QFXConfig.movieShowsURL)/\(movieId)?fromDate=\(targetDate)&city_id=\(cityId)"
                        guard let showsPayload = try? await webSession.fetchJSON(url: showsURL, token: token) else {
                            failedFetches.append("movie-shows movie=\(movieId) city=\(cityName)")
                            continue
                        }

                        var showList: [[String: Any]] = []
                        if let recDict = showsPayload["Records"] as? [String: Any], let dataArr = recDict["data"] as? [[String: Any]] {
                            showList = dataArr
                        } else if let recArr = showsPayload["Records"] as? [[String: Any]] {
                            showList = recArr
                        }

                        for s in showList {
                            guard let ssIdVal = s["ss_id"] else { continue }
                            let sidKey = "\(ssIdVal)"
                            let startDate = String(((s["ss_start_date"] as? String) ?? targetDate).prefix(10))
                            guard startDate == targetDate else { continue }

                            let isNew = savedShows[sidKey] == nil
                            if isNew { newShowsCount += 1 }
                            let prev = discoveredShows[sidKey]

                            let booked = (s["booked_seats"] as? Int) ?? 0
                            let reserved = (s["reserved_seats"] as? Int) ?? 0
                            let apiSold = booked + reserved

                            let cinemaName = extractEnglishName(s, key: "cinema_name", fallback: (s["cine_name"] as? String) ?? prev?.cinema ?? "")
                            let hallName = QFXHelpers.normalizeHall((s["screen_name"] as? String) ?? prev?.hall ?? "Screen_\(s["screen_id"] ?? "")")
                            let movieTitle = ((s["movie_title"] as? String) ?? prev?.movie ?? "Movie_\(movieId)").trimmingCharacters(in: .whitespaces)
                            let showTime = (s["ss_start_show_time"] as? String) ?? prev?.show_time ?? ""
                            let cap = max((s["screen_total_seats"] as? Int) ?? 0, prev?.capacity ?? 0)
                            let sold = max(apiSold, prev?.sold ?? 0)

                            sn += 1
                            let entry = "(\(sn).)\(isNew ? " [NEW]" : "") (\(cityName)) (\(movieTitle)) (\(cinemaName)) (\(showTime)) (\(hallName)) (\(showsURL))"
                            linkLogLines.append(entry)
                            appendLog(entry)

                            discoveredShows[sidKey] = ShowRecord(
                                date: targetDate,
                                ss_id: sidKey,
                                is_new: isNew,
                                city: cityName,
                                cinema: cinemaName,
                                hall: hallName,
                                movie: movieTitle,
                                format: (s["mf_name"] as? String) ?? prev?.format ?? "",
                                show_time: showTime,
                                capacity: cap,
                                sold: sold,
                                boxoffice_sold: prev?.boxoffice_sold ?? 0,
                                online_sold: prev?.online_sold ?? 0,
                                other_sold: prev?.other_sold ?? 0,
                                boxoffice_gross: prev?.boxoffice_gross ?? 0,
                                online_gross: prev?.online_gross ?? 0,
                                channel_counts: prev?.channel_counts ?? [:],
                                channel_gross: prev?.channel_gross ?? [:],
                                channel_breakdown: prev?.channel_breakdown ?? "",
                                has_seat_snapshot: (existingLayoutPaths[sidKey] != nil) || (prev?.has_seat_snapshot ?? false),
                                snapshot_saved_at: prev?.snapshot_saved_at ?? "",
                                ticket_prices: prev?.ticket_prices ?? "",
                                gross_npr: prev?.gross_npr ?? 0,
                                net_npr: prev?.net_npr ?? 0,
                                occupancy_pct: cap > 0 ? (Double(sold) / Double(cap) * 1000).rounded() / 10 : 0,
                                discovery_url: showsURL
                            )
                        }
                    }
                }

                let orderedKeys = discoveredShows.keys.sorted { k1, k2 in
                    let a = discoveredShows[k1]!, b = discoveredShows[k2]!
                    return (a.city, a.cinema, a.hall, a.show_time) < (b.city, b.cinema, b.hall, b.show_time)
                }

                let scanNow = Date()
                var toFetch: [String] = []
                var skippedCount = 0

                for sidKey in orderedKeys {
                    let info = discoveredShows[sidKey]!
                    let hasValidCache = (existingLayoutPaths[sidKey] != nil) || info.has_seat_snapshot
                    if optimized && hasValidCache && QFXHelpers.isShowFinalized(dateStr: targetDate, timeStr: info.show_time, now: scanNow) {
                        skippedCount += 1
                    } else {
                        toFetch.append(sidKey)
                    }
                }

                appendLog("[QFXB] \(modeLabel): Batched fetch for \(toFetch.count)/\(orderedKeys.count) shows (\(skippedCount) cached skipped)...")

                let batchSize = QFXConfig.batchConcurrency
                var completedCount = 0
                for chunkStart in stride(from: 0, to: toFetch.count, by: batchSize) {
                    if Task.isCancelled { return }
                    let chunk = Array(toFetch[chunkStart..<min(chunkStart + batchSize, toFetch.count)])
                    let sampleCinema = discoveredShows[chunk[0]]?.cinema ?? ""
                    statusBanner = optimized
                        ? "⚡ Fetching \(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) (\(skippedCount) cached) • \(sampleCinema)"
                        : "🎟️ Seat plans \(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) • \(sampleCinema)"

                    await withTaskGroup(of: (String, [String: Any]?).self) { group in
                        for (offset, sidKey) in chunk.enumerated() {
                            group.addTask {
                                try? await Task.sleep(nanoseconds: UInt64(offset) * 120_000_000)
                                let url = "\(QFXConfig.seatLayoutURL)/\(sidKey)"
                                let payload = try? await self.webSession.fetchJSON(url: url, token: token)
                                return (sidKey, payload)
                            }
                        }

                        for await (sidKey, payload) in group {
                            completedCount += 1
                            guard var info = discoveredShows[sidKey] else { continue }
                            if let layoutPayload = payload {
                                if applySeatPlan(layoutPayload, to: &info) {
                                    fetchedLiveCount += 1
                                }
                            } else {
                                failedFetches.append("seat-layout ss_id=\(info.ss_id) (\(info.cinema) \(info.show_time))")
                            }
                            discoveredShows[sidKey] = info
                        }
                    }
                }

                statusBanner = "💾 Saving \(modeLabel) reports..."
                saveAllExports(targetDate: targetDate, showsDict: discoveredShows, linkLines: linkLogLines, existingPaths: &existingLayoutPaths)
                await storage.refreshCache(force: true)

                let elapsed = String(format: "%.1f", Date().timeIntervalSince(tStart))
                let totalSold = discoveredShows.values.reduce(0) { $0 + $1.sold }
                let totalCap = discoveredShows.values.reduce(0) { $0 + $1.capacity }
                appendLog("✅ [QFXB] \(modeLabel) complete in \(elapsed)s! (\(totalSold)/\(totalCap) tix, \(fetchedLiveCount) live, \(skippedCount) cached)")

                AudioServicesPlaySystemSound(1104)
                lastCompletedDate = targetDate
                onComplete(targetDate)

            } catch {
                appendLog("❌ Scan failed: \(error.localizedDescription)")
            }
        }
    }

    private func extractEnglishName(_ item: [String: Any], key: String, fallback: String) -> String {
        if let trList = item["translation_data"] as? [[String: Any]] {
            for tr in trList where (tr["iso_2"] as? String)?.uppercased() == "EN" {
                if let val = tr[key] as? String, !val.isEmpty {
                    return val.trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return ((item[key] as? String) ?? fallback).trimmingCharacters(in: .whitespaces)
    }

    private func applySeatPlan(_ payload: [String: Any], to info: inout ShowRecord) -> Bool {
        guard let records = payload["Records"] as? [[String: Any]] else { return false }
        let realSeats = records.filter { s in
            let name = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let srt = (s["srt_name"] as? String ?? "").lowercased()
            return !name.isEmpty && srt != "no seat"
        }
        guard !realSeats.isEmpty else { return false }

        var soldSeats = 0, boSold = 0, onlSold = 0, otherSold = 0
        var boGross = 0.0, onlGross = 0.0, grossNPR = 0.0, netNPR = 0.0
        var tierPrices: [String: Double] = [:]
        var chCounts: [String: Int] = [:]
        var chGross: [String: Double] = [:]
        var snapshot: [SeatItem] = []

        let isoNow = ISO8601DateFormatter().string(from: Date())

        for s in realSeats {
            let seatName = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let tier = (s["sst_seat_type"] as? String ?? "Standard").trimmingCharacters(in: .whitespaces)
            let posPrice = s["posSeatPrice"] as? [String: Any]
            let price = (s["seat_price"] as? Double) ?? Double("\(s["seat_price"] ?? "")") ?? (posPrice?["seat_price"] as? Double) ?? 0
            let net = (s["seat_net_price"] as? Double) ?? Double("\(s["seat_net_price"] ?? "")") ?? (posPrice?["seat_net_price"] as? Double) ?? 0
            if price > 0 { tierPrices[tier] = price }

            let stStr = "\(s["sl_seat_status"] ?? "0")".trimmingCharacters(in: .whitespaces)
            let isDone = (s["is_booking_done"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
            let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
            let isHold = !isSold && !["0", "", "available"].contains(stStr.lowercased())

            let rawCh = (s["booking_channel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let chId = s["booking_channel_id"] != nil ? "\(s["booking_channel_id"]!)" : nil
            let bCol = (s["booking_color"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let grp = isSold ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol) : "AVAILABLE"

            if isSold {
                soldSeats += 1
                grossNPR += price
                netNPR += net
                let label = rawCh.isEmpty ? "UNKNOWN" : rawCh
                chCounts[label, default: 0] += 1
                chGross[label, default: 0] += price

                if grp == "BOXOFFICE" {
                    boSold += 1; boGross += price
                } else if grp == "ONLINE" {
                    onlSold += 1; onlGross += price
                } else {
                    otherSold += 1
                }
            }

            let rowVal = (s["sl_row_num"] as? Int) ?? (s["sl_row_index"] as? Int)
            let colVal = (s["sl_col_num"] as? Int) ?? (s["sl_col_index"] as? Int)
            snapshot.append(SeatItem(
                seat: seatName, row: rowVal, col: colVal, tier: tier,
                price: price, net: net, sold: isSold, hold: isHold,
                status: stStr, channel: rawCh, channel_id: chId, group: grp
            ))
        }

        info.capacity = realSeats.count
        if soldSeats >= info.sold {
            info.sold = soldSeats
            info.gross_npr = (max(grossNPR, info.gross_npr) * 100).rounded() / 100
            info.net_npr = (max(netNPR, info.net_npr) * 100).rounded() / 100
        }
        if !chCounts.isEmpty {
            info.boxoffice_sold = max(boSold, info.boxoffice_sold)
            info.online_sold = max(onlSold, info.online_sold)
            info.other_sold = max(otherSold, info.other_sold)
            info.boxoffice_gross = max(boGross, info.boxoffice_gross)
            info.online_gross = max(onlGross, info.online_gross)
            info.channel_counts = chCounts
            info.channel_gross = chGross
            info.channel_breakdown = QFXHelpers.formatChannelBreakdown(chCounts)
        }
        info.transient_snapshot = snapshot
        info.has_seat_snapshot = true
        info.snapshot_saved_at = isoNow
        if !tierPrices.isEmpty {
            info.ticket_prices = tierPrices.map { "\($0.key): \(Int($0.value))" }.joined(separator: ", ")
        }
        info.occupancy_pct = info.capacity > 0 ? (Double(info.sold) / Double(info.capacity) * 1000).rounded() / 10 : 0
        return true
    }

    private func saveAllExports(targetDate: String, showsDict: [String: ShowRecord], linkLines: [String], existingPaths: inout [String: URL]) {
        let storage = QFXStorage.shared

        for (sidKey, show) in showsDict {
            if let snap = show.transient_snapshot, !snap.isEmpty {
                let targetFile = storage.seatLayoutURL(for: show)
                if let old = existingPaths[sidKey], old.path != targetFile.path {
                    try? FileManager.default.removeItem(at: old)
                }
                let filePayload = SeatLayoutFile(
                    ss_id: show.ss_id, date: show.date, city: show.city, cinema: show.cinema,
                    hall: show.hall, movie: show.movie, format: show.format, show_time: show.show_time,
                    capacity: show.capacity, sold: show.sold, boxoffice_sold: show.boxoffice_sold,
                    online_sold: show.online_sold, gross_npr: show.gross_npr, net_npr: show.net_npr,
                    channel_counts: show.channel_counts, channel_breakdown: show.channel_breakdown,
                    snapshot_saved_at: show.snapshot_saved_at, seat_snapshot: snap
                )
                try? storage.atomicWriteJSON(filePayload, to: targetFile)
                existingPaths[sidKey] = targetFile
            }
        }

        let stateURL = storage.exportURL(category: "state", filename: "qfxb_state_\(targetDate).json")
        try? storage.atomicWriteJSON(showsDict, to: stateURL)

        let linksURL = storage.exportURL(category: "links", filename: "qfxb_links_\(targetDate).txt")
        try? storage.atomicWriteText(linkLines.joined(separator: "\n"), to: linksURL)

        let sortedShows = showsDict.values.sorted { ($0.city, $0.cinema, $0.hall, $0.show_time) < ($1.city, $1.cinema, $1.hall, $1.show_time) }
        var showsCSV = "date,ss_id,is_new,city,cinema,hall,movie,format,show_time,ticket_prices,sold,boxoffice_sold,online_sold,channel_breakdown,capacity,occupancy_pct,gross_npr,net_npr\n"
        for r in sortedShows {
            let row = [
                r.date, r.ss_id, "\(r.is_new)", csvEsc(r.city), csvEsc(r.cinema), csvEsc(r.hall),
                csvEsc(r.movie), csvEsc(r.format), csvEsc(r.show_time), csvEsc(r.ticket_prices),
                "\(r.sold)", "\(r.boxoffice_sold)", "\(r.online_sold)", csvEsc(r.channel_breakdown),
                "\(r.capacity)", "\(r.occupancy_pct)", "\(r.gross_npr)", "\(r.net_npr)"
            ].joined(separator: ",")
            showsCSV += row + "\n"
        }
        try? storage.atomicWriteText(showsCSV, to: storage.exportURL(category: "shows", filename: "qfxb_shows_\(targetDate).csv"))

        struct HallAgg { var shows = 0, sold = 0, bo = 0, onl = 0, cap = 0; var gross = 0.0, net = 0.0 }
        var hallStats: [String: (city: String, cinema: String, hall: String, st: HallAgg)] = [:]
        for r in sortedShows {
            let k = "\(r.city)|\(r.cinema)|\(r.hall)"
            var entry = hallStats[k, default: (r.city, r.cinema, r.hall, HallAgg())]
            entry.st.shows += 1; entry.st.sold += r.sold; entry.st.bo += r.boxoffice_sold
            entry.st.onl += r.online_sold; entry.st.cap += r.capacity; entry.st.gross += r.gross_npr; entry.st.net += r.net_npr
            hallStats[k] = entry
        }
        var summaryCSV = "Date,City,Cinema,Hall,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        for k in hallStats.keys.sorted() {
            let e = hallStats[k]!
            let occ = e.st.cap > 0 ? String(format: "%.2f", Double(e.st.sold) / Double(e.st.cap) * 100) : "0.0"
            summaryCSV += [targetDate, csvEsc(e.city), csvEsc(e.cinema), csvEsc(e.hall), "\(e.st.shows)", "\(e.st.sold)", "\(e.st.bo)", "\(e.st.onl)", "\(e.st.cap)", occ, String(format: "%.2f", e.st.gross), String(format: "%.2f", e.st.net)].joined(separator: ",") + "\n"
        }
        try? storage.atomicWriteText(summaryCSV, to: storage.exportURL(category: "summary", filename: "qfxb_summary_\(targetDate).csv"))

        var movieStats: [String: HallAgg] = [:]
        for r in sortedShows {
            var st = movieStats[r.movie, default: HallAgg()]
            st.shows += 1; st.sold += r.sold; st.bo += r.boxoffice_sold; st.onl += r.online_sold
            st.cap += r.capacity; st.gross += r.gross_npr; st.net += r.net_npr
            movieStats[r.movie] = st
        }
        let rankedMovies = movieStats.sorted { $0.value.gross != $1.value.gross ? $0.value.gross > $1.value.gross : $0.value.sold > $1.value.sold }
        var moviesCSV = "Date,Rank,Movie,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        for (idx, (title, mv)) in rankedMovies.enumerated() {
            let occ = mv.cap > 0 ? String(format: "%.2f", Double(mv.sold) / Double(mv.cap) * 100) : "0.0"
            moviesCSV += [targetDate, "\(idx + 1)", csvEsc(title), "\(mv.shows)", "\(mv.sold)", "\(mv.bo)", "\(mv.onl)", "\(mv.cap)", occ, String(format: "%.2f", mv.gross), String(format: "%.2f", mv.net)].joined(separator: ",") + "\n"
        }
        try? storage.atomicWriteText(moviesCSV, to: storage.exportURL(category: "movies", filename: "qfxb_movies_\(targetDate).csv"))

        var cmcCSV = "Date,City,City_Total_Tickets,City_Total_Gross_NPR,Movie,Movie_City_Tickets,Movie_City_Gross_NPR,Cinema,Shows,Tickets_Sold,BoxOffice_Sold,Online_Sold,Total_Capacity,Occupancy_Pct,Gross_NPR,Net_NPR\n"
        let byCity = Dictionary(grouping: sortedShows) { $0.city }
        for (cityName, cityRows) in byCity.sorted(by: { $0.value.reduce(0) { $0 + $1.gross_npr } > $1.value.reduce(0) { $0 + $1.gross_npr } }) {
            let cSold = cityRows.reduce(0) { $0 + $1.sold }
            let cGross = cityRows.reduce(0.0) { $0 + $1.gross_npr }
            let byMovie = Dictionary(grouping: cityRows) { $0.movie }
            for (movieName, movieRows) in byMovie.sorted(by: { $0.value.reduce(0) { $0 + $1.gross_npr } > $1.value.reduce(0) { $0 + $1.gross_npr } }) {
                let mSold = movieRows.reduce(0) { $0 + $1.sold }
                let mGross = movieRows.reduce(0.0) { $0 + $1.gross_npr }
                let byCinema = Dictionary(grouping: movieRows) { $0.cinema }
                for (cinemaName, cinRows) in byCinema.sorted(by: { $0.value.reduce(0) { $0 + $1.gross_npr } > $1.value.reduce(0) { $0 + $1.gross_npr } }) {
                    let cinSold = cinRows.reduce(0) { $0 + $1.sold }
                    let cinBO = cinRows.reduce(0) { $0 + $1.boxoffice_sold }
                    let cinONL = cinRows.reduce(0) { $0 + $1.online_sold }
                    let cinCap = cinRows.reduce(0) { $0 + $1.capacity }
                    let cinGross = cinRows.reduce(0.0) { $0 + $1.gross_npr }
                    let cinNet = cinRows.reduce(0.0) { $0 + $1.net_npr }
                    let occ = cinCap > 0 ? String(format: "%.2f", Double(cinSold) / Double(cinCap) * 100) : "0.0"
                    cmcCSV += [
                        targetDate, csvEsc(cityName), "\(cSold)", String(format: "%.2f", cGross),
                        csvEsc(movieName), "\(mSold)", String(format: "%.2f", mGross),
                        csvEsc(cinemaName), "\(cinRows.count)", "\(cinSold)", "\(cinBO)", "\(cinONL)",
                        "\(cinCap)", occ, String(format: "%.2f", cinGross), String(format: "%.2f", cinNet)
                    ].joined(separator: ",") + "\n"
                }
            }
        }
        try? storage.atomicWriteText(cmcCSV, to: storage.exportURL(category: "city_movie_cinema", filename: "qfxb_city_movie_cinema_\(targetDate).csv"))
    }

    private func csvEsc(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 250 { logs.removeFirst(logs.count - 250) }
    }
}