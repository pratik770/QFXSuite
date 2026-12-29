import SwiftUI

enum AppRoute: Hashable {
    case dashboard(String)
    case analytics
    case intelligence
    case seatMap(ShowRecord)
}

@main
struct QFXSuiteApp: App {
    @StateObject private var storage = QFXStorage.shared
    @StateObject private var scraper = QFXScraperEngine()
    @StateObject private var driveSync = GoogleDriveSyncEngine.shared

    @AppStorage("qfx_last_full_scan_ts") private var lastFullScanTimestamp: Double = 0
    @AppStorage("qfx_gdrive_auto_sync_full") private var autoSyncAfterFullScan: Bool = false

    @State private var navPath = NavigationPath()
    @State private var targetDate: String = QFXHelpers.todayString()
    @State private var rangeEndDate: String? = nil

    @State private var showScanProgress = false
    @State private var showLauncherCalendar = false
    @State private var showSSIDModal = false
    @State private var showPortModal = false
    @State private var showDriveSheet = false
    @State private var appAlertMsg: String?

    // Scan Till End checkpoint & new start point alerts
    @State private var showCheckpointAlert = false
    @State private var checkpointInfo: QFXScraperEngine.ScanCheckpointInfo?
    @State private var checkpointContinuation: CheckedContinuation<QFXScraperEngine.ScanCheckpointDecision, Never>?
    @State private var showNewStartPrompt = false
    @State private var customNewStartText = ""

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $navPath) {
                ZStack {
                    Color(hex: "#0B0F17").ignoresSafeArea()

                    if scraper.isScanning || showScanProgress {
                        ScanningProgressView(scraper: scraper) {
                            showScanProgress = false
                        }
                    } else {
                        LauncherView(
                            targetDate: $targetDate,
                            rangeEndDate: $rangeEndDate,
                            cachedShowCount: storage.totalIndexedShowCount > 0 ? storage.totalIndexedShowCount : storage.cachedShowsList.count,
                            cachedDateCount: storage.availableDates.count,
                            lastFullScanTimestamp: lastFullScanTimestamp,
                            lastBackupTimestamp: driveSync.lastBackupTimestamp,
                            driveLastSync: driveSync.statusText,
                            onOpenCalendar: { showLauncherCalendar = true },
                            onFullScan: { startFullScan() },
                            onOpenSSIDScan: { showSSIDModal = true },
                            onOpenDashboard: {
                                let d = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
                                navPath.append(AppRoute.dashboard(d))
                            },
                            onOpenAnalytics: {
                                navPath.append(AppRoute.analytics)
                            },
                            onOpenIntelligence: {
                                navPath.append(AppRoute.intelligence)
                            },
                            onOpenPortArchive: {
                                showPortModal = true
                            },
                            onOpenDriveSync: {
                                showDriveSheet = true
                            }
                        )
                    }
                }
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case .dashboard(let dateStr):
                        DashboardView(initialDate: dateStr) { selectedShow in
                            navPath.append(AppRoute.seatMap(selectedShow))
                        }
                    case .analytics:
                        AnalyticsView { selectedShow in
                            navPath.append(AppRoute.seatMap(selectedShow))
                        }
                    case .intelligence:
                        QFXCinemaIntelligenceView()
                    case .seatMap(let showRecord):
                        SeatMapView(show: showRecord)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .sheet(isPresented: $showLauncherCalendar) {
                CalendarModalView(
                    selectedDate: $targetDate,
                    rangeEndDate: $rangeEndDate,
                    cachedDates: storage.availableDates,
                    allowAllOption: false,
                    allowRangeOption: true
                )
                .presentationDetents([.medium])
            }
            .sheet(isPresented: $showSSIDModal) {
                ScanBySSIDModalView(
                    defaultDate: targetDate.count == 10 ? targetDate : QFXHelpers.todayString(),
                    onStartScan: { ssids, skipCached in
                        let fallback = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
                        showScanProgress = true
                        scraper.runSSIDScan(ssids: ssids, skipCached: skipCached, fallbackDate: fallback) { completedDate in
                            if let navDate = completedDate, !navDate.isEmpty {
                                targetDate = navDate
                            }
                        }
                    },
                    onStartTillEndScan: { startSSID, maxEmpty, skipCached in
                        startSSIDScanTillEnd(
                            requestedStartSSID: startSSID,
                            maxConsecutiveEmpty: maxEmpty,
                            skipCached: skipCached
                        )
                    }
                )
                .presentationDetents([.medium])
            }
            .sheet(isPresented: $showPortModal) {
                PortArchiveModalView()
            }
            .sheet(isPresented: $showDriveSheet) {
                GoogleDriveSyncSheet()
            }
            .alert("Scraper2.0", isPresented: Binding(
                get: { appAlertMsg != nil },
                set: { if !$0 { appAlertMsg = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(appAlertMsg ?? "")
            }
            .alert("5,000+ SSIDs Scanned", isPresented: $showCheckpointAlert, presenting: checkpointInfo) { _ in
                Button("Continue Scan") {
                    checkpointContinuation?.resume(returning: .continueScan)
                    checkpointContinuation = nil
                }
                Button("New Start Point") {
                    customNewStartText = ""
                    showNewStartPrompt = true
                }
                Button("Stop & Save", role: .destructive) {
                    checkpointContinuation?.resume(returning: .stop)
                    checkpointContinuation = nil
                }
            } message: { info in
                Text("""
                Scanned: \(info.scannedCount) SSIDs
                Current SSID: \(info.currentSSID)
                Highest Found: \(info.highestFoundSSID)
                Found Shows: \(info.foundCount)
                ETA: \(info.etaDescription)

                Do you want to continue scanning or enter a new start point?
                """)
            }
            .alert("Enter New Start SSID", isPresented: $showNewStartPrompt) {
                TextField("SSID (min 106533)", text: $customNewStartText)
                    .keyboardType(.numberPad)
                Button("Jump & Continue") {
                    let parsed = Int(customNewStartText.trimmingCharacters(in: .whitespaces)) ?? QFXScraperEngine.lowestValidSSID
                    checkpointContinuation?.resume(returning: .newStartPoint(parsed))
                    checkpointContinuation = nil
                }
                Button("Cancel", role: .cancel) {
                    checkpointContinuation?.resume(returning: .continueScan)
                    checkpointContinuation = nil
                }
            }
            .task {
                storage.ensureBaseFoldersExist()
                await storage.refreshCache()
            }
        }
    }

    private func startFullScan() {
        let start = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
        let dates: [String]
        if let end = rangeEndDate, end.count == 10, end != start {
            dates = QFXScraperEngine.expandDateRange(start: start, end: end)
        } else {
            dates = [start]
        }

        showScanProgress = true
        scraper.runDateRangeScan(dates: dates, optimized: false) { completedDates in
            lastFullScanTimestamp = Date().timeIntervalSince1970
            if autoSyncAfterFullScan && driveSync.hasCredentials && !driveSync.isSyncing {
                driveSync.startIncrementalSync()
            }
            if let lastDate = completedDates.last {
                targetDate = lastDate
            }
        }
    }

    private func startSSIDScanTillEnd(
        requestedStartSSID: Int,
        maxConsecutiveEmpty: Int = QFXScraperEngine.defaultConsecutiveEmptyLimit,
        skipCached: Bool = true
    ) {
        let fallback = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
        showScanProgress = true
        scraper.runSSIDScanTillEnd(
            requestedStartSSID: requestedStartSSID,
            maxConsecutiveEmpty: maxConsecutiveEmpty,
            skipCached: skipCached,
            fallbackDate: fallback,
            onNotice: { message in
                appAlertMsg = message
            },
            onCheckpoint: { info in
                await withCheckedContinuation { continuation in
                    self.checkpointInfo = info
                    self.checkpointContinuation = continuation
                    self.showCheckpointAlert = true
                }
            },
            onComplete: { lastDate in
                if let d = lastDate, !d.isEmpty {
                    targetDate = d
                }
            }
        )
    }
}