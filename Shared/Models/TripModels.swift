import Foundation

// MARK: - Server Info & Auth DTOs (Aligned with itskovacs/trip v1.50.1)

public struct ServerInfo: Codable, Sendable {
    public let version: String
}

public struct AuthParams: Codable, Sendable {
    public let oidc: String?
    public let registerEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case oidc
        case registerEnabled = "register_enabled"
    }
}

public struct TokenPair: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
    }
}

public struct PendingTOTP: Codable, Sendable {
    public let pendingCode: String
    public let username: String

    enum CodingKeys: String, CodingKey {
        case pendingCode = "pending_code"
        case username
    }
}

public enum LoginOutcome: Sendable {
    case authenticated(TokenPair)
    case requiresTOTP(PendingTOTP)
}

public struct RefreshedAccessToken: Codable, Sendable {
    public let accessToken: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
    }
}

// MARK: - User Settings

public struct UserSettings: Codable, Sendable, Equatable {
    public let username: String
    public var mapLat: Double
    public var mapLng: Double
    public var currency: String
    public var doNotDisplay: [String]
    public var tileLayer: String?
    public var modeLowNetwork: Bool?
    public var modeDark: Bool?
    public var modeGpxInPlace: Bool?
    public var modeDisplayVisited: Bool?
    public var modeMapPosition: Bool?
    public var showDogTag: Bool?
    public var fetchLinkTitles: Bool?
    public var totpEnabled: Bool
    public var googleApiKey: Bool
    public var appriseWebhookUrl: Bool
    public var apiToken: Bool
    public var mapProvider: String
    public var duplicateDist: Int?
    public var isAdmin: Bool
    public var language: String?

    enum CodingKeys: String, CodingKey {
        case username
        case mapLat = "map_lat"
        case mapLng = "map_lng"
        case currency
        case doNotDisplay = "do_not_display"
        case tileLayer = "tile_layer"
        case modeLowNetwork = "mode_low_network"
        case modeDark = "mode_dark"
        case modeGpxInPlace = "mode_gpx_in_place"
        case modeDisplayVisited = "mode_display_visited"
        case modeMapPosition = "mode_map_position"
        case showDogTag = "show_dog_tag"
        case fetchLinkTitles = "fetch_link_titles"
        case totpEnabled = "totp_enabled"
        case googleApiKey = "google_apikey"
        case appriseWebhookUrl = "apprise_webhook_url"
        case apiToken = "api_token"
        case mapProvider = "map_provider"
        case duplicateDist = "duplicate_dist"
        case isAdmin = "is_admin"
        case language
    }
}

// MARK: - Links Union (supports both plain String and {url, title} LinkItem)

public struct TripLink: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let title: String?

    public init(url: String, title: String? = nil) {
        self.url = url
        self.title = title
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let raw = try? single.decode(String.self) {
            self.url = raw
            self.title = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.url = try container.decode(String.self, forKey: .url)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
    }

    public func encode(to encoder: Encoder) throws {
        if let title, !title.isEmpty {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(url, forKey: .url)
            try container.encode(title, forKey: .title)
        } else {
            var single = encoder.singleValueContainer()
            try single.encode(url)
        }
    }

    enum CodingKeys: String, CodingKey {
        case url, title
    }

    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        let lower = url.lowercased()
        if lower.hasPrefix("mailto:") {
            return String(url.dropFirst(7))
        }
        if lower.hasPrefix("tel:") {
            return String(url.dropFirst(4))
        }
        if lower.hasPrefix("maps://") || lower.contains("maps.apple.com") {
            return "Apple Maps Route"
        }
        if lower.hasPrefix("comgooglemaps://")
            || lower.contains("maps.google.")
            || lower.contains("google.com/maps")
            || lower.contains("maps.app.goo.gl") {
            return "Google Maps"
        }
        if let host = URL(string: url)?.host {
            return host.replacingOccurrences(of: "www.", with: "")
        }
        return url
    }

    public var sfSymbol: String {
        let lower = url.lowercased()
        if lower.hasPrefix("tel:") { return "phone.fill" }
        if lower.hasPrefix("mailto:") { return "envelope.fill" }
        if lower.hasPrefix("maps://")
            || lower.hasPrefix("comgooglemaps://")
            || lower.contains("maps.apple.com")
            || lower.contains("maps.google.")
            || lower.contains("google.com/maps")
            || lower.contains("maps.app.goo.gl")
            || lower.contains("goo.gl/maps") {
            return "map.fill"
        }
        return "link"
    }
}

public enum TripDateFormatting {
    private static let isoDateParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE"
        return f
    }()

    /// Formats "2026-11-12" into "Thu · 2026-11-12" for quick visual scanning in multi-day itineraries.
    public static func dayHeaderDate(_ ymd: String?) -> String? {
        guard let ymd, !ymd.isEmpty else { return nil }
        guard let date = isoDateParser.date(from: ymd) else { return ymd }
        let wd = weekdayFormatter.string(from: date)
        return "\(wd) · \(ymd)"
    }
}

// MARK: - Categories & Places

public struct CategoryItem: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let image: String?
    public let imageId: Int?
    public let color: String

    enum CodingKeys: String, CodingKey {
        case id, name, image, color
        case imageId = "image_id"
    }
}

public struct CategoryCreateRequest: Codable, Sendable {
    public let name: String
    public let color: String?
    public let image: String?
}

public struct PlaceItem: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let lat: Double
    public let lng: Double
    public let place: String
    public let category: CategoryItem
    public let allowdog: Bool?
    public let description: String?
    public let price: Double?
    public let duration: Int?
    public let favorite: Bool?
    public let visited: Bool?
    public let gpx: String?
    public let restroom: Bool?
    public let links: [TripLink]?
    public let image: String?
    public let imageId: Int?
    public let user: String
    public let tripCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, lat, lng, place, category, allowdog, description, price, duration, favorite, visited, gpx, restroom, links, image, user
        case imageId = "image_id"
        case tripCount = "trip_count"
    }
}

public struct PlaceCreateRequest: Codable, Sendable {
    public let name: String
    public let lat: Double
    public let lng: Double
    public let place: String
    public let categoryId: Int
    public let allowdog: Bool?
    public let description: String?
    public let price: Double?
    public let duration: Int?
    public let favorite: Bool?
    public let visited: Bool?
    public let restroom: Bool?
    public let links: [String]?
    public let image: String?

    enum CodingKeys: String, CodingKey {
        case name, lat, lng, place, allowdog, description, price, duration, favorite, visited, restroom, links, image
        case categoryId = "category_id"
    }
}

public struct PlaceUpdateRequest: Codable, Sendable {
    public let name: String?
    public let lat: Double?
    public let lng: Double?
    public let place: String?
    public let categoryId: Int?
    public let allowdog: Bool?
    public let description: String?
    public let price: Double?
    public let duration: Int?
    public let favorite: Bool?
    public let visited: Bool?
    public let restroom: Bool?
    public let links: [String]?
    public let image: String?

    enum CodingKeys: String, CodingKey {
        case name, lat, lng, place, allowdog, description, price, duration, favorite, visited, restroom, links, image
        case categoryId = "category_id"
    }
}

public struct ProviderPlaceResult: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(name ?? "")_\(lat ?? 0)_\(lng ?? 0)" }
    public let name: String?
    public let place: String?
    public let category: String?
    public let lat: Double?
    public let lng: Double?
    public let price: Double?
    public let allowdog: Bool?
    public let description: String?
    public let types: [String]?
    public let image: String?
    public let restroom: Bool?
    public let links: [String]?
}

// MARK: - Trips, Days, Items, Bookings, Attachments & Lists

public enum TripItemStatus: String, Codable, CaseIterable, Sendable {
    case pending = "pending"
    case booked = "booked"
    case constraint = "constraint"
    case optional = "optional"

