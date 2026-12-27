import SwiftUI
import MapKit
import CoreLocation

// MARK: - Persistent Coordinate Cache & MKLocalSearch Auto-Geocoder
@MainActor
final class QFXGeoCacheManager: ObservableObject {
    static let shared = QFXGeoCacheManager()

    private let cacheKey = "qfx_verified_cinema_coords_v1"

    @Published private(set) var cachedCoords: [String: SavedCoord] = [:]
    @Published private(set) var isGeocoding: Bool = false
    @Published private(set) var progressText: String = ""

    private var inFlightKeys: Set<String> = []

    struct SavedCoord: Codable {
        let latitude: Double
        let longitude: Double
        let source: String // "apple_maps" or "manual"
    }

    private init() {
        loadCache()
    }

    private func loadCache() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let decoded = try? JSONDecoder().decode([String: SavedCoord].self, from: data) else {
            return
        }
        cachedCoords = decoded
    }

    private func saveCache() {
        guard let data = try? JSONEncoder().encode(cachedCoords) else { return }
        UserDefaults.standard.set(data, forKey: cacheKey)
    }

    func cacheKey(forCinema cinema: String, city: String) -> String {
        "\(city.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))|\(cinema.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    func resolvedCoordinate(forCinema cinema: String, city: String) -> (coord: CLLocationCoordinate2D, isVerified: Bool)? {
        let key = cacheKey(forCinema: cinema, city: city)
        if let saved = cachedCoords[key] {
            return (CLLocationCoordinate2D(latitude: saved.latitude, longitude: saved.longitude), true)
        }
        if let fallback = QFXGeoDirectory.coordinate(forCinema: cinema, city: city) {
            return (fallback, false)
        }
        return nil
    }

    func resolveMissingCinemas(_ cinemas: [(cinema: String, city: String)], forceRefresh: Bool = false) async {
        let targets = cinemas.filter { item in
            let key = cacheKey(forCinema: item.cinema, city: item.city)
            if inFlightKeys.contains(key) { return false }
            if !forceRefresh && cachedCoords[key] != nil { return false }
            return true
        }

        guard !targets.isEmpty else { return }
        isGeocoding = true

        for (idx, item) in targets.enumerated() {
            let key = cacheKey(forCinema: item.cinema, city: item.city)
            inFlightKeys.insert(key)
            progressText = "Locating \(idx + 1)/\(targets.count)..."

            if let found = await geocodeViaAppleMaps(cinema: item.cinema, city: item.city) {
                cachedCoords[key] = SavedCoord(
                    latitude: found.latitude,
                    longitude: found.longitude,
                    source: "apple_maps"
                )
                saveCache()
            }

            inFlightKeys.remove(key)
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        isGeocoding = false
        progressText = ""
    }

    func clearCache() {
        cachedCoords = [:]
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }

    private func geocodeViaAppleMaps(cinema: String, city: String) async -> CLLocationCoordinate2D? {
        let regionHint = QFXGeoDirectory.region(forCity: city)
        let queries = [
            "\(cinema), \(city), Nepal",
            "QFX \(cinema), \(city), Nepal",
            "\(cinema) cinema, Nepal"
        ]

        for q in queries {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = q
            request.resultTypes = .pointOfInterest
            request.region = regionHint

            let search = MKLocalSearch(request: request)
            if let response = try? await search.start(),
               let first = response.mapItems.first {
                let coord = first.placemark.coordinate
                // Keep results inside Nepal's bounding box
                if coord.latitude >= 26.3 && coord.latitude <= 30.5 &&
                   coord.longitude >= 80.0 && coord.longitude <= 88.3 {
                    return coord
                }
            }
        }
        return nil
    }
}

