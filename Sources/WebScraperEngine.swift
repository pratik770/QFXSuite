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
    nonisolated static let lowestValidSSID = 106_533
    nonisolated static let defaultConsecutiveEmptyLimit = 5
    nonisolated static let scanCheckpointInterval = 5_000

    struct ScanCheckpointInfo {
        let scannedCount: Int
        let currentSSID: Int
        let highestFoundSSID: Int
        let foundCount: Int
        let etaDescription: String
    }

    enum ScanCheckpointDecision {
        case continueScan
        case newStartPoint(Int)
        case stop
    }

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

    static func expandDateRange(start: String, end: String) -> [String] {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"

        guard let d1 = df.date(from: String(start.prefix(10))) else {
            return start.count == 10 ? [start] : [QFXHelpers.todayString()]
        }
        guard let d2 = df.date(from: String(end.prefix(10))) else {
            return [df.string(from: d1)]
        }

        let low = min(d1, d2)
        let high = max(d1, d2)
        let cal = Calendar.current
        var dates: [String] = []
        var cursor = low
        var safety = 0
        while cursor <= high && safety < 366 {
            dates.append(df.string(from: cursor))
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
            safety += 1
        }
        return dates.isEmpty ? [df.string(from: low)] : dates
    }

    static func parseSSIDInput(_ raw: String) -> [Int] {
        var orderedUnique: [Int] = []
        var seen = Set<Int>()

        let tokens = raw
            .replacingOccurrences(of: "\n", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for token in tokens {
            let cleaned = token
                .replacingOccurrences(of: "–", with: "-")
                .replacingOccurrences(of: "—", with: "-")
                .replacingOccurrences(of: "..", with: "-")

            if cleaned.contains("-") {
                let parts = cleaned.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]), start > 0, end > 0 {
                    if start <= end {
                        for id in start...end where !seen.contains(id) {
                            seen.insert(id)
                            orderedUnique.append(id)
                        }
                    } else {
                        for id in stride(from: start, through: end, by: -1) where !seen.contains(id) {
                            seen.insert(id)
                            orderedUnique.append(id)
                        }
                    }
                }
            } else if let single = Int(cleaned), single > 0, !seen.contains(single) {
                seen.insert(single)
                orderedUnique.append(single)
            }
        }
        return orderedUnique
    }

    private func fetchAndSyncCinemaDirectory(token: String) async -> (records: [[String: Any]], lookup: [String: (name: String, city: String)]) {
        var cinemaLookup: [String: (name: String, city: String)] = [:]
        var canonicalEntries: [CanonicalCinema] = []
        var rawRecords: [[String: Any]] = []

        if let cinemasPayload = try? await webSession.fetchJSON(url: QFXConfig.cinemasURL, token: token),
           let cinemaRecords = cinemasPayload["Records"] as? [[String: Any]] {
            rawRecords = cinemaRecords
            for c in cinemaRecords {
                let cid = c["cinema_id"] != nil ? "\(c["cinema_id"]!)".trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let cname = extractEnglishName(c, key: "cinema_name", fallback: (c["cine_name"] as? String) ?? "")
                let city = ((c["city_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !cid.isEmpty && !cname.isEmpty {
                    cinemaLookup[cid] = (cname, city)
                    canonicalEntries.append(CanonicalCinema(cinema_id: cid, name: cname, city: city))
                }
            }
            QFXStorage.shared.updateCinemaDirectory(canonicalEntries)
        }
        return (rawRecords, cinemaLookup)
    }

    // MARK: - Scan by SSID (Fixed List / Range)
    func runSSIDScan(
        ssids: [Int],
        skipCached: Bool = true,
        fallbackDate: String,
        onComplete: @escaping (String?) -> Void
    ) {
        guard !isScanning, !ssids.isEmpty else { return }
        isScanning = true
        logs.removeAll()
        statusBanner = "⏳ SSID Scan: Initializing QFX session..."
        UIApplication.shared.isIdleTimerDisabled = true

        scanTask = Task {
            let tStart = Date()
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                isScanning = false
            }

            let storage = QFXStorage.shared
            await storage.refreshCache()

            var allExistingLayoutPaths = storage.allCachedSeatLayoutIDs()
            var cachedShowBySSID: [String: ShowRecord] = [:]
            for rec in storage.cachedShowsList {
                cachedShowBySSID[rec.ss_id] = rec
            }

            var toFetch: [String] = []
            var preExistingSet = Set<String>()
            var skippedCount = 0
            var loggedCachedLines = 0
            let maxCachedLogLines = 50

            for idInt in ssids {
                let sidKey = String(idInt)
                let isAlreadyCached = (allExistingLayoutPaths[sidKey] != nil) || (cachedShowBySSID[sidKey]?.has_seat_snapshot == true)
                if isAlreadyCached {
                    preExistingSet.insert(sidKey)
                }

                if skipCached && isAlreadyCached {
                    skippedCount += 1
                    if loggedCachedLines < maxCachedLogLines {
                        if let cachedRec = cachedShowBySSID[sidKey] {
                            appendLog("⏭️ [CACHED] SSID \(sidKey) • [\(cachedRec.date)] \(cachedRec.cinema) • \(cachedRec.show_time) — \(cachedRec.movie)")
                        } else {
                            appendLog("⏭️ [CACHED] SSID \(sidKey) (already saved on disk)")
                        }
                        loggedCachedLines += 1
                    }
                } else {
                    toFetch.append(sidKey)
                }
            }

            if skippedCount > maxCachedLogLines {
                appendLog("⏭️ [CACHED] ...and \(skippedCount - maxCachedLogLines) more cached SSID(s) skipped")
            }

            let rangeDesc = ssids.count == 1 ? "SSID \(ssids[0])" : "\(ssids.count) SSIDs (\(ssids.first!) → \(ssids.last!))"
            appendLog("[SSID-SCAN] \(rangeDesc) | To fetch: \(toFetch.count) | [CACHED] skipped: \(skippedCount)")

            if toFetch.isEmpty {
                statusBanner = "✅ All \(skippedCount) SSIDs are [CACHED]!"
                appendLog("✅ [SSID-SCAN] Nothing new to fetch — all \(skippedCount) SSIDs are already [CACHED].")
                AudioServicesPlaySystemSound(1104)
                let latestCachedDate = ssids.reversed().compactMap { cachedShowBySSID[String($0)]?.date }.first
                onComplete(latestCachedDate)
                return
            }

            await webSession.ensureSessionReady()
            let token = await webSession.extractToken()

            let (_, cinemaLookup) = await fetchAndSyncCinemaDirectory(token: token)

            var newSavedCount = 0
            var updatedCachedCount = 0
            var emptyOrMissingCount = 0
            var touchedDates = Set<String>()
            var stateCacheByDate: [String: [String: ShowRecord]] = [:]

            let batchSize = QFXConfig.batchConcurrency
            var completedCount = 0

            for chunkStart in stride(from: 0, to: toFetch.count, by: batchSize) {
                if Task.isCancelled { return }
                let chunk = Array(toFetch[chunkStart..<min(chunkStart + batchSize, toFetch.count)])
                statusBanner = "🎯 SSID \(chunk.first ?? "") • \(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) (\(newSavedCount) new, \(skippedCount) cached)"

                await withTaskGroup(of: (String, [String: Any]?, [String: Any]?).self) { group in
                    for (offset, sidKey) in chunk.enumerated() {
                        group.addTask {
                            try? await Task.sleep(nanoseconds: UInt64(offset) * 120_000_000)
                            let layoutURL = "\(QFXConfig.seatLayoutURL)/\(sidKey)"
                            let detailsURL = "\(QFXConfig.scheduleDetailsURL)/\(sidKey)"
                            async let layoutTask = try? self.webSession.fetchJSON(url: layoutURL, token: token)
                            async let detailsTask = try? self.webSession.fetchJSON(url: detailsURL, token: token)
                            let (layoutPayload, detailsPayload) = await (layoutTask, detailsTask)
                            return (sidKey, layoutPayload, detailsPayload)
                        }
                    }

                    for await (sidKey, rawLayout, rawDetails) in group {
                        completedCount += 1
                        let wasCached = preExistingSet.contains(sidKey)

                        guard let layoutObj = unwrapPayload(rawLayout),
                              let records = layoutObj["Records"] as? [[String: Any]],
                              !records.isEmpty else {
                            emptyOrMissingCount += 1
                            let prefix = wasCached ? "[CACHED • EMPTY]" : "[EMPTY]"
                            appendLog("⚪ [\(completedCount)/\(toFetch.count)] \(prefix) SSID \(sidKey): No seat records")
                            continue
                        }

                        let detailsObj = unwrapPayload(rawDetails)
                        let prev = cachedShowBySSID[sidKey]

                        var record = buildShowRecordFromSSID(
                            ssId: sidKey,
                            layoutPayload: layoutObj,
                            detailsPayload: detailsObj,
                            existingRecord: prev,
                            wasCached: wasCached,
                            cinemaLookup: cinemaLookup,
                            fallbackDate: fallbackDate
                        )

                        if applySeatPlan(layoutObj, to: &record) {
                            record = storage.normalizeShowRecord(record)
                            let showDate = record.date.isEmpty ? fallbackDate : record.date
                            record.date = showDate
                            touchedDates.insert(showDate)

                            if wasCached {
                                updatedCachedCount += 1
                            } else {
                                newSavedCount += 1
                            }

                            if let snap = record.transient_snapshot, !snap.isEmpty {
                                let targetFile = storage.seatLayoutURL(for: record)
                                if let old = allExistingLayoutPaths[sidKey], old.path != targetFile.path {
                                    try? FileManager.default.removeItem(at: old)
                                }
                                let filePayload = storage.buildDeduplicatedSeatLayoutFile(for: record, snapshot: snap)
                                try? storage.atomicWriteJSON(filePayload, to: targetFile)
                                allExistingLayoutPaths[sidKey] = targetFile
                            }

                            if stateCacheByDate[showDate] == nil {
                                stateCacheByDate[showDate] = storage.loadDailyState(date: showDate)
                            }
                            stateCacheByDate[showDate]?[sidKey] = record

                            let statusTag = wasCached ? "♻️ [CACHED • UPDATED]" : "🆕 [NEW]"
                            appendLog("\(statusTag) [\(completedCount)/\(toFetch.count)] SSID \(sidKey) • [\(showDate)] \(record.cinema) • \(record.hall) • \(record.show_time) — \(record.movie) (\(record.sold)/\(record.capacity), NPR \(QFXHelpers.fmtNp(record.gross_npr)))")
                        } else {
                            emptyOrMissingCount += 1
                            appendLog("⚪ [\(completedCount)/\(toFetch.count)] [EMPTY] SSID \(sidKey): No valid seats")
                        }
                    }
                }
            }

            if !touchedDates.isEmpty {
                statusBanner = "💾 Saving \(touchedDates.count) date(s) to state & CSVs..."
                for d in touchedDates.sorted() {
                    if let dayDict = stateCacheByDate[d] {
                        let stateURL = storage.exportURL(category: "state", filename: "qfxb_state_\(d).json")
                        try? storage.atomicWriteJSON(dayDict, to: stateURL)
                        storage.regenerateDailyCSVs(targetDate: d, showsDict: dayDict)
                    }
                }
                storage.invalidateLocalIndex()
                await storage.refreshCache(force: true)
            }

            let elapsed = String(format: "%.1f", Date().timeIntervalSince(tStart))
            let updatedPart = updatedCachedCount > 0 ? " • [CACHED UPDATED]: \(updatedCachedCount)" : ""
            appendLog("🏁 [SSID-SCAN] Done in \(elapsed)s! [NEW]: \(newSavedCount) • [CACHED SKIPPED]: \(skippedCount)\(updatedPart) • Empty/Missing: \(emptyOrMissingCount)")

            AudioServicesPlaySystemSound(1104)
            let targetNavDate = touchedDates.sorted(by: >).first
                ?? ssids.reversed().compactMap { cachedShowBySSID[String($0)]?.date }.first
            if let navDate = targetNavDate {
                lastCompletedDate = navDate
            }
            onComplete(targetNavDate)
        }
    }

    // MARK: - Scan by SSID Till End (Clamp 106,533 • Stop on N Empties • 5,000 Checkpoint ETA)
    func runSSIDScanTillEnd(
        requestedStartSSID: Int,
        maxConsecutiveEmpty: Int = QFXScraperEngine.defaultConsecutiveEmptyLimit,
        skipCached: Bool = true,
        fallbackDate: String,
        onNotice: @escaping @MainActor (String) -> Void,
        onCheckpoint: @escaping @MainActor (ScanCheckpointInfo) async -> ScanCheckpointDecision,
        onComplete: @escaping @MainActor (String?) -> Void
    ) {
        guard !isScanning else { return }
        isScanning = true
        logs.removeAll()
        statusBanner = "⏳ SSID Till-End: Initializing QFX session..."
        UIApplication.shared.isIdleTimerDisabled = true

        scanTask = Task {
            let tStart = Date()
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                isScanning = false
            }

            let storage = QFXStorage.shared
            var cursor = requestedStartSSID
            if cursor < Self.lowestValidSSID {
                let msg = "Start point \(requestedStartSSID) is below lowest known SSID (\(Self.lowestValidSSID)). Shifted start point to \(Self.lowestValidSSID)."
                cursor = Self.lowestValidSSID
                appendLog("⚠️ [SSID-TILL-END] \(msg)")
                onNotice(msg)
            }

            await storage.refreshCache()

            var allExistingLayoutPaths = storage.allCachedSeatLayoutIDs()
            var cachedShowBySSID: [String: ShowRecord] = [:]
            for rec in storage.cachedShowsList {
                cachedShowBySSID[rec.ss_id] = rec
            }

            await webSession.ensureSessionReady()
            let token = await webSession.extractToken()
            let (_, cinemaLookup) = await fetchAndSyncCinemaDirectory(token: token)

            let stopThreshold = max(1, maxConsecutiveEmpty)
            let batchSize = QFXConfig.batchConcurrency
            var consecutiveEmpty = 0
            var scannedCount = 0
            var newSavedCount = 0
            var updatedCachedCount = 0
            var skippedCachedCount = 0
            var emptyCount = 0
            var highestValidSSID = 0
            var nextCheckpoint = Self.scanCheckpointInterval
            var touchedDates = Set<String>()
            var stateCacheByDate: [String: [String: ShowRecord]] = [:]

            func flushStateCaches() async {
                guard !touchedDates.isEmpty else { return }
                for d in touchedDates.sorted() {
                    if let dayDict = stateCacheByDate[d] {
                        let stateURL = await storage.exportURL(category: "state", filename: "qfxb_state_\(d).json")
                        try? await storage.atomicWriteJSON(dayDict, to: stateURL)
                        await storage.regenerateDailyCSVs(targetDate: d, showsDict: dayDict)
                    }
                }
                touchedDates.removeAll()
                await storage.invalidateLocalIndex()
                await storage.refreshCache(force: true)
            }

            func formatETA(seconds: Int) -> String {
                let mins = seconds / 60
                let secs = seconds % 60
                if mins >= 60 {
                    return "\(mins / 60)h \(mins % 60)m"
                }
                return mins > 0 ? "\(mins)m \(secs)s" : "\(secs)s"
            }

            appendLog("[SSID-TILL-END] Starting from SSID \(cursor) | Auto-stop: \(stopThreshold) consecutive empty | skipCached=\(skipCached)")

            outerLoop: while !Task.isCancelled && consecutiveEmpty < stopThreshold {
                // 5,000-SSID checkpoint prompt with ETA
                if scannedCount >= nextCheckpoint {
                    let elapsed = max(Date().timeIntervalSince(tStart), 0.1)
                    let rate = Double(scannedCount) / elapsed
                    let etaSeconds = Int((Double(Self.scanCheckpointInterval) / max(rate, 0.01)).rounded())
                    let etaText = String(format: "%.2f SSID/s • ~%@ per 5,000 SSIDs", rate, formatETA(seconds: etaSeconds))

                    await flushStateCaches()

                    let info = ScanCheckpointInfo(
                        scannedCount: scannedCount,
                        currentSSID: cursor,
                        highestFoundSSID: highestValidSSID,
                        foundCount: newSavedCount + updatedCachedCount + skippedCachedCount,
                        etaDescription: etaText
                    )

                    let decision = await onCheckpoint(info)
                    switch decision {
                    case .continueScan:
                        nextCheckpoint += Self.scanCheckpointInterval
                    case .newStartPoint(let newStart):
                        let adjusted = max(newStart, Self.lowestValidSSID)
                        if newStart < Self.lowestValidSSID {
                            let msg = "New start point \(newStart) is below \(Self.lowestValidSSID). Shifted to \(adjusted)."
                            appendLog("⚠️ [SSID-TILL-END] \(msg)")
                            onNotice(msg)
                        } else {
                            appendLog("↪️ [SSID-TILL-END] Jumping to new start point: \(adjusted)")
                        }
                        cursor = adjusted
                        consecutiveEmpty = 0
                        nextCheckpoint = scannedCount + Self.scanCheckpointInterval
                        continue
                    case .stop:
                        appendLog("🛑 [SSID-TILL-END] Stopped by user at SSID \(cursor). Highest valid: \(highestValidSSID)")
                        break outerLoop
                    }
                }

                var batchToFetch: [(Int, String, Bool)] = []

                while batchToFetch.count < batchSize && !Task.isCancelled {
                    let idInt = cursor
                    cursor += 1
                    scannedCount += 1
                    let sidKey = String(idInt)
                    let isAlreadyCached = (allExistingLayoutPaths[sidKey] != nil) || (cachedShowBySSID[sidKey]?.has_seat_snapshot == true)

                    if skipCached && isAlreadyCached {
                        skippedCachedCount += 1
                        consecutiveEmpty = 0
                        highestValidSSID = max(highestValidSSID, idInt)
                        if skippedCachedCount <= 50 {
                            appendLog("⏭️ [CACHED] SSID \(sidKey) skipped")
                        }
                        if scannedCount >= nextCheckpoint { break }
                        continue
                    }

                    batchToFetch.append((idInt, sidKey, isAlreadyCached))
                    if scannedCount >= nextCheckpoint { break }
                }

                if batchToFetch.isEmpty { continue }

                statusBanner = "🎯 Till-End • SSID \(batchToFetch.first!.0)–\(batchToFetch.last!.0) | Empty: \(consecutiveEmpty)/\(stopThreshold) (\(newSavedCount) new)"

                let fetchedResults = await withTaskGroup(of: (Int, String, Bool, [String: Any]?, [String: Any]?).self) { group -> [(Int, String, Bool, [String: Any]?, [String: Any]?)] in
                    for (offset, item) in batchToFetch.enumerated() {
                        let (idInt, sidKey, wasCached) = item
                        group.addTask {
                            try? await Task.sleep(nanoseconds: UInt64(offset) * 120_000_000)
                            let layoutURL = "\(QFXConfig.seatLayoutURL)/\(sidKey)"
                            let detailsURL = "\(QFXConfig.scheduleDetailsURL)/\(sidKey)"
                            async let layoutTask = try? self.webSession.fetchJSON(url: layoutURL, token: token)
                            async let detailsTask = try? self.webSession.fetchJSON(url: detailsURL, token: token)
                            let (layoutPayload, detailsPayload) = await (layoutTask, detailsTask)
                            return (idInt, sidKey, wasCached, layoutPayload, detailsPayload)
                        }
                    }

                    var out: [(Int, String, Bool, [String: Any]?, [String: Any]?)] = []
                    for await res in group {
                        out.append(res)
                    }
                    return out.sorted { $0.0 < $1.0 }
                }

                for (idInt, sidKey, wasCached, rawLayout, rawDetails) in fetchedResults {
                    guard let layoutObj = unwrapPayload(rawLayout),
                          let records = layoutObj["Records"] as? [[String: Any]],
                          !records.isEmpty else {
                        emptyCount += 1
                        consecutiveEmpty += 1
                        appendLog("⚪ [EMPTY \(consecutiveEmpty)/\(stopThreshold)] SSID \(sidKey): No seat records")
                        if consecutiveEmpty >= stopThreshold {
                            break outerLoop
                        }
                        continue
                    }

                    let detailsObj = unwrapPayload(rawDetails)
                    let prev = cachedShowBySSID[sidKey]

                    var record = buildShowRecordFromSSID(
                        ssId: sidKey,
                        layoutPayload: layoutObj,
                        detailsPayload: detailsObj,
                        existingRecord: prev,
                        wasCached: wasCached,
                        cinemaLookup: cinemaLookup,
                        fallbackDate: fallbackDate
                    )

                    if applySeatPlan(layoutObj, to: &record) {
                        consecutiveEmpty = 0
                        highestValidSSID = max(highestValidSSID, idInt)
                        record = storage.normalizeShowRecord(record)
                        let showDate = record.date.isEmpty ? fallbackDate : record.date
                        record.date = showDate
                        touchedDates.insert(showDate)

                        if wasCached {
                            updatedCachedCount += 1
                        } else {
                            newSavedCount += 1
                        }

                        if let snap = record.transient_snapshot, !snap.isEmpty {
                            let targetFile = storage.seatLayoutURL(for: record)
                            if let old = allExistingLayoutPaths[sidKey], old.path != targetFile.path {
                                try? FileManager.default.removeItem(at: old)
                            }
                            let filePayload = storage.buildDeduplicatedSeatLayoutFile(for: record, snapshot: snap)
                            try? storage.atomicWriteJSON(filePayload, to: targetFile)
                            allExistingLayoutPaths[sidKey] = targetFile
                        }

                        if stateCacheByDate[showDate] == nil {
                            stateCacheByDate[showDate] = storage.loadDailyState(date: showDate)
                        }
                        stateCacheByDate[showDate]?[sidKey] = record
                        cachedShowBySSID[sidKey] = record

                        let statusTag = wasCached ? "♻️ [CACHED • UPDATED]" : "🆕 [NEW]"
                        appendLog("\(statusTag) SSID \(sidKey) • [\(showDate)] \(record.cinema) • \(record.hall) • \(record.show_time) — \(record.movie) (\(record.sold)/\(record.capacity), NPR \(QFXHelpers.fmtNp(record.gross_npr)))")
                    } else {
                        emptyCount += 1
                        consecutiveEmpty += 1
                        appendLog("⚪ [EMPTY \(consecutiveEmpty)/\(stopThreshold)] SSID \(sidKey): No valid seats")
                        if consecutiveEmpty >= stopThreshold {
                            break outerLoop
                        }
                    }
                }
            }

            statusBanner = "💾 Saving scanned dates to state & CSVs..."
            let lastSavedDates = Array(touchedDates).sorted(by: >)
            await flushStateCaches()

            let elapsed = String(format: "%.1f", Date().timeIntervalSince(tStart))
            let endInfo = highestValidSSID > 0 ? "Highest valid SSID: \(highestValidSSID)" : "No valid SSID found"
            appendLog("🏁 [SSID-TILL-END] Done in \(elapsed)s! \(endInfo) • Scanned: \(scannedCount) • [NEW]: \(newSavedCount) • [CACHED SKIPPED]: \(skippedCachedCount) • [UPDATED]: \(updatedCachedCount) • Empty: \(emptyCount)")

            AudioServicesPlaySystemSound(1104)
            let targetNavDate = lastSavedDates.first
                ?? (highestValidSSID > 0 ? cachedShowBySSID[String(highestValidSSID)]?.date : nil)
            if let navDate = targetNavDate {
                lastCompletedDate = navDate
            }
            onComplete(targetNavDate)
        }
    }

    func runScan(targetDate: String, optimized: Bool, onComplete: @escaping (String) -> Void) {
        runDateRangeScan(dates: [targetDate], optimized: optimized) { completedDates in
            onComplete(completedDates.last ?? targetDate)
        }
    }

    func runDateRangeScan(dates: [String], optimized: Bool, onComplete: @escaping ([String]) -> Void) {
        let validDates = dates.filter { $0.count == 10 }
        guard !isScanning, !validDates.isEmpty else { return }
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
            let todayStr = QFXHelpers.todayString()
            await webSession.ensureSessionReady()
            let token = await webSession.extractToken()

            if validDates.count > 1 {
                appendLog("📅 [QFXB] Multi-day \(modeLabel): \(validDates.first!) → \(validDates.last!) (\(validDates.count) days)")
            }

            var sortedCities: [(key: Int, value: String)] = []
            var cinemaCount = 0
            let hasActiveOrFutureDates = validDates.contains { $0 >= todayStr }

            if hasActiveOrFutureDates {
                statusBanner = "📡 Fetching QFX cities & cinemas..."
                let (cinemaRecords, _) = await fetchAndSyncCinemaDirectory(token: token)
                cinemaCount = cinemaRecords.count
                var cities: [Int: String] = [:]
                for c in cinemaRecords {
                    if let cid = c["city_id"] as? Int {
                        cities[cid] = (c["city_name"] as? String) ?? "City_\(cid)"
                    }
                }
                sortedCities = cities.sorted { $0.value < $1.value }
            }

            var completedDates: [String] = []
            var grandTotalSold = 0
            var grandTotalCap = 0
            var grandLiveCount = 0

            for (dayIdx, targetDate) in validDates.enumerated() {
                if Task.isCancelled { return }
                let dayPrefix = validDates.count > 1 ? "[Day \(dayIdx + 1)/\(validDates.count) • \(targetDate)] " : ""
                let isPastDate = targetDate < todayStr

                let savedShows = storage.loadDailyState(date: targetDate)
                var existingLayoutPaths = storage.indexSeatLayoutIDs(for: targetDate)
                var discoveredShows = savedShows
                var linkLogLines: [String] = []
                var fetchedLiveCount = 0

                if isPastDate {
                    appendLog("\(dayPrefix)📂 [PAST DATE] Skipping city/website discovery for \(targetDate); loading \(savedShows.count) show(s) from state/qfxb_state_\(targetDate).json...")

                    if discoveredShows.isEmpty {
                        appendLog("\(dayPrefix)⚠️ No state file found (qfxb_state_\(targetDate).json) for past date \(targetDate). Import state JSON or use 'Scan by SSID'.")
                        continue
                    }

                    let orderedStateShows = discoveredShows.values.sorted {
                        ($0.city, $0.cinema, $0.hall, $0.show_time) < ($1.city, $1.cinema, $1.hall, $1.show_time)
                    }
                    for (idx, s) in orderedStateShows.enumerated() {
                        let url = s.discovery_url.isEmpty ? "\(QFXConfig.seatLayoutURL)/\(s.ss_id)" : s.discovery_url
                        linkLogLines.append("(\(idx + 1).) [STATE] (\(s.city)) (\(s.movie)) (\(s.cinema)) (\(s.show_time)) (\(s.hall)) (\(url))")
                    }
                } else {
                    appendLog("\(dayPrefix)[QFXB] Initializing \(modeLabel) for \(targetDate) (cached: \(savedShows.count), seat files: \(existingLayoutPaths.count))...")
                    appendLog("\(dayPrefix)[QFXB] Scanning \(sortedCities.count) cities across \(cinemaCount) cinemas...")

                    var sn = 0
                    for (idx, (cityId, cityName)) in sortedCities.enumerated() {
                        if Task.isCancelled { return }
                        statusBanner = "🔎 \(dayPrefix)City \(idx + 1)/\(sortedCities.count) (\(cityName))..."
                        try? await Task.sleep(nanoseconds: optimized ? 250_000_000 : 350_000_000)

                        let nsURL = "\(QFXConfig.nowShowingURL)?city_id=\(cityId)"
                        guard let nsPayload = try? await webSession.fetchJSON(url: nsURL, token: token) else {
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
                                let prev = discoveredShows[sidKey]

                                let booked = (s["booked_seats"] as? Int) ?? 0
                                let reserved = (s["reserved_seats"] as? Int) ?? 0
                                let apiSold = booked + reserved

                                let rawCid = firstString(in: [s], keys: ["cinema_id", "cine_id"]).isEmpty
                                    ? (prev?.cinema_id ?? "")
                                    : firstString(in: [s], keys: ["cinema_id", "cine_id"])
                                let screenId = firstString(in: [s], keys: ["screen_id"]).isEmpty
                                    ? (prev?.screen_id ?? "")
                                    : firstString(in: [s], keys: ["screen_id"])
                                let seatLayoutId = firstString(in: [s], keys: ["seat_layout_id", "sl_id"]).isEmpty
                                    ? (prev?.seat_layout_id ?? "")
                                    : firstString(in: [s], keys: ["seat_layout_id", "sl_id"])

                                let rawCinema = extractEnglishName(s, key: "cinema_name", fallback: (s["cine_name"] as? String) ?? prev?.cinema ?? "")
                                let resolved = storage.canonicalCinema(cinemaId: rawCid, rawCinema: rawCinema, rawCity: cityName)

                                let hallName = QFXHelpers.normalizeHall((s["screen_name"] as? String) ?? prev?.hall ?? "Screen_\(s["screen_id"] ?? "")")
                                let movieTitle = ((s["movie_title"] as? String) ?? prev?.movie ?? "Movie_\(movieId)").trimmingCharacters(in: .whitespaces)
                                let showTime = (s["ss_start_show_time"] as? String) ?? prev?.show_time ?? ""
                                let cap = max((s["screen_total_seats"] as? Int) ?? 0, prev?.capacity ?? 0)
                                let sold = (prev?.has_seat_snapshot == true) ? (prev?.sold ?? apiSold) : apiSold

                                sn += 1
                                let entry = "(\(sn).)\(isNew ? " [NEW]" : "") (\(resolved.city)) (\(movieTitle)) (\(resolved.cinema)) (\(showTime)) (\(hallName)) (\(showsURL))"
                                linkLogLines.append(entry)
                                appendLog(entry)

                                discoveredShows[sidKey] = ShowRecord(
                                    date: targetDate,
                                    ss_id: sidKey,
                                    cinema_id: resolved.cinemaId,
                                    screen_id: screenId,
                                    seat_layout_id: seatLayoutId,
                                    is_new: isNew,
                                    city: resolved.city,
                                    cinema: resolved.cinema,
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

                appendLog("\(dayPrefix)[QFXB] Batched seat-layout fetch for \(toFetch.count)/\(orderedKeys.count) shows (\(skippedCount) cached skipped)...")

                let batchSize = QFXConfig.batchConcurrency
                var completedCount = 0
                for chunkStart in stride(from: 0, to: toFetch.count, by: batchSize) {
                    if Task.isCancelled { return }
                    let chunk = Array(toFetch[chunkStart..<min(chunkStart + batchSize, toFetch.count)])
                    let sampleCinema = discoveredShows[chunk[0]]?.cinema ?? ""
                    statusBanner = isPastDate
                        ? "📂 \(dayPrefix)State SSIDs \(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) • \(sampleCinema)"
                        : (optimized
                            ? "⚡ \(dayPrefix)\(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) (\(skippedCount) cached) • \(sampleCinema)"
                            : "🎟️ \(dayPrefix)\(completedCount + 1)–\(min(completedCount + chunk.count, toFetch.count))/\(toFetch.count) • \(sampleCinema)")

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
                            if let layoutPayload = payload, applySeatPlan(layoutPayload, to: &info) {
                                fetchedLiveCount += 1
                            }
                            discoveredShows[sidKey] = storage.normalizeShowRecord(info)
                        }
                    }
                }

                statusBanner = "💾 \(dayPrefix)Saving deduplicated reports..."
                saveAllExports(targetDate: targetDate, showsDict: discoveredShows, linkLines: linkLogLines, existingPaths: &existingLayoutPaths)

                let daySold = discoveredShows.values.reduce(0) { $0 + $1.sold }
                let dayCap = discoveredShows.values.reduce(0) { $0 + $1.capacity }
                grandTotalSold += daySold
                grandTotalCap += dayCap
                grandLiveCount += fetchedLiveCount
                completedDates.append(targetDate)
                lastCompletedDate = targetDate

                appendLog("✅ \(dayPrefix)\(targetDate) saved (\(daySold)/\(dayCap) tix, \(fetchedLiveCount) fetched)")
            }

            storage.invalidateLocalIndex()
            await storage.refreshCache(force: true)

            let elapsed = String(format: "%.1f", Date().timeIntervalSince(tStart))
            appendLog("🏁 [QFXB] \(modeLabel) complete for \(completedDates.count) day(s) in \(elapsed)s! (\(grandTotalSold)/\(grandTotalCap) tix, \(grandLiveCount) fetched)")

            AudioServicesPlaySystemSound(1104)
            onComplete(completedDates)
        }
    }

    private func unwrapPayload(_ raw: [String: Any]?) -> [String: Any]? {
        guard let raw else { return nil }
        if let inner = raw["data"] as? [String: Any] {
            return inner
        }
        if let recDict = raw["Records"] as? [String: Any] {
            return recDict
        }
        return raw
    }

    private func firstString(in dicts: [[String: Any]?], keys: [String]) -> String {
        for dict in dicts {
            guard let dict else { continue }
            for key in keys {
                if let val = dict[key] {
                    let s = "\(val)".trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty && s != "<null>" && s != "null" {
                        return s
                    }
                }
            }
        }
        return ""
    }

    private func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String {
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private func buildShowRecordFromSSID(
        ssId: String,
        layoutPayload: [String: Any],
        detailsPayload: [String: Any]?,
        existingRecord: ShowRecord?,
        wasCached: Bool,
        cinemaLookup: [String: (name: String, city: String)],
        fallbackDate: String
    ) -> ShowRecord {
        let records = layoutPayload["Records"] as? [[String: Any]] ?? []
        let firstSeat = records.first
        let detailRecs = detailsPayload?["Records"] as? [[String: Any]]
        let firstDetail = detailRecs?.first
        let sources: [[String: Any]?] = [detailsPayload, firstDetail, layoutPayload, firstSeat]

        let rawDate = firstString(in: sources, keys: ["ss_start_date", "show_date", "date", "ss_date"])
        let parsedDate = rawDate.count >= 10 ? String(rawDate.prefix(10)) : (existingRecord?.date ?? fallbackDate)

        let extractedCid = firstString(in: sources, keys: ["cinema_id", "sl_cinema_id", "cine_id"])
        let cinemaId = extractedCid.isEmpty ? (existingRecord?.cinema_id ?? "") : extractedCid

        let extractedSid = firstString(in: sources, keys: ["screen_id", "sl_screen_id"])
        let screenId = extractedSid.isEmpty ? (existingRecord?.screen_id ?? "") : extractedSid

        let extractedSlid = firstString(in: sources, keys: ["seat_layout_id", "sl_seat_layout_id", "sl_id"])
        let seatLayoutId = extractedSlid.isEmpty ? (existingRecord?.seat_layout_id ?? "") : extractedSlid

        var city = firstString(in: sources, keys: ["city_name", "city"])
        if city.isEmpty, let mapped = cinemaLookup[cinemaId], !mapped.city.isEmpty {
            city = mapped.city
        }
        if city.isEmpty { city = existingRecord?.city ?? "Unknown" }

        var cinema = firstString(in: sources, keys: ["cinema_name", "cine_name", "cinema"])
        if cinema.isEmpty, let mapped = cinemaLookup[cinemaId], !mapped.name.isEmpty {
            cinema = mapped.name
        }
        if cinema.isEmpty { cinema = existingRecord?.cinema ?? "Unknown" }

        let resolved = QFXStorage.shared.canonicalCinema(cinemaId: cinemaId, rawCinema: cinema, rawCity: city)

        let rawHall = firstString(in: sources, keys: ["screen_name", "hall_name", "hall"])
        let hall = !rawHall.isEmpty
            ? QFXHelpers.normalizeHall(rawHall)
            : (existingRecord?.hall.isEmpty == false ? existingRecord!.hall : (screenId.isEmpty ? "Hall" : "SCREEN \(screenId)"))

        let rawMovie = firstString(in: sources, keys: ["movie_title", "movie_name", "movie", "title"])
        let movie = !rawMovie.isEmpty ? rawMovie : (existingRecord?.movie ?? "SSID_\(ssId)")

        let rawFormat = firstString(in: sources, keys: ["mf_name", "format", "movie_format"])
        let format = !rawFormat.isEmpty ? rawFormat : (existingRecord?.format ?? "")

        let rawTime = firstString(in: sources, keys: ["ss_start_show_time", "show_time", "start_time", "time"])
        let showTime = !rawTime.isEmpty ? rawTime : (existingRecord?.show_time ?? "")

        return ShowRecord(
            date: parsedDate,
            ss_id: ssId,
            cinema_id: resolved.cinemaId,
            screen_id: screenId,
            seat_layout_id: seatLayoutId,
            is_new: !wasCached,
            city: resolved.city,
            cinema: resolved.cinema,
            hall: hall,
            movie: movie,
            format: format,
            show_time: showTime,
            capacity: existingRecord?.capacity ?? 0,
            sold: existingRecord?.sold ?? 0,
            boxoffice_sold: existingRecord?.boxoffice_sold ?? 0,
            online_sold: existingRecord?.online_sold ?? 0,
            other_sold: existingRecord?.other_sold ?? 0,
            boxoffice_gross: existingRecord?.boxoffice_gross ?? 0,
            online_gross: existingRecord?.online_gross ?? 0,
            channel_counts: existingRecord?.channel_counts ?? [:],
            channel_gross: existingRecord?.channel_gross ?? [:],
            channel_breakdown: existingRecord?.channel_breakdown ?? "",
            has_seat_snapshot: true,
            snapshot_saved_at: existingRecord?.snapshot_saved_at ?? "",
            ticket_prices: existingRecord?.ticket_prices ?? "",
            gross_npr: existingRecord?.gross_npr ?? 0,
            net_npr: existingRecord?.net_npr ?? 0,
            occupancy_pct: existingRecord?.occupancy_pct ?? 0,
            discovery_url: "\(QFXConfig.seatLayoutURL)/\(ssId)"
        )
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
            let price = parseDouble(s["seat_price"])
                ?? parseDouble(posPrice?["seat_price"])
                ?? parseDouble(s["price"])
                ?? 0
            let net = parseDouble(s["seat_net_price"])
                ?? parseDouble(posPrice?["seat_net_price"])
                ?? parseDouble(s["net_price"])
                ?? 0
            if price > 0 { tierPrices[tier] = price }

            let stStr = "\(s["sl_seat_status"] ?? "0")".trimmingCharacters(in: .whitespaces)
            let reserveTypeStr = "\(s["seat_reserve_type_id"] ?? "")".trimmingCharacters(in: .whitespaces)
            let isDone = (s["is_booking_done"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
            let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
            let isHold = !isSold && (reserveTypeStr == "8" || !["0", "", "available"].contains(stStr.lowercased()))

            let rawCh = (s["booking_channel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let chId = s["booking_channel_id"] != nil ? "\(s["booking_channel_id"]!)" : nil
            let bCol = (s["booking_color"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let grp = isSold
                ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol)
                : (isHold ? "HOLD" : "AVAILABLE")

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

        if let firstSeat = realSeats.first {
            if info.cinema_id.isEmpty, let cid = firstSeat["cinema_id"] ?? firstSeat["sl_cinema_id"] {
                let s = "\(cid)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "<null>" { info.cinema_id = s }
            }
            if info.screen_id.isEmpty, let sid = firstSeat["screen_id"] ?? firstSeat["sl_screen_id"] {
                let s = "\(sid)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "<null>" { info.screen_id = s }
            }
            if info.seat_layout_id.isEmpty,
               let slid = payload["seat_layout_id"] ?? firstSeat["seat_layout_id"] ?? firstSeat["sl_seat_layout_id"] ?? firstSeat["sl_id"] {
                let s = "\(slid)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "<null>" { info.seat_layout_id = s }
            }
        }

        let resolved = QFXStorage.shared.canonicalCinema(cinemaId: info.cinema_id, rawCinema: info.cinema, rawCity: info.city)
        info.cinema_id = resolved.cinemaId
        info.cinema = resolved.cinema
        info.city = resolved.city

        info.capacity = realSeats.count
        info.sold = soldSeats
        info.gross_npr = (grossNPR * 100).rounded() / 100
        info.net_npr = (netNPR * 100).rounded() / 100
        info.boxoffice_sold = boSold
        info.online_sold = onlSold
        info.other_sold = otherSold
        info.boxoffice_gross = (boGross * 100).rounded() / 100
        info.online_gross = (onlGross * 100).rounded() / 100
        info.channel_counts = chCounts
        info.channel_gross = chGross
        info.channel_breakdown = QFXHelpers.formatChannelBreakdown(chCounts)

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
        var normalizedDict: [String: ShowRecord] = [:]

        for (sidKey, rawShow) in showsDict {
            let show = storage.normalizeShowRecord(rawShow)
            normalizedDict[sidKey] = show
            if let snap = show.transient_snapshot, !snap.isEmpty {
                let targetFile = storage.seatLayoutURL(for: show)
                if let old = existingPaths[sidKey], old.path != targetFile.path {
                    try? FileManager.default.removeItem(at: old)
                }
                let filePayload = storage.buildDeduplicatedSeatLayoutFile(for: show, snapshot: snap)
                try? storage.atomicWriteJSON(filePayload, to: targetFile)
                existingPaths[sidKey] = targetFile
            }
        }

        let stateURL = storage.exportURL(category: "state", filename: "qfxb_state_\(targetDate).json")
        try? storage.atomicWriteJSON(normalizedDict, to: stateURL)

        let linksURL = storage.exportURL(category: "links", filename: "qfxb_links_\(targetDate).txt")
        try? storage.atomicWriteText(linkLines.joined(separator: "\n"), to: linksURL)

        storage.regenerateDailyCSVs(targetDate: targetDate, showsDict: normalizedDict)
    }

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 400 {
            logs.removeFirst(logs.count - 400)
        }
    }
}