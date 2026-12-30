import Foundation

/// Offline-first local cache stored on disk so users can view POIs, Trips, Itineraries,
/// Bookings, Packing Lists, Checklists, Images, and PDF/Ticket Attachments in Airplane Mode.
public final class OfflineStore: Sendable {
    public static let shared = OfflineStore()

    private let rootURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    private init() {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SessionStore.appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.rootURL = base.appendingPathComponent("TripOfflineCache", isDirectory: true)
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
    }

    public func saveTripBundle(_ bundle: TripOfflineBundle) {
        write(bundle, filename: "trip_\(bundle.detail.id).json")
    }

    public func loadTripBundle(tripId: Int) -> TripOfflineBundle? {
        read(TripOfflineBundle.self, filename: "trip_\(tripId).json")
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
