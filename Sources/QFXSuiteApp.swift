import SwiftUI
import UniformTypeIdentifiers

enum AppRoute: Hashable {
    case dashboard(initialDate: String)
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
    @State private var targetDate: String = QFXHelpers.todayString()
    @State private var path: [AppRoute] = []
    @State private var showCalendar = false
    @State private var showImportOptions = false
    @State private var isImporterPresented = false
    @State private var importAllowedTypes: [UTType] = [.folder]
    @State private var allowMultipleFiles = false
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
                        cachedShowCount: storage.cachedShowsList.count,
                        onOpenCalendar: {
                            Task {
                                await storage.refreshCache()
                                showCalendar = true
                            }
                        },
                        onOptimizedScan: {
                            scraper.runScan(targetDate: targetDate, optimized: true) { doneDate in
                                path.append(.dashboard(initialDate: doneDate))
                            }
                        },
                        onFullScan: {
                            scraper.runScan(targetDate: targetDate, optimized: false) { doneDate in
                                path.append(.dashboard(initialDate: doneDate))
                            }
                        },
                        onOpenDashboard: {
                            path.append(.dashboard(initialDate: targetDate))
                        },
                        onImportPythonista: {
                            showImportOptions = true
                        }
                    )
                }

                if isImporting {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    ProgressView("Importing QFXSuite files...")
                        .padding(20)
                        .background(Color(hex: "#131926"))
                        .cornerRadius(12)
                }
            }
            .navigationDestination(for: AppRoute.self) { route in
                switch route {
                case .dashboard(let initialDate):
                    DashboardView(initialDate: initialDate) { selectedShow in
                        path.append(.seatMap(show: selectedShow))
                    }
                case .seatMap(let show):
                    SeatMapView(show: show)
                }
            }
            .sheet(isPresented: $showCalendar) {
                CalendarModalView(selectedDate: $targetDate, cachedDates: storage.availableDates)
                    .presentationDetents([.medium])
            }
            .confirmationDialog("Import Pythonista Data", isPresented: $showImportOptions, titleVisibility: .visible) {
                Button("Pick Folder (state / seat layout / shows)") {
                    importAllowedTypes = [.folder]
                    allowMultipleFiles = false
                    isImporterPresented = true
                }
                Button("Pick Multiple JSON / CSV Files") {
                    importAllowedTypes = [.json, .commaSeparatedText, .plainText]
                    allowMultipleFiles = true
                    isImporterPresented = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Select a folder (like 'state' or 'seat layout') or multi-select JSON/CSV files.")
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: importAllowedTypes,
                allowsMultipleSelection: allowMultipleFiles
            ) { result in
                switch result {
                case .success(let urls):
                    guard !urls.isEmpty else { return }
                    isImporting = true
                    Task {
                        let msg = await storage.importPickedURLs(urls)
                        isImporting = false
                        importAlertMsg = msg
                    }
                case .failure(let error):
                    importAlertMsg = "Import failed: \(error.localizedDescription)"
                }
            }
            .alert("Pythonista Import", isPresented: Binding(
                get: { importAlertMsg != nil },
                set: { if !$0 { importAlertMsg = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importAlertMsg ?? "")
            }
            .task {
                storage.ensureBaseFoldersExist()
                await storage.refreshCache()
            }
        }
    }
}