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
    @State private var isFileImporterPresented = false
    @State private var isFolderImporterPresented = false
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
                        onImportFiles: {
                            isFileImporterPresented = true
                        },
                        onImportFolder: {
                            isFolderImporterPresented = true
                        },
                        onOpenInFilesApp: {
                            openAppDocumentsInFiles()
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
            // Direct File Importer (JSON / CSV / TXT) - No confirmationDialog collision
            .fileImporter(
                isPresented: $isFileImporterPresented,
                allowedContentTypes: [.json, .commaSeparatedText, .plainText],
                allowsMultipleSelection: true
            ) { result in
                handleImportResult(result)
            }
            // Direct Folder Importer (Works on iCloud Drive / Local Non-Sandboxed Folders)
            .fileImporter(
                isPresented: $isFolderImporterPresented,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                handleImportResult(result)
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

    private func handleImportResult(_ result: Result<[URL], Error>) {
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
            importAlertMsg = "Import error: \(error.localizedDescription)\n\nTip: Tap 'Open QFXSuite Folder in Files' and paste your Pythonista folders directly."
        }
    }

    private func openAppDocumentsInFiles() {
        storage.ensureBaseFoldersExist()
        let pathStr = storage.rootDir.path
        if let encoded = pathStr.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let filesURL = URL(string: "shareddocuments://\(encoded)"),
           UIApplication.shared.canOpenURL(filesURL) {
            UIApplication.shared.open(filesURL)
        } else if let fallbackURL = URL(string: "shareddocuments://") {
            UIApplication.shared.open(fallbackURL)
        }
    }
}