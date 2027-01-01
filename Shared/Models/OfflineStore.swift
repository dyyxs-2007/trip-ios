import Foundation

/// Queued offline edit flushed automatically once connectivity returns.
public struct PendingMutation: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        case tripNotes(tripId: Int, notes: String)
        case dayNotes(tripId: Int, dayId: Int, label: String, notes: String)
        case itemComment(tripId: Int, dayId: Int, itemId: Int, comment: String)
        case packingToggle(tripId: Int, listId: Int, itemId: Int, text: String?, qt: Int?, category: PackingCategory?, packed: Bool)
        case checklistToggle(tripId: Int, listId: Int, itemId: Int, text: String?, checked: Bool)
    }

    public let id: String
    public let createdAt: Date
    public let kind: Kind

    /// Stable target key used to coalesce repeated offline edits to the same note or checkbox.
    public var dedupKey: String {
        switch kind {
        case .tripNotes(let tripId, _):
            return "trip_notes_\(tripId)"
        case .dayNotes(let tripId, let dayId, _, _):
            return "day_notes_\(tripId)_\(dayId)"
        case .itemComment(let tripId, let dayId, let itemId, _):
            return "item_comment_\(tripId)_\(dayId)_\(itemId)"
        case .packingToggle(let tripId, let listId, let itemId, _, _, _, _):
            return "packing_\(tripId)_\(listId)_\(itemId)"
        case .checklistToggle(let tripId, let listId, let itemId, _, _):
            return "checklist_\(tripId)_\(listId)_\(itemId)"
        }
    }

    public var tripId: Int {
        switch kind {
        case .tripNotes(let t, _),
             .dayNotes(let t, _, _, _),
             .itemComment(let t, _, _, _),
             .packingToggle(let t, _, _, _, _, _, _),
             .checklistToggle(let t, _, _, _, _):
            return t
        }
    }

    public init(kind: Kind, createdAt: Date = Date()) {
        self.id = UUID().uuidString
        self.createdAt = createdAt
        self.kind = kind
    }
}

/// Offline-first local cache stored on disk so users can view POIs, Trips, Itineraries,
/// Bookings, Packing Lists, Checklists, Images, and PDF/Ticket Attachments in Airplane Mode,
/// and edit notes / check off list items offline with automatic sync when back online.
public final class OfflineStore: Sendable {
    public static let shared = OfflineStore()

    private let rootURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    public init(customRootURL: URL? = nil) {
        if let customRootURL {
            self.rootURL = customRootURL
        } else {
            let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SessionStore.appGroupID)
                ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.rootURL = base.appendingPathComponent("TripOfflineCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    public var attachmentsDirectory: URL {
        rootURL.appendingPathComponent("attachments", isDirectory: true)
    }

    public var imagesDirectory: URL {
        rootURL.appendingPathComponent("images", isDirectory: true)
    }

    // MARK: - Snapshots

    public func savePlaces(_ places: [PlaceItem]) {
        write(places, filename: "places.json")
    }

    public func loadPlaces() -> [PlaceItem] {
        read([PlaceItem].self, filename: "places.json") ?? []
    }

    public func saveCategories(_ categories: [CategoryItem]) {
        write(categories, filename: "categories.json")
    }

    public func loadCategories() -> [CategoryItem] {
        read([CategoryItem].self, filename: "categories.json") ?? []
    }

    public func saveTripSummaries(_ trips: [TripSummary]) {
        write(trips, filename: "trips.json")
    }

    public func loadTripSummaries() -> [TripSummary] {
        read([TripSummary].self, filename: "trips.json") ?? []
    }

    public func saveUserSettings(_ settings: UserSettings) {
        write(settings, filename: "user_settings.json")
    }

    public func loadUserSettings() -> UserSettings? {
        read(UserSettings.self, filename: "user_settings.json")
    }

    public struct TripOfflineBundle: Codable, Sendable {
        public let detail: TripDetail
        public let packingLists: [PackingList]
        public let checklists: [TripChecklist]
        public let balance: [String: TripBalanceEntry]
        public let syncedAt: Date

        public init(
            detail: TripDetail,
            packingLists: [PackingList],
            checklists: [TripChecklist],
            balance: [String: TripBalanceEntry],
            syncedAt: Date
        ) {
            self.detail = detail
            self.packingLists = packingLists
            self.checklists = checklists
            self.balance = balance
            self.syncedAt = syncedAt
        }
    }

    public func saveTripBundle(_ bundle: TripOfflineBundle) {
        write(bundle, filename: "trip_\(bundle.detail.id).json")
    }

    public func loadTripBundle(tripId: Int) -> TripOfflineBundle? {
        read(TripOfflineBundle.self, filename: "trip_\(tripId).json")
    }

    public func removeTripBundle(tripId: Int) {
        try? FileManager.default.removeItem(at: rootURL.appendingPathComponent("trip_\(tripId).json"))
        // Also prune cached attachments belonging to this trip
        let prefix = "\(tripId)_"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: attachmentsDirectory.path)) ?? []
        for f in files where f.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: attachmentsDirectory.appendingPathComponent(f))
        }
    }

    public func isTripCachedOffline(tripId: Int) -> Bool {
        FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("trip_\(tripId).json").path)
    }

    public func cachedTripIDs() -> Set<Int> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: rootURL.path)) ?? []
        var ids = Set<Int>()
        for f in files where f.hasPrefix("trip_") && f.hasSuffix(".json") {
            let trimmed = f.dropFirst(5).dropLast(5)
            if let id = Int(trimmed) { ids.insert(id) }
        }
        return ids
    }

    // MARK: - Pending Offline Mutations Queue

    public func loadPendingMutations() -> [PendingMutation] {
        read([PendingMutation].self, filename: "pending_mutations.json") ?? []
    }

    public func enqueueMutation(_ mutation: PendingMutation) {
        var current = loadPendingMutations()
        current.removeAll { $0.dedupKey == mutation.dedupKey }
        current.append(mutation)
        write(current, filename: "pending_mutations.json")
        applyMutationLocallyToCachedBundle(mutation)
    }

    public func removeMutation(id: String) {
        var current = loadPendingMutations()
        current.removeAll { $0.id == id }
        write(current, filename: "pending_mutations.json")
    }

    public func clearPendingMutations() {
        write([PendingMutation](), filename: "pending_mutations.json")
    }

    /// Patches the locally stored TripOfflineBundle immediately so offline edits survive app restarts.
    private func applyMutationLocallyToCachedBundle(_ mutation: PendingMutation) {
        guard let existing = loadTripBundle(tripId: mutation.tripId) else { return }
        var detail = existing.detail
        var packingLists = existing.packingLists
        var checklists = existing.checklists

        switch mutation.kind {
        case .tripNotes(_, let notes):
            detail = TripDetail(
                id: detail.id, name: detail.name, archived: detail.archived,
                currency: detail.currency, notes: notes, archivalReview: detail.archivalReview,
                image: detail.image, imageId: detail.imageId, days: detail.days,
                places: detail.places, collaborators: detail.collaborators,
                shared: detail.shared, attachments: detail.attachments
            )
        case .dayNotes(_, let dayId, _, let notes):
            let updatedDays = detail.days.map { day in
                day.id == dayId
                    ? TripDay(id: day.id, label: day.label, dt: day.dt, notes: notes, items: day.items, bookings: day.bookings)
                    : day
            }
            detail = TripDetail(
                id: detail.id, name: detail.name, archived: detail.archived,
                currency: detail.currency, notes: detail.notes, archivalReview: detail.archivalReview,
                image: detail.image, imageId: detail.imageId, days: updatedDays,
                places: detail.places, collaborators: detail.collaborators,
                shared: detail.shared, attachments: detail.attachments
            )
        case .itemComment(_, let dayId, let itemId, let comment):
            let updatedDays = detail.days.map { day -> TripDay in
                guard day.id == dayId else { return day }
                let updatedItems = day.items.map { item -> TripItem in
                    guard item.id == itemId else { return item }
                    return TripItem(
                        id: item.id, time: item.time, text: item.text, comment: comment,
                        lat: item.lat, lng: item.lng, price: item.price, dayId: item.dayId,
                        status: item.status, place: item.place, image: item.image,
                        imageId: item.imageId, images: item.images, gpx: item.gpx,
                        paidBy: item.paidBy, links: item.links, attachments: item.attachments
                    )
                }
                return TripDay(id: day.id, label: day.label, dt: day.dt, notes: day.notes, items: updatedItems, bookings: day.bookings)
            }
            detail = TripDetail(
                id: detail.id, name: detail.name, archived: detail.archived,
                currency: detail.currency, notes: detail.notes, archivalReview: detail.archivalReview,
                image: detail.image, imageId: detail.imageId, days: updatedDays,
                places: detail.places, collaborators: detail.collaborators,
                shared: detail.shared, attachments: detail.attachments
            )
        case .packingToggle(_, let listId, let itemId, _, _, _, let packed):
            if let lIdx = packingLists.firstIndex(where: { $0.id == listId }),
               let iIdx = packingLists[lIdx].items.firstIndex(where: { $0.id == itemId }) {
                packingLists[lIdx].items[iIdx].packed = packed
            }
        case .checklistToggle(_, let listId, let itemId, _, let checked):
            if let lIdx = checklists.firstIndex(where: { $0.id == listId }),
               let iIdx = checklists[lIdx].items.firstIndex(where: { $0.id == itemId }) {
                checklists[lIdx].items[iIdx].checked = checked
            }
        }

        saveTripBundle(TripOfflineBundle(
            detail: detail,
            packingLists: packingLists,
            checklists: checklists,
            balance: existing.balance,
            syncedAt: existing.syncedAt
        ))
    }

    // MARK: - Attachment & Image Binary Cache

    public func localAttachmentURL(tripId: Int, attachment: TripAttachment) -> URL {
        let safeName = attachment.filename.replacingOccurrences(of: "/", with: "_")
        return attachmentsDirectory.appendingPathComponent("\(tripId)_\(attachment.id)_\(safeName)")
    }

    public func hasLocalAttachment(tripId: Int, attachment: TripAttachment) -> Bool {
        FileManager.default.fileExists(atPath: localAttachmentURL(tripId: tripId, attachment: attachment).path)
    }

    public func saveAttachmentData(_ data: Data, tripId: Int, attachment: TripAttachment) throws -> URL {
        let url = localAttachmentURL(tripId: tripId, attachment: attachment)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func cachedImageURL(for remotePath: String) -> URL {
        let safe = Data(remotePath.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
        return imagesDirectory.appendingPathComponent(safe)
    }

    public func loadImageData(for remotePath: String) -> Data? {
        try? Data(contentsOf: cachedImageURL(for: remotePath))
    }

    public func saveImageData(_ data: Data, for remotePath: String) {
        try? data.write(to: cachedImageURL(for: remotePath), options: .atomic)
    }

    // MARK: - Storage Accounting & Cleanup

    public func totalCacheBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public func clearAll() {
        try? FileManager.default.removeItem(at: rootURL)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Helpers

    private func write<T: Encodable>(_ value: T, filename: String) {
        if let data = try? encoder.encode(value) {
            try? data.write(to: rootURL.appendingPathComponent(filename), options: .atomic)
        }
    }

    private func read<T: Decodable>(_ type: T.Type, filename: String) -> T? {
        guard let data = try? Data(contentsOf: rootURL.appendingPathComponent(filename)) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}
