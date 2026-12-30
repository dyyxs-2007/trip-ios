import SwiftUI
import MapKit
import CoreLocation

final class LocationHelper: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var lastCoordinate: CLLocationCoordinate2D?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestLocation() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        lastCoordinate = locations.last?.coordinate
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

struct PlacesMapView: View {
    @Environment(AppState.self) private var appState
    @StateObject private var locationHelper = LocationHelper()

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var searchText = ""
    @State private var selectedCategoryId: Int? = nil
    @State private var onlyFavorites = false
    @State private var hideVisited = false
    @State private var onlyDogFriendly = false
    @State private var showListMode = false

    @State private var selectedPlace: PlaceItem?
    @State private var showAddPlace = false

    private var filteredPlaces: [PlaceItem] {
        appState.places.filter { p in
            if let catId = selectedCategoryId, p.category.id != catId { return false }
            if onlyFavorites && !(p.favorite ?? false) { return false }
            if hideVisited && (p.visited ?? false) { return false }
            if onlyDogFriendly && !(p.allowdog ?? false) { return false }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let match = p.name.lowercased().contains(q)
                    || p.place.lowercased().contains(q)
                    || (p.description?.lowercased().contains(q) ?? false)
                    || p.category.name.lowercased().contains(q)
                if !match { return false }
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                if showListMode {
                    placesListView
                } else {
                    mapLayer
                }

                VStack(spacing: 10) {
                    floatingTopBar
                    filterStrip
                }
                .padding(.top, 8)
            }
            .overlay(alignment: .bottomTrailing) {
                if !showListMode {
                    mapFloatingControls
                        .padding(.trailing, 16)
                        .padding(.bottom, 20)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedPlace) { place in
                PlaceDetailSheet(place: place)
            }
            .sheet(isPresented: $showAddPlace) {
                PlaceEditorSheet(existingPlace: nil)
            }
            .onChange(of: appState.places.count) { _, _ in
                if !appState.places.isEmpty {
                    fitPlacesCamera()
                }
            }
            .onAppear {
                if !appState.places.isEmpty {
                    fitPlacesCamera()
                }
            }
            .onChange(of: locationHelper.lastCoordinate?.latitude) { _, _ in
                if let coord = locationHelper.lastCoordinate {
                    withAnimation(.easeOut(duration: 0.35)) {
                        cameraPosition = .region(MKCoordinateRegion(
                            center: coord,
                            span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.06)
                        ))
                    }
                }
            }
        }
    }

    // MARK: - Map Layer

    private var mapLayer: some View {
        Map(position: $cameraPosition) {
            UserAnnotation()
            ForEach(filteredPlaces) { place in
                Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lng)) {
                    Button {
                        selectedPlace = place
                    } label: {
                        PlacePinMarker(place: place, baseURL: appState.baseURL)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .ignoresSafeArea(edges: .top)
    }

    // MARK: - Floating Top Bar (Minimalist TRIP Aesthetic)

    private var floatingTopBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search \(appState.places.count) places…", text: $searchText)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)

            Button {
                withAnimation(.easeOut(duration: 0.2)) { showListMode.toggle() }
            } label: {
                Image(systemName: showListMode ? "map" : "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
            }
            .accessibilityLabel(showListMode ? "Show Map" : "Show List")

            Button {
                showAddPlace = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: Color.accentColor.opacity(0.3), radius: 8, y: 3)
            }
            .accessibilityLabel("Add Place")
        }
        .padding(.horizontal, 14)
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if appState.isOffline {
                    Label("Offline", systemImage: "wifi.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(.regularMaterial, in: Capsule())
                }

                filterChip(title: "All (\(appState.places.count))", dotColor: nil, active: selectedCategoryId == nil && !onlyFavorites && !hideVisited) {
                    selectedCategoryId = nil
                    onlyFavorites = false
                    hideVisited = false
                    onlyDogFriendly = false
                }

                filterChip(title: "Favorites", icon: "star.fill", dotColor: .orange, active: onlyFavorites) {
                    onlyFavorites.toggle()
                }

                filterChip(title: "Unvisited", icon: "eye.slash", dotColor: .secondary, active: hideVisited) {
                    hideVisited.toggle()
                }

                if appState.userSettings?.showDogTag != false {
                    filterChip(title: "Dog OK", icon: "pawprint.fill", dotColor: .brown, active: onlyDogFriendly) {
                        onlyDogFriendly.toggle()
                    }
                }

                ForEach(appState.categories) { cat in
                    filterChip(
                        title: cat.name,
                        dotColor: Color(hex: cat.color),
                        active: selectedCategoryId == cat.id
                    ) {
                        selectedCategoryId = (selectedCategoryId == cat.id) ? nil : cat.id
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func filterChip(title: String, icon: String? = nil, dotColor: Color?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(active ? .white : (dotColor ?? .primary))
                } else if let dotColor {
                    Circle()
                        .fill(active ? .white : dotColor)
                        .frame(width: 8, height: 8)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .foregroundStyle(active ? .white : .primary)
            .background(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial), in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(active ? 0 : 0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
    }

    private var mapFloatingControls: some View {
        VStack(spacing: 10) {
            Button {
                locationHelper.requestLocation()
            } label: {
                Image(systemName: "location.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            }
            .accessibilityLabel("Center on my location")

            Button {
                fitPlacesCamera()
            } label: {
                Image(systemName: "scope")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            }
            .accessibilityLabel("Fit all places")
        }
    }

    // MARK: - List View Mode

    private var placesListView: some View {
        List {
            Section {
                ForEach(filteredPlaces) { place in
                    Button {
                        selectedPlace = place
                    } label: {
                        HStack(spacing: 12) {
                            PlaceThumbnail(place: place, baseURL: appState.baseURL, size: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(place.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if place.favorite == true {
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                    if place.visited == true {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(place.place)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(place.category.name)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color(hex: place.category.color).opacity(0.15), in: Capsule())
                                        .foregroundStyle(Color(hex: place.category.color))
                                    if let price = place.price, price > 0 {
                                        Text("\(Int(price)) \(appState.userSettings?.currency ?? "€")")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Spacer().frame(height: 92)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await appState.syncAll()
        }
    }

    private func fitPlacesCamera() {
        let targets = filteredPlaces.isEmpty ? appState.places : filteredPlaces
        guard !targets.isEmpty else { return }
        if targets.count == 1, let only = targets.first {
            cameraPosition = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: only.lat, longitude: only.lng),
                span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
            ))
            return
        }
        let lats = targets.map(\.lat)
        let lngs = targets.map(\.lng)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else { return }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2)
        let latDelta = max(0.03, (maxLat - minLat) * 1.65)
        let lngDelta = max(0.03, (maxLng - minLng) * 1.65)
        withAnimation(.easeOut(duration: 0.3)) {
            cameraPosition = .region(MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: min(latDelta, 120), longitudeDelta: min(lngDelta, 120))
            ))
        }
    }
}

/// TRIP's iconic circular photo pin with colored category ring (matching sc_map.jpg / sc_trip.jpg).
struct PlacePinMarker: View {
    let place: PlaceItem
    let baseURL: URL?

    var body: some View {
        let catColor = Color(hex: place.category.color)
        ZStack(alignment: .topTrailing) {
            ZStack {
                Circle()
                    .fill(.white)
                    .frame(width: 40, height: 40)
                    .shadow(color: .black.opacity(0.22), radius: 4, y: 2)

                CachedAsyncImage(remotePath: place.image, baseURL: baseURL) {
                    Circle()
                        .fill(catColor.opacity(0.18))
                        .overlay {
                            Image(systemName: "mappin")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(catColor)
                        }
                }
                .frame(width: 34, height: 34)
                .clipShape(Circle())
                .saturation(place.visited == true ? 0.15 : 1.0)
                .overlay(Circle().stroke(catColor, lineWidth: 2.5))
            }

            if place.favorite == true {
                Image(systemName: "star.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(3)
                    .background(.white, in: Circle())
                    .offset(x: 4, y: -4)
            }
        }
    }
}

struct PlaceThumbnail: View {
    let place: PlaceItem
    let baseURL: URL?
    let size: CGFloat

    var body: some View {
        let catColor = Color(hex: place.category.color)
        CachedAsyncImage(remotePath: place.image, baseURL: baseURL) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(catColor.opacity(0.14))
                .overlay {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(catColor)
                }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
