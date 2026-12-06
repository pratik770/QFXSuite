import SwiftUI
import UniformTypeIdentifiers

enum AppRoute: Hashable {
    case dashboard(initialDate: String)
    case analytics
    case seatMap(show: ShowRecord)
}

@main
struct QFXSuiteApp: App {
    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .preferredColorScheme(.dark)
        }
    }
}

struct RootContainerView: View {
    @StateObject private var scraper = QFXScraperEngine()
    @StateObject private var storage = QFXStorage.shared
    @StateObject private var driveSync = GoogleDriveSyncEngine.shared
    @AppStorage("qfx_gdrive_auto_sync_full") private var autoSyncAfterFullScan: Bool = false
    @AppStorage("qfx_last_full_scan_ts") private var lastFullScanTimestamp: Double = 0
    @Environment(\.scenePhase) private var scenePhase

    @State private var targetDate: String = QFXHelpers.todayString()
    @State private var rangeEndDate: String? = nil
    @State private var path: [AppRoute] = []
    @State private var showCalendar = false
    @State private var showSSIDModal = false
    @State private var showDriveSyncSheet = false
    @State private var showCopyPicker = false
    @State private var showURLPrompt = false
    @State private var importURLText = "http://127.0.0.1:8765/QFX_export.zip"
    @State private var isImporting = false
    @State private var importAlertMsg: String?

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color(hex: "#0B0F17").ignoresSafeArea()

                if scraper.isScanning {
                    ScanningProgressView(scraper: scraper)
                } else {
                    LauncherView(
                        targetDate: $targetDate,
                        rangeEndDate: $rangeEndDate,
                        cachedShowCount: storage.cachedShowsList.count,
                        cachedDateCount: storage.availableDates.count,
                        lastFullScanTimestamp: lastFullScanTimestamp,
                        lastBackupTimestamp: driveSync.lastBackupTimestamp,
                        driveLastSync: driveSync.lastSyncSummary,
                        onOpenCalendar: {
                            Task {
                                await storage.refreshCache()
                                showCalendar = true
                            }
                        },
                        onFullScan: {
                            let resolvedStart = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
                            if targetDate != resolvedStart { targetDate = resolvedStart }

                            let scanDates: [String] = {
                                if let end = rangeEndDate, end.count == 10, end != resolvedStart {
                                    return QFXScraperEngine.expandDateRange(start: resolvedStart, end: end)
                                }
                                return [resolvedStart]
                            }()

                            scraper.runDateRangeScan(dates: scanDates, optimized: false) { completedDates in
                                lastFullScanTimestamp = Date().timeIntervalSince1970
                                if autoSyncAfterFullScan && driveSync.hasCredentials {
                                    driveSync.startIncrementalSync()
                                }
                                let navDate = completedDates.count > 1 ? "ALL" : (completedDates.last ?? resolvedStart)
                                path.append(.dashboard(initialDate: navDate))
                            }
                        },
                        onOpenSSIDScan: {
                            showSSIDModal = true
                        },
                        onOpenDashboard: {
                            let resolvedDate = (rangeEndDate != nil)
                                ? "ALL"
                                : (targetDate.count == 10 ? targetDate : QFXHelpers.todayString())
                            path.append(.dashboard(initialDate: resolvedDate))
                        },
                        onOpenAnalytics: {
                            path.append(.analytics)
                        },
                        onOpenDriveSync: {
                            showDriveSyncSheet = true
                        }
                    )
                }

                if isImporting {
                    Color.black.opacity(0.65).ignoresSafeArea()
                    ProgressView("Extracting & importing QFX data...")
                        .padding(22)
                        .background(Color(hex: "#131926"))
                        .cornerRadius(12)
                }
            }
            .toolbar {
                if !scraper.isScanning {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                showCopyPicker = true
                            } label: {
                                Label("Pick JSON / CSV / ZIP", systemImage: "doc.badge.plus")
                            }
                            Button {
                                showURLPrompt = true
                            } label: {
                                Label("Import via Local URL", systemImage: "globe")
                            }
                            Button {
                                importAlertMsg = "Open Apple's 'Files' app → Browse → On My iPhone → QFXSuite, and paste your state/, seat layout/, and shows/ folders there. Then tap Reload in Dashboard/Analytics."
                            } label: {
                                Label("Copy Folders via Files App", systemImage: "folder")
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Color(hex: "#93C5FD"))
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if driveSync.isSyncing {
                    Button {
                        showDriveSyncSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                            Text("☁️ \(driveSync.statusText)")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer()
                            Text("View")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color(hex: "#BAE6FD"))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color(hex: "#0369A1"))
                    }
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .dashboard(let initialDate):
                    DashboardView(initialDate: initialDate) { selectedShow in
                        path.append(.seatMap(show: selectedShow))
                    }
                case .analytics:
                    AnalyticsView { selectedShow in
                        path.append(.seatMap(show: selectedShow))
                    }
                case .seatMap(let show):
                    SeatMapView(show: show)
                }
            }
            .sheet(isPresented: $showCalendar) {
                CalendarModalView(
                    selectedDate: $targetDate,
                    rangeEndDate: $rangeEndDate,
                    cachedDates: storage.availableDates,
                    allowRangeOption: true
                )
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showSSIDModal) {
                ScanBySSIDModalView(defaultDate: targetDate.count == 10 ? targetDate : QFXHelpers.todayString()) { ssids, skipCached in
                    let fallback = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
                    scraper.runSSIDScan(ssids: ssids, skipCached: skipCached, fallbackDate: fallback) { doneDate in
                        if autoSyncAfterFullScan && driveSync.hasCredentials {
                            driveSync.startIncrementalSync()
                        }
                        if let navDate = doneDate {
                            path.append(.dashboard(initialDate: navDate))
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .sheet(isPresented: $showDriveSyncSheet) {
                GoogleDriveSyncSheet()
                    .presentationDetents([.medium, .large])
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
            .alert("Import ZIP via Local URL", isPresented: $showURLPrompt) {
                TextField("http://192.168.x.x:8765/QFX_export.zip", text: $importURLText)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Download & Import") {
                    isImporting = true
                    Task {
                        let msg = await storage.importFromURL(importURLText)
                        isImporting = false
                        importAlertMsg = msg
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Run the local server script in Pythonista 3 and paste the printed URL below.")
            }
            .alert("QFXSuite Import", isPresented: Binding(
                get: { importAlertMsg != nil },
                set: { if !$0 { importAlertMsg = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importAlertMsg ?? "")
            }
            .onChange(of: driveSync.isSyncing) { _, syncing in
                UIApplication.shared.isIdleTimerDisabled = syncing
            }
            .onChange(of: showDriveSyncSheet) { _, _ in
                if driveSync.isSyncing {
                    UIApplication.shared.isIdleTimerDisabled = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && driveSync.isSyncing {
                    UIApplication.shared.isIdleTimerDisabled = true
                }
            }
            .task {
                storage.ensureBaseFoldersExist()
                await storage.refreshCache()
            }
        }
    }
}

struct CopyDocumentPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.zip, .archive, .json, .commaSeparatedText, .plainText]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}