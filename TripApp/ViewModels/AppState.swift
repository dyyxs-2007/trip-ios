import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppState {
    let api = TripAPIClient()

    // Session & Sync
    var session: ServerSession?
    var userSettings: UserSettings?
    var isSyncing = false
    var isOffline = false
    var lastError: String?
    var lastSyncedAt: Date?

    // Core Data
    var categories: [CategoryItem] = []
    var places: [PlaceItem] = []
    var trips: [TripSummary] = []
    var cachedTripIDs: Set<Int> = []
    var offlineCacheBytes: Int64 = 0

    // Navigation
    var selectedTab: AppTab = .map

    enum AppTab: String, CaseIterable {
        case map, trips, settings
    }

    init() {
        cachedTripIDs = OfflineStore.shared.cachedTripIDs()
        offlineCacheBytes = OfflineStore.shared.totalCacheBytes()
        if let saved = SessionStore.shared.load() {
            self.session = saved
            loadCachedSnapshot()
            Task {
                await api.configure(session: saved)
                await syncAll()
            }
        }
        #if DEBUG
        // Optional automated screenshot helper (Debug builds only)
        let env = ProcessInfo.processInfo.environment
        if let demoURL = env["TRIP_DEMO_URL"], let demoToken = env["TRIP_DEMO_TOKEN"], !demoURL.isEmpty, !demoToken.isEmpty {
            let demoSession = ServerSession(serverURL: demoURL, authMode: .apiToken, username: env["TRIP_DEMO_USER"] ?? "demo", apiToken: demoToken, serverVersion: "1.50.1")
            self.session = demoSession
            SessionStore.shared.save(demoSession)
            if let tabRaw = env["TRIP_DEMO_TAB"], let tab = AppTab(rawValue: tabRaw) {
                self.selectedTab = tab
            }
            Task {
                await api.configure(session: demoSession)
                await syncAll()
            }
        }
        #endif
    }

    var isAuthenticated: Bool { session != nil }

    var baseURL: URL? { session?.baseURL }

    func loadCachedSnapshot() {
        categories = OfflineStore.shared.loadCategories()
        places = OfflineStore.shared.loadPlaces()
        trips = OfflineStore.shared.loadTripSummaries()
        userSettings = OfflineStore.shared.loadUserSettings()
        cachedTripIDs = OfflineStore.shared.cachedTripIDs()
        offlineCacheBytes = OfflineStore.shared.totalCacheBytes()
    }

    func completeLogin(session: ServerSession) async {
        self.session = session
        SessionStore.shared.save(session)
        await api.configure(session: session)
        await syncAll()
    }

    func signOut() {
        SessionStore.shared.clear()
        OfflineStore.shared.clearAll()
        session = nil
        userSettings = nil
        categories = []
        places = []
        trips = []
        cachedTripIDs = []
        offlineCacheBytes = 0
        Task { await api.configure(session: nil) }
    }

    func syncAll() async {
        guard session != nil else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            async let catsTask = api.getCategories()
            async let placesTask = api.getPlaces()
            async let tripsTask = api.getTrips()
            async let settingsTask = api.getUserSettings()

            let (cats, pls, trps, stg) = try await (catsTask, placesTask, tripsTask, settingsTask)
            self.categories = cats
            self.places = pls
            self.trips = trps
            self.userSettings = stg
            self.isOffline = false
            self.lastSyncedAt = Date()

            OfflineStore.shared.saveCategories(cats)
            OfflineStore.shared.savePlaces(pls)
            OfflineStore.shared.saveTripSummaries(trps)
            OfflineStore.shared.saveUserSettings(stg)
            refreshCacheMetrics()
        } catch TripAPIError.httpError(let code, _) where code == 401 {
            lastError = "Authentication expired. Please sign in again."
        } catch {
            // Gracefully stay in offline mode if we already have cached data
            if !places.isEmpty || !trips.isEmpty {
                isOffline = true
            } else {
                lastError = error.localizedDescription
            }
        }
    }

    func refreshCacheMetrics() {
        cachedTripIDs = OfflineStore.shared.cachedTripIDs()
        offlineCacheBytes = OfflineStore.shared.totalCacheBytes()
    }

    // MARK: - Place Mutations

    func createPlace(_ payload: PlaceCreateRequest) async throws -> PlaceItem {
        let created = try await api.createPlace(payload)
        places.insert(created, at: 0)
        OfflineStore.shared.savePlaces(places)
        return created
    }

    func updatePlace(id: Int, _ payload: PlaceUpdateRequest) async throws -> PlaceItem {
        let updated = try await api.updatePlace(id: id, payload)
        if let idx = places.firstIndex(where: { $0.id == id }) {
            places[idx] = updated
        }
        OfflineStore.shared.savePlaces(places)
        return updated
    }

    func toggleVisited(_ place: PlaceItem) async {
        let next = !(place.visited ?? false)
        _ = try? await updatePlace(id: place.id, PlaceUpdateRequest(
            name: nil, lat: nil, lng: nil, place: nil, categoryId: nil,
            allowdog: nil, description: nil, price: nil, duration: nil,
            favorite: nil, visited: next, restroom: nil, links: nil, image: nil
        ))
    }

    func toggleFavorite(_ place: PlaceItem) async {
        let next = !(place.favorite ?? false)
        _ = try? await updatePlace(id: place.id, PlaceUpdateRequest(
            name: nil, lat: nil, lng: nil, place: nil, categoryId: nil,
            allowdog: nil, description: nil, price: nil, duration: nil,
            favorite: next, visited: nil, restroom: nil, links: nil, image: nil
        ))
    }

    func deletePlace(_ place: PlaceItem) async throws {
        try await api.deletePlace(id: place.id)
        places.removeAll { $0.id == place.id }
        OfflineStore.shared.savePlaces(places)
    }

    // MARK: - Offline Trip Download (Full Itinerary + Attachments + Images)

    func downloadTripForOffline(tripId: Int) async throws -> OfflineStore.TripOfflineBundle {
        async let detailTask = api.getTrip(id: tripId)
        async let packingTask = api.getPackingLists(tripId: tripId)
        async let checklistsTask = api.getChecklists(tripId: tripId)
        async let balanceTask = api.getTripBalance(tripId: tripId)

        let detail = try await detailTask
        let packing = (try? await packingTask) ?? []
        let checklists = (try? await checklistsTask) ?? []
        let balance = (try? await balanceTask) ?? [:]

        // Pre-fetch cover image + linked POI images
        var imagePaths: [String] = []
        if let cover = detail.image { imagePaths.append(cover) }
        for p in detail.places {
            if let img = p.image { imagePaths.append(img) }
        }
        for path in Set(imagePaths) {
            if OfflineStore.shared.loadImageData(for: path) == nil,
               let data = try? await api.downloadAsset(path: path) {
                OfflineStore.shared.saveImageData(data, for: path)
            }
        }

        // Pre-fetch all trip PDF/image attachments for Airplane Mode QuickLook viewing
        for att in detail.attachments {
            if !OfflineStore.shared.hasLocalAttachment(tripId: tripId, attachment: att),
               let data = try? await api.downloadAttachment(tripId: tripId, attachmentId: att.id) {
                _ = try? OfflineStore.shared.saveAttachmentData(data, tripId: tripId, attachment: att)
            }
        }

        let bundle = OfflineStore.TripOfflineBundle(
            detail: detail,
            packingLists: packing,
            checklists: checklists,
            balance: balance,
            syncedAt: Date()
        )
        OfflineStore.shared.saveTripBundle(bundle)
        refreshCacheMetrics()
        return bundle
    }
}