    public var label: String {
        switch self {
        case .pending: return "Pending"
        case .booked: return "Confirmed"
        case .constraint: return "Fixed"
        case .optional: return "Optional"
        }
    }
}

public enum BookingType: String, Codable, CaseIterable, Sendable {
    case flight, car, hotel, activity, train, boat, generic

    public var label: String {
        switch self {
        case .flight: return "Flight"
        case .car: return "Car"
        case .hotel: return "Hotel"
        case .activity: return "Activity"
        case .train: return "Train"
        case .boat: return "Boat"
        case .generic: return "Booking"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .flight: return "airplane"
        case .car: return "car.fill"
        case .hotel: return "bed.double.fill"
        case .activity: return "ticket.fill"
        case .train: return "tram.fill"
        case .boat: return "ferry.fill"
        case .generic: return "bookmark.fill"
        }
    }
}

public enum PackingCategory: String, Codable, CaseIterable, Sendable {
    case clothes, toiletries, tech, documents, other

    public var label: String {
        switch self {
        case .clothes: return "Clothes"
        case .toiletries: return "Toiletries"
        case .tech: return "Tech"
        case .documents: return "Documents"
        case .other: return "Other"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .clothes: return "tshirt"
        case .toiletries: return "drop"
        case .tech: return "bolt"
        case .documents: return "doc.text"
        case .other: return "shippingbox"
        }
    }
}

public struct ImageAsset: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let url: String
}

public struct TripMember: Codable, Hashable, Identifiable, Sendable {
    public var id: String { user }
    public let user: String
    public let invitedBy: String?
    public let invitedAt: String?
    public let joinedAt: String?

    enum CodingKeys: String, CodingKey {
        case user
        case invitedBy = "invited_by"
        case invitedAt = "invited_at"
        case joinedAt = "joined_at"
    }
}

public struct TripSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let archived: Bool?
    public let currency: String?
    public let notes: String?
    public let archivalReview: String?
    public let image: String?
    public let imageId: Int?
    public let days: Int
    public let collaborators: [TripMember]

    enum CodingKeys: String, CodingKey {
        case id, name, archived, currency, notes, image, days, collaborators
        case archivalReview = "archival_review"
        case imageId = "image_id"
    }
}

public struct TripAttachment: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let filename: String
    public let fileSize: Int
    public let storedFilename: String
    public let uploadedBy: String

    enum CodingKeys: String, CodingKey {
        case id, filename
        case fileSize = "file_size"
        case storedFilename = "stored_filename"
        case uploadedBy = "uploaded_by"
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
    }
}

public struct TripBooking: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let type: BookingType
    public let label: String
    public let reference: String?
    public let notes: String?
    public let dayId: Int
    public let attachments: [TripAttachment]

    enum CodingKeys: String, CodingKey {
        case id, type, label, reference, notes, attachments
        case dayId = "day_id"
    }
}

public struct TripItem: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let time: String?
    public let text: String
    public let comment: String?
    public let lat: Double?
    public let lng: Double?
    public let price: Double?
    public let dayId: Int
    public let status: TripItemStatus?
    public let place: PlaceItem?
    public let image: String?
    public let imageId: Int?
    public let images: [ImageAsset]?
    public let gpx: String?
    public let paidBy: String?
    public let links: [TripLink]?
    public let attachments: [TripAttachment]

    enum CodingKeys: String, CodingKey {
        case id, time, text, comment, lat, lng, price, status, place, image, images, gpx, links, attachments
        case dayId = "day_id"
        case imageId = "image_id"
        case paidBy = "paid_by"
    }

    public var resolvedCoordinate: (Double, Double)? {
        if let lat, let lng { return (lat, lng) }
        if let p = place { return (p.lat, p.lng) }
        return nil
    }
}

public struct TripDay: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let label: String
    public let dt: String?
    public let notes: String?
    public let items: [TripItem]
    public let bookings: [TripBooking]
}

public struct TripDetail: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let archived: Bool?
    public let currency: String?
    public let notes: String?
    public let archivalReview: String?
    public let image: String?
    public let imageId: Int?
    public let days: [TripDay]
    public let places: [PlaceItem]
    public let collaborators: [TripMember]
    public let shared: Bool
    public let attachments: [TripAttachment]

    enum CodingKeys: String, CodingKey {
        case id, name, archived, currency, notes, image, days, places, collaborators, shared, attachments
        case archivalReview = "archival_review"
        case imageId = "image_id"
    }

    public var totalEstimatedCost: Double {
        days.flatMap(\.items).compactMap(\.price).reduce(0, +)
    }
}

public struct TripBalanceEntry: Codable, Hashable, Sendable {
    public let balance: Double
    public let paid: Double
}

public struct TripShareDetails: Codable, Sendable {
    public let url: String
    public let isFullAccess: Bool?

    enum CodingKeys: String, CodingKey {
        case url
        case isFullAccess = "is_full_access"
    }
}

public struct TripCalendarDetails: Codable, Sendable {
    public let url: String
}

// MARK: - Packing Lists & Checklists (v1.50+ Multi-list Models)

public struct PackingListEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var text: String?
    public var qt: Int?
    public var category: PackingCategory?
    public var packed: Bool?
}

public struct PackingList: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public var items: [PackingListEntry]
}

public struct ChecklistEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public var text: String?
    public var checked: Bool?
    public var notifyDt: String?

    enum CodingKeys: String, CodingKey {
        case id, text, checked
        case notifyDt = "notify_dt"
    }
}

public struct TripChecklist: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public var items: [ChecklistEntry]
}

// MARK: - Write Requests

public struct TripCreateRequest: Codable, Sendable {
    public let name: String
    public let currency: String?
    public let notes: String?
    public let placeIds: [Int]

    enum CodingKeys: String, CodingKey {
        case name, currency, notes
        case placeIds = "place_ids"
    }
}

public struct TripDayCreateRequest: Codable, Sendable {
    public let label: String
    public let dt: String?
    public let notes: String?
}

public struct TripItemCreateRequest: Codable, Sendable {
    public let time: String?
    public let text: String
    public let comment: String?
    public let lat: Double?
    public let lng: Double?
    public let price: Double?
    public let place: Int?
    public let status: TripItemStatus?
    public let paidBy: String?

    enum CodingKeys: String, CodingKey {
        case time, text, comment, lat, lng, price, place, status
        case paidBy = "paid_by"
    }
}

public struct TripBookingCreateRequest: Codable, Sendable {
    public let type: BookingType
    public let label: String
    public let reference: String?
    public let notes: String?
    public let attachmentIds: [Int]

    enum CodingKeys: String, CodingKey {
        case type, label, reference, notes
        case attachmentIds = "attachment_ids"
    }
}

public struct PackingListEntryCreateRequest: Codable, Sendable {
    public let text: String
    public let qt: Int?
    public let category: PackingCategory
    public let packed: Bool
}

public struct PackingListEntryUpdateRequest: Codable, Sendable {
    public let text: String?
    public let qt: Int?
    public let category: PackingCategory?
    public let packed: Bool?
}

public struct ChecklistEntryCreateRequest: Codable, Sendable {
    public let text: String
    public let checked: Bool
}

public struct ChecklistEntryUpdateRequest: Codable, Sendable {
    public let text: String?
    public let checked: Bool?
}

/// Minimal partial update payloads — omit unset fields so upstream FastAPI `exclude_unset=True`
/// never clobbers linked places, images, or attachments.
public struct TripNotesUpdateRequest: Codable, Sendable {
    public let notes: String
}

public struct TripDayNotesUpdateRequest: Codable, Sendable {
    public let label: String
    public let notes: String
}

public struct TripItemCommentUpdateRequest: Codable, Sendable {
    public let comment: String
}