// MARK: - Nepal QFX Geospatial Directory (Fallback Coordinates)
struct QFXGeoDirectory {
    static let cityCoords: [String: CLLocationCoordinate2D] = [
        "kathmandu": CLLocationCoordinate2D(latitude: 27.7020, longitude: 85.3250),
        "lalitpur": CLLocationCoordinate2D(latitude: 27.6766, longitude: 85.3142),
        "bhaktapur": CLLocationCoordinate2D(latitude: 27.6720, longitude: 85.4020),
        "narayangarh": CLLocationCoordinate2D(latitude: 27.6940, longitude: 84.4320),
        "bharatpur": CLLocationCoordinate2D(latitude: 27.6780, longitude: 84.4350),
        "chitwan": CLLocationCoordinate2D(latitude: 27.6940, longitude: 84.4320),
        "pokhara": CLLocationCoordinate2D(latitude: 28.2096, longitude: 83.9856),
        "butwal": CLLocationCoordinate2D(latitude: 27.7006, longitude: 83.4484),
        "nepalgunj": CLLocationCoordinate2D(latitude: 28.0500, longitude: 81.6167),
        "itahari": CLLocationCoordinate2D(latitude: 26.6646, longitude: 87.2718),
        "birtamode": CLLocationCoordinate2D(latitude: 26.6425, longitude: 87.9892),
        "birtamod": CLLocationCoordinate2D(latitude: 26.6425, longitude: 87.9892),
        "birgunj": CLLocationCoordinate2D(latitude: 27.0104, longitude: 84.8774),
        "biratnagar": CLLocationCoordinate2D(latitude: 26.4525, longitude: 87.2718),
        "damauli": CLLocationCoordinate2D(latitude: 27.9719, longitude: 84.2673)
    ]

    static let cinemaCoords: [String: CLLocationCoordinate2D] = [
        // Kathmandu Valley
        "civil mall": CLLocationCoordinate2D(latitude: 27.7001, longitude: 85.3119),
        "chhaya center": CLLocationCoordinate2D(latitude: 27.7154, longitude: 85.3106),
        "chhaya": CLLocationCoordinate2D(latitude: 27.7154, longitude: 85.3106),
        "labim mall": CLLocationCoordinate2D(latitude: 27.6774, longitude: 85.3168),
        "labim": CLLocationCoordinate2D(latitude: 27.6774, longitude: 85.3168),
        "durbar cinemax": CLLocationCoordinate2D(latitude: 27.7116, longitude: 85.3175),
        "durbar": CLLocationCoordinate2D(latitude: 27.7116, longitude: 85.3175),
        "rising mall": CLLocationCoordinate2D(latitude: 27.7099, longitude: 85.3204),
        "rising": CLLocationCoordinate2D(latitude: 27.7099, longitude: 85.3204),
        "city square mall": CLLocationCoordinate2D(latitude: 27.7347, longitude: 85.3172),
        "city square": CLLocationCoordinate2D(latitude: 27.7347, longitude: 85.3172),
        "bhatbhateni bhaktapur": CLLocationCoordinate2D(latitude: 27.6746, longitude: 85.3999),
        "bhaktapur": CLLocationCoordinate2D(latitude: 27.6746, longitude: 85.3999),
        "guna cinema": CLLocationCoordinate2D(latitude: 27.6665, longitude: 85.3324),
        "qfx guna": CLLocationCoordinate2D(latitude: 27.6665, longitude: 85.3324),
        "guna": CLLocationCoordinate2D(latitude: 27.6665, longitude: 85.3324),

        // Narayangarh / Chitwan
        "jalma": CLLocationCoordinate2D(latitude: 27.6949, longitude: 84.4227),
        "cg mall": CLLocationCoordinate2D(latitude: 27.6933, longitude: 84.4426),

        // Outside Valley
        "trade mall": CLLocationCoordinate2D(latitude: 28.2104, longitude: 83.9912),
        "bhatbhateni butwal": CLLocationCoordinate2D(latitude: 27.6928, longitude: 83.4626),
        "butwal": CLLocationCoordinate2D(latitude: 27.6928, longitude: 83.4626),
        "bageshwori": CLLocationCoordinate2D(latitude: 28.0574, longitude: 81.6214),
        "cineflix": CLLocationCoordinate2D(latitude: 26.6634, longitude: 87.2740),
        "one stop mall": CLLocationCoordinate2D(latitude: 26.6431, longitude: 87.9896),
        "one stop": CLLocationCoordinate2D(latitude: 26.6431, longitude: 87.9896),
        "skyline mall": CLLocationCoordinate2D(latitude: 27.0169, longitude: 84.8809),
        "skyline": CLLocationCoordinate2D(latitude: 27.0169, longitude: 84.8809),
        "bhatbhateni biratnagar": CLLocationCoordinate2D(latitude: 26.4673, longitude: 87.2831),
        "biratnagar": CLLocationCoordinate2D(latitude: 26.4673, longitude: 87.2831),
        "apex mall": CLLocationCoordinate2D(latitude: 27.9718, longitude: 84.2671),
        "apex": CLLocationCoordinate2D(latitude: 27.9718, longitude: 84.2671)
    ]

    static func coordinate(forCinema cinema: String, city: String) -> CLLocationCoordinate2D? {
        let cLower = cinema.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for (key, coord) in cinemaCoords where cLower.contains(key) {
            return coord
        }
        return coordinate(forCity: city)
    }

    static func coordinate(forCity city: String) -> CLLocationCoordinate2D? {
        let lower = city.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for (key, coord) in cityCoords where lower.contains(key) {
            return coord
        }
        return nil
    }

    static func region(forCity city: String) -> MKCoordinateRegion {
        let lower = city.lowercased()
        if lower.contains("kathmandu") || lower.contains("lalitpur") || lower.contains("bhaktapur") {
            return ktmValleyRegion
        } else if lower.contains("narayangarh") || lower.contains("bharatpur") || lower.contains("chitwan") {
            return narayangarhRegion
        } else if lower.contains("pokhara") {
            return pokharaRegion
        } else if let coord = coordinate(forCity: city) {
            return MKCoordinateRegion(
                center: coord,
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.09)
            )
        }
        return nepalRegion
    }

    static let nepalRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 27.65, longitude: 84.80),
        span: MKCoordinateSpan(latitudeDelta: 4.2, longitudeDelta: 7.5)
    )

    static let ktmValleyRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 27.700, longitude: 85.340),
        span: MKCoordinateSpan(latitudeDelta: 0.11, longitudeDelta: 0.13)
    )

    static let narayangarhRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 27.694, longitude: 84.432),
        span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.045)
    )

    static let pokharaRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 28.210, longitude: 83.991),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.06)
    )
}

// MARK: - Geo Aggregated Metric Node
struct GeoMetricPoint: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let latitude: Double
    let longitude: Double
    let isVerified: Bool
    let grossNPR: Double
    let ticketsSold: Int
    let capacity: Int
    let showCount: Int
    let onlineTickets: Int
    let boxOfficeTickets: Int

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var occupancyPct: Double {
        guard capacity > 0 else { return 0 }
        return (Double(ticketsSold) / Double(capacity)) * 100.0
    }

    var onlineSharePct: Double {
        let total = onlineTickets + boxOfficeTickets
        guard total > 0 else { return 0 }
        return (Double(onlineTickets) / Double(total)) * 100.0
    }
}

enum GeoDisplayMode: String, CaseIterable, Identifiable {
    case cinemas = "Cinemas"
    case cities = "Cities"
    var id: String { rawValue }
}

enum GeoHeatMetric: String, CaseIterable, Identifiable {
    case gross = "Gross NPR"
    case tickets = "Tickets"
    case occupancy = "Occupancy %"
    var id: String { rawValue }
}

// MARK: - Geospatial Intelligence View
struct QFXGeoIntelligenceView: View {
    @ObservedObject private var storage = QFXStorage.shared
    @ObservedObject private var geoCache = QFXGeoCacheManager.shared

    @State private var displayMode: GeoDisplayMode = .cinemas
    @State private var metric: GeoHeatMetric = .gross
    @State private var selectedCity: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var selectedPointID: String? = nil
    @State private var cameraPosition: MapCameraPosition = .region(QFXGeoDirectory.ktmValleyRegion)

    private var uniqueCinemas: [(cinema: String, city: String)] {
        var seen: Set<String> = []
        var list: [(String, String)] = []
        for show in storage.cachedShowsList {
            let c = show.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
            let city = show.city.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !c.isEmpty else { continue }
            let key = geoCache.cacheKey(forCinema: c, city: city)
            if !seen.contains(key) {
                seen.insert(key)
                list.append((c, city))
            }
        }
        return list
    }

    private var availableCities: [String] {
        let cities = Set(storage.cachedShowsList.map { $0.city.trimmingCharacters(in: .whitespacesAndNewlines) })
            .filter { !$0.isEmpty }
        return ["ALL"] + cities.sorted()
    }

    private var availableMovies: [String] {
        let titles = Set(storage.cachedShowsList.map { $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) })
            .filter { !$0.isEmpty }
        return ["ALL"] + titles.sorted()
    }

    private var filteredShows: [ShowRecord] {
        storage.cachedShowsList.filter { show in
            let matchCity = (selectedCity == "ALL") || show.city.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(selectedCity) == .orderedSame
            let matchMovie = (selectedMovie == "ALL") || show.movie == selectedMovie
            return matchCity && matchMovie
        }
    }

    private var geoPoints: [GeoMetricPoint] {
        let shows = filteredShows
        var buckets: [String: (name: String, subtitle: String, coord: CLLocationCoordinate2D, isVerified: Bool, gross: Double, sold: Int, cap: Int, count: Int, online: Int, bo: Int)] = [:]

        for show in shows {
            let key: String
            let name: String
            let subtitle: String
            let resolved: (coord: CLLocationCoordinate2D, isVerified: Bool)?

            if displayMode == .cities {
                let cityClean = show.city.trimmingCharacters(in: .whitespacesAndNewlines)
                key = cityClean.lowercased()
                name = cityClean.isEmpty ? "Unknown" : cityClean
                subtitle = "City Cluster"
                if let c = QFXGeoDirectory.coordinate(forCity: cityClean) {
                    resolved = (c, true)
                } else {
                    resolved = nil
                }
            } else {
                let cinemaClean = show.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
                let cityClean = show.city.trimmingCharacters(in: .whitespacesAndNewlines)
                key = geoCache.cacheKey(forCinema: cinemaClean, city: cityClean)
                name = cinemaClean.isEmpty ? "Unknown Cinema" : cinemaClean
                subtitle = cityClean
                resolved = geoCache.resolvedCoordinate(forCinema: cinemaClean, city: cityClean)
            }

            guard let valid = resolved else { continue }
            var entry = buckets[key] ?? (name, subtitle, valid.coord, valid.isVerified, 0, 0, 0, 0, 0, 0)
            entry.gross += show.gross_npr
            entry.sold += show.sold_seats
            entry.cap += show.total_seats
            entry.count += 1
            entry.online += show.online_sold
            entry.bo += show.walkin_sold
            buckets[key] = entry
        }

        let mapped = buckets.map { key, v in
            GeoMetricPoint(
                id: key,
                name: v.name,
                subtitle: v.subtitle,
                latitude: v.coord.latitude,
                longitude: v.coord.longitude,
                isVerified: v.isVerified,
                grossNPR: v.gross,
                ticketsSold: v.sold,
                capacity: v.cap,
                showCount: v.count,
                onlineTickets: v.online,
                boxOfficeTickets: v.bo
            )
        }

        return mapped.sorted { metricValue($0) > metricValue($1) }
    }

    private var selectedPoint: GeoMetricPoint? {
        guard let id = selectedPointID else { return nil }
        return geoPoints.first(where: { $0.id == id })
    }

    private var maxMetricValue: Double {
        max(1.0, geoPoints.map { metricValue($0) }.max() ?? 1.0)
    }

    var body: some View {
        let points = geoPoints

        ScrollView {
            VStack(spacing: 12) {
                controlsBar
                quickZoomStrip
                mapCard(points: points)

                if let active = selectedPoint {
                    selectedLocationCard(active)
                }

                rankingsListCard(points: points)
            }
            .padding(12)
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .task {
            await geoCache.resolveMissingCinemas(uniqueCinemas)
        }
    }

    // MARK: Controls
    private var controlsBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Level", selection: $displayMode) {
                    ForEach(GeoDisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: displayMode) { _, newMode in
                    selectedPointID = nil
                    if newMode == .cities && selectedCity == "ALL" {
                        withAnimation { cameraPosition = .region(QFXGeoDirectory.nepalRegion) }
                    }
                }

                Picker("Metric", selection: $metric) {
                    ForEach(GeoHeatMetric.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.menu)
                .tint(Color(hex: "#60A5FA"))
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color(hex: "#1F2937"))
                .cornerRadius(8)
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(availableCities, id: \.self) { city in
                        Button(city == "ALL" ? "All Cities" : city) {
                            selectedCity = city
                            selectedPointID = nil
                            withAnimation {
                                cameraPosition = .region(city == "ALL" ? QFXGeoDirectory.nepalRegion : QFXGeoDirectory.region(forCity: city))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: 11))
                        Text(selectedCity == "ALL" ? "All Cities" : selectedCity)
                            .font(.system(size: 12, weight: .bold))
                            .lineLimit(1)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
                }

                Picker("Movie", selection: $selectedMovie) {
                    ForEach(availableMovies, id: \.self) { title in
                        Text(title == "ALL" ? "All Movies" : title).tag(title)
                    }
                }
                .pickerStyle(.menu)
                .tint(.white)

                Spacer()

                if geoCache.isGeocoding {
                    HStack(spacing: 4) {
                        ProgressView()
                            .scaleEffect(0.65)
                            .tint(Color(hex: "#34D399"))
                        Text(geoCache.progressText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                } else {
                    Button {
                        Task {
                            await geoCache.resolveMissingCinemas(uniqueCinemas, forceRefresh: true)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "location.magnifyingglass")
                                .font(.system(size: 10))
                            Text("Re-pin")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundColor(Color(hex: "#34D399"))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#064E3B").opacity(0.6))
                        .cornerRadius(6)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(hex: "#131926"))
            .cornerRadius(9)
        }
    }

    private var quickZoomStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                zoomChip("🇳🇵 All Nepal") {
                    selectedCity = "ALL"
                    cameraPosition = .region(QFXGeoDirectory.nepalRegion)
                }
                zoomChip("KTM Valley (8)") {
                    selectedCity = "ALL"
                    displayMode = .cinemas
                    cameraPosition = .region(QFXGeoDirectory.ktmValleyRegion)
                }
                zoomChip("Narayangarh (2)") {
                    selectedCity = "Narayangarh"
                    displayMode = .cinemas
                    cameraPosition = .region(QFXGeoDirectory.narayangarhRegion)
                }
                zoomChip("Pokhara") {
                    selectedCity = "Pokhara"
                    displayMode = .cinemas
                    cameraPosition = .region(QFXGeoDirectory.pokharaRegion)
                }
            }
        }
    }

    private func zoomChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation { action() }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(Color(hex: "#E5E7EB"))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(hex: "#1F2937"))
                .cornerRadius(8)
        }
    }

    // MARK: Map Canvas
    private func mapCard(points: [GeoMetricPoint]) -> some View {
        Map(position: $cameraPosition) {
            ForEach(points) { pt in
                let ratio = max(0.08, metricValue(pt) / maxMetricValue)
                let color = heatColor(for: ratio)
                let radiusMeters = (displayMode == .cities ? 14000.0 : 280.0) + (ratio * (displayMode == .cities ? 38000.0 : 750.0))

                MapCircle(center: pt.coordinate, radius: radiusMeters)
                    .foregroundStyle(color.opacity(0.28))
                    .stroke(color.opacity(0.85), lineWidth: selectedPointID == pt.id ? 2.5 : 1.0)

                Annotation("", coordinate: pt.coordinate) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            selectedPointID = pt.id
                        }
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 3) {
                                Text(displayMode == .cinemas ? shortCinemaName(pt.name) : pt.name)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                if displayMode == .cinemas && pt.isVerified {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.system(size: 8))
                                        .foregroundColor(Color(hex: "#6EE7B7"))
                                }
                            }
                            Text(shortBadgeText(pt))
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(selectedPointID == pt.id ? Color(hex: "#2563EB") : color.opacity(0.92))
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.white.opacity(selectedPointID == pt.id ? 0.95 : 0.35), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .frame(height: 380)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color(hex: "#1F2937"), lineWidth: 1)
        )
    }

    // MARK: Selected Node Detail Card
    private func selectedLocationCard(_ pt: GeoMetricPoint) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(pt.name)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                        if displayMode == .cinemas {
                            Text(pt.isVerified ? "Apple Maps" : "Approx")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(pt.isVerified ? Color(hex: "#34D399") : Color(hex: "#FBBF24"))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color(hex: "#1F2937"))
                                .cornerRadius(4)
                        }
                    }
                    Text("\(pt.subtitle) • \(QFXHelpers.fmtNp(pt.showCount)) shows")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
                Spacer()
                Button("Zoom In") {
                    withAnimation {
                        cameraPosition = .region(
                            MKCoordinateRegion(
                                center: pt.coordinate,
                                span: MKCoordinateSpan(
                                    latitudeDelta: displayMode == .cities ? 0.18 : 0.018,
                                    longitudeDelta: displayMode == .cities ? 0.18 : 0.018
                                )
                            )
                        )
                    }
                }
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(hex: "#2563EB"))
                .cornerRadius(7)
            }

            HStack(spacing: 10) {
                statPill("Gross", "NPR \(QFXHelpers.fmtNp(pt.grossNPR))", "#34D399")
                statPill("Tickets", QFXHelpers.fmtNp(pt.ticketsSold), "#60A5FA")
                statPill("Occupancy", String(format: "%.1f%%", pt.occupancyPct), "#FBBF24")
                statPill("Online", String(format: "%.0f%%", pt.onlineSharePct), "#A78BFA")
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color(hex: "#2563EB").opacity(0.6), lineWidth: 1)
        )
    }

    private func statPill(_ label: String, _ value: String, _ hex: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(Color(hex: "#9CA3AF"))
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: hex))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(7)
        .background(Color(hex: "#1F2937"))
        .cornerRadius(8)
    }

    // MARK: Ranked List
    private func rankingsListCard(points: [GeoMetricPoint]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(displayMode == .cinemas ? "Cinema Rankings" : "City Rankings")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(.white)

            ForEach(Array(points.enumerated()), id: \.element.id) { idx, pt in
                Button {
                    selectedPointID = pt.id
                    withAnimation {
                        cameraPosition = .region(
                            MKCoordinateRegion(
                                center: pt.coordinate,
                                span: MKCoordinateSpan(
                                    latitudeDelta: displayMode == .cities ? 0.25 : 0.025,
                                    longitudeDelta: displayMode == .cities ? 0.25 : 0.025
                                )
                            )
                        )
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(pt.name)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                if displayMode == .cinemas && pt.isVerified {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(hex: "#34D399"))
                                }
                            }
                            Text("\(pt.subtitle) • \(QFXHelpers.fmtNp(pt.showCount)) shows • \(String(format: "%.1f%%", pt.occupancyPct)) occ")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }

                        Spacer()

                        Text(shortBadgeText(pt))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                    .padding(10)
                    .background(selectedPointID == pt.id ? Color(hex: "#1E3A8A").opacity(0.45) : Color(hex: "#1F2937"))
                    .cornerRadius(9)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    // MARK: Helpers
    private func metricValue(_ pt: GeoMetricPoint) -> Double {
        switch metric {
        case .gross: return pt.grossNPR
        case .tickets: return Double(pt.ticketsSold)
        case .occupancy: return pt.occupancyPct
        }
    }

    private func shortCinemaName(_ name: String) -> String {
        name.replacingOccurrences(of: "QFX ", with: "")
            .replacingOccurrences(of: "Bhatbhateni ", with: "BBSM ")
            .replacingOccurrences(of: " Mall", with: "")
    }

    private func shortBadgeText(_ pt: GeoMetricPoint) -> String {
        switch metric {
        case .gross:
            return "NPR \(QFXHelpers.fmtNp(pt.grossNPR))"
        case .tickets:
            return "\(QFXHelpers.fmtNp(pt.ticketsSold)) tix"
        case .occupancy:
            return String(format: "%.1f%%", pt.occupancyPct)
        }
    }

    private func heatColor(for ratio: Double) -> Color {
        switch ratio {
        case 0.75...: return Color(hex: "#EF4444")
        case 0.45..<0.75: return Color(hex: "#F59E0B")
        case 0.20..<0.45: return Color(hex: "#10B981")
        default: return Color(hex: "#3B82F6")
        }
    }
}