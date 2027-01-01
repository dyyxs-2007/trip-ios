import Foundation
import Network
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
    var isSyncingOfflineTrips = false
    var isOffline = false
    var lastError: String?
    var lastSyncedAt: Date?

    // Core Data
    var categories: [CategoryItem] = []
    var places: [PlaceItem] = []
    var trips: [TripSummary] = []
    var cachedTripIDs: Set<Int> = []
    var offlineCacheBytes: Int64 = 0
    var pendingMutationCount: Int = 0

    // Navigation
    var selectedTab: AppTab = .map

    private let pathMonitor = NWPathMonitor()
    private var wasNetworkUnavailable = false

    enum AppTab: String, CaseIterable {
        case map, trips, settings
    }

    init() {
        cachedTripIDs = OfflineStore.shared.cachedTripIDs()
        offlineCacheBytes = OfflineStore.shared.totalCacheBytes()
        pendingMutationCount = OfflineStore.shared.loadPendingMutations().count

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

        startNetworkMonitoring()
    }

    var isAuthenticated: Bool { session != nil }

    var baseURL: URL? { session?.baseURL }

    private func startNetworkMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if online && (self.wasNetworkUnavailable || self.isOffline || self.pendingMutationCount > 0) {
                    self.wasNetworkUnavailable = false
                    if self.session != nil {
                        await self.flushPendingMutations()
                        await self.syncAll(refreshPinnedOfflineTrips: true)
                    }
                } else if !online {
                    self.wasNetworkUnavailable = true
                    self.isOffline = true
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "org.itskovacs.trip.ios.netmonitor"))
    }

    func loadCachedSnapshot() {
        categories = OfflineStore.shared.loadCategories()
        places = OfflineStore.shared.loadPlaces()
        trips = OfflineStore.shared.loadTripSummaries()
        userSettings = OfflineStore.shared.loadUserSettings()
        refreshCacheMetrics()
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
        pendingMutationCount = 0
        Task { await api.configure(session: nil) }
    }

    func syncAll(refreshPinnedOfflineTrips: Bool = false) async {
        guard session != nil else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        // Always try flushing any queued offline edits first so fresh pulls reflect them
        await flushPendingMutations()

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

            if refreshPinnedOfflineTrips && !cachedTripIDs.isEmpty {
                await syncAllOfflineTrips()
            }
        } catch TripAPIError.httpError(let code, _) where code == 401 {
            lastError = "Authentication expired. Please sign in again."
        } catch {
            // Never evict or wipe cached data when connectivity drops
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
        pendingMutationCount = OfflineStore.shared.loadPendingMutations().count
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

    // MARK: - Offline-Capable Quick Note & List Mutations

    /// Attempts live write; on network failure queues locally so on-the-go note edits and checklist toggles never get lost.
    /// Returns `true` if synced immediately, `false` if queued offline.
    @discardableResult
    func performOrQueue(_ kind: PendingMutation.Kind) async -> Bool {
        do {
            try await executeMutation(kind)
            isOffline = false
            return true
        } catch {
            OfflineStore.shared.enqueueMutation(PendingMutation(kind: kind))
            isOffline = true
            refreshCacheMetrics()
            return false
        }
    }

    func flushPendingMutations() async {
        let pending = OfflineStore.shared.loadPendingMutations()
        guard !pending.isEmpty else {
            pendingMutationCount = 0
            return
        }
        for item in pending {
            do {
                try await executeMutation(item.kind)
                OfflineStore.shared.removeMutation(id: item.id)
            } catch TripAPIError.httpError(let code, _) where (400...499).contains(code) && code != 401 {
                // Resource deleted or invalid on server; drop stale mutation so it doesn't block queue
                OfflineStore.shared.removeMutation(id: item.id)
            } catch {
                // Still offline — keep remaining queue intact for next reconnect
                isOffline = true
                break
            }
        }
        refreshCacheMetrics()
    }

    private func executeMutation(_ kind: PendingMutation.Kind) async throws {
        switch kind {
        case .tripNotes(let tripId, let notes):
            _ = try await api.updateTripNotes(tripId: tripId, notes: notes)
        case .dayNotes(let tripId, let dayId, let label, let notes):
            _ = try await api.updateDayNotes(tripId: tripId, dayId: dayId, label: label, notes: notes)
        case .itemComment(let tripId, let dayId, let itemId, let comment):
            _ = try await api.updateItemComment(tripId: tripId, dayId: dayId, itemId: itemId, comment: comment)
        case .packingToggle(let tripId, let listId, let itemId, let text, let qt, let category, let packed):
            _ = try await api.updatePackingEntry(
                tripId: tripId, listId: listId, itemId: itemId,
                PackingListEntryUpdateRequest(text: text, qt: qt, category: category, packed: packed)
            )
        case .checklistToggle(let tripId, let listId, let itemId, let text, let checked):
            _ = try await api.updateChecklistEntry(
                tripId: tripId, listId: listId, itemId: itemId,
                ChecklistEntryUpdateRequest(text: text, checked: checked)
            )
        }
    }

    // MARK: - Multi-Trip Offline Download ("The Whole Lot" — Itinerary, Images & All Attachments)

    func downloadTripForOffline(tripId: Int) async throws -> OfflineStore.TripOfflineBundle {
        // Flush queued edits first so we don't overwrite pending changes with stale server data
        await flushPendingMutations()

        async let detailTask = api.getTrip(id: tripId)
        async let packingTask = api.getPackingLists(tripId: tripId)
        async let checklistsTask = api.getChecklists(tripId: tripId)
        async let balanceTask = api.getTripBalance(tripId: tripId)

        let detail = try await detailTask
        let packing = (try? await packingTask) ?? []
        let checklists = (try? await checklistsTask) ?? []
        let balance = (try? await balanceTask) ?? [:]

        // Collect EVERY image across the trip: cover, linked places, and every itinerary item's image gallery
        var imagePaths: Set<String> = []
        if let cover = detail.image { imagePaths.insert(cover) }
        for p in detail.places {
            if let img = p.image { imagePaths.insert(img) }
        }
        for day in detail.days {
            for item in day.items {
                if let img = item.image { imagePaths.insert(img) }
                for galleryImg in item.images ?? [] {
                    imagePaths.insert(galleryImg.url)
                }
                if let pImg = item.place?.image { imagePaths.insert(pImg) }
            }
        }
        for path in imagePaths {
            if OfflineStore.shared.loadImageData(for: path) == nil,
               let data = try? await api.downloadAsset(path: path) {
                OfflineStore.shared.saveImageData(data, for: path)
            }
        }

        // Collect EVERY attachment across trip root, itinerary items, and bookings
        var allAttachmentsById: [Int: TripAttachment] = [:]
        for att in detail.attachments { allAttachmentsById[att.id] = att }
        for day in detail.days {
            for item in day.items {
                for att in item.attachments { allAttachmentsById[att.id] = att }
            }
            for booking in day.bookings {
                for att in booking.attachments { allAttachmentsById[att.id] = att }
            }
        }
        for att in allAttachmentsById.values {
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

    func syncAllOfflineTrips() async {
        let pinned = Array(cachedTripIDs)
        guard !pinned.isEmpty, !isSyncingOfflineTrips else { return }
        isSyncingOfflineTrips = true
        defer { isSyncingOfflineTrips = false }
        await flushPendingMutations()
        for tid in pinned {
            // Silently refresh each pinned trip; on failure keep existing cache intact
            _ = try? await downloadTripForOffline(tripId: tid)
        }
        refreshCacheMetrics()
    }

    func unpinOfflineTrip(tripId: Int) {
        OfflineStore.shared.removeTripBundle(tripId: tripId)
        refreshCacheMetrics()
    }
}
