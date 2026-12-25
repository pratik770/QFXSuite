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
                ScanBySSIDModalView(defaultDate: targetDate.count == 10 ? targetDate : QFXHelpers.todayString()) { ssids, skipCached in
                    let fallback = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
                    showScanProgress = true
                    scraper.runSSIDScan(ssids: ssids, skipCached: skipCached, fallbackDate: fallback) { completedDate in
                        if let navDate = completedDate, !navDate.isEmpty {
                            targetDate = navDate
                        }
                    }
                }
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
}