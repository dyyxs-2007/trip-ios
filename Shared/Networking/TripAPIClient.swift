import Foundation

public enum TripAPIError: LocalizedError, Sendable {
    case invalidServerURL
    case notAuthenticated
    case httpError(statusCode: Int, message: String)
    case decodingError(String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "Invalid TRIP server URL. Please check the address and scheme (http:// or https://)."
        case .notAuthenticated:
            return "Session expired. Please sign in again."
        case .httpError(let code, let msg):
            return msg.isEmpty ? "Server returned HTTP \(code)." : "\(msg) (HTTP \(code))"
        case .decodingError(let msg):
            return "Unexpected server response: \(msg)"
        case .networkError(let msg):
            return msg
        }
    }
}

private struct FastAPIErrorBody: Decodable {
    let detail: String?
}

/// Actor-isolated, zero-dependency async HTTP client targeting itskovacs/trip FastAPI backend (v1.50+).
/// Supports JWT + single-flight refresh, TOTP 2FA, and X-Api-Token (for OIDC / scripting users).
public actor TripAPIClient {
    private var session: ServerSession?
    private let urlSession: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private var inFlightRefresh: Task<String, Error>?

    public init(session: ServerSession? = nil) {
        self.session = session
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        self.urlSession = URLSession(configuration: config)
    }

    public func configure(session: ServerSession?) {
        self.session = session
    }

    public func currentSession() -> ServerSession? {
        session
    }

    // MARK: - Discovery & Authentication

    public func fetchServerInfo(serverURL: String) async throws -> ServerInfo {
        guard let base = TripURLResolver.normalizeServerURL(serverURL) else {
            throw TripAPIError.invalidServerURL
        }
        return try await performPublic(baseURL: base, path: "/api/info")
    }

    public func fetchAuthParams(serverURL: String) async throws -> AuthParams {
        guard let base = TripURLResolver.normalizeServerURL(serverURL) else {
            throw TripAPIError.invalidServerURL
        }
        return try await performPublic(baseURL: base, path: "/api/auth/params")
    }

    public func login(serverURL: String, username: String, password: String) async throws -> LoginOutcome {
        guard let base = TripURLResolver.normalizeServerURL(serverURL) else {
            throw TripAPIError.invalidServerURL
        }
        let body = try encoder.encode(["username": username, "password": password])
        let data = try await sendRaw(baseURL: base, method: "POST", path: "/api/auth/login", body: body, authenticated: false)
        if let tokens = try? decoder.decode(TokenPair.self, from: data) {
            return .authenticated(tokens)
        }
        if let pending = try? decoder.decode(PendingTOTP.self, from: data) {
            return .requiresTOTP(pending)
        }
        throw TripAPIError.decodingError("Unrecognized login response")
    }

    public func verifyTOTP(serverURL: String, username: String, pendingCode: String, code: String) async throws -> TokenPair {
        guard let base = TripURLResolver.normalizeServerURL(serverURL) else {
            throw TripAPIError.invalidServerURL
        }
        let body = try encoder.encode(["username": username, "pending_code": pendingCode, "code": code])
        let data = try await sendRaw(baseURL: base, method: "POST", path: "/api/auth/login_totp", body: body, authenticated: false)
        return try decode(TokenPair.self, from: data)
    }

    public func verifyAPIToken(serverURL: String, apiToken: String) async throws -> UserSettings {
        guard let base = TripURLResolver.normalizeServerURL(serverURL) else {
            throw TripAPIError.invalidServerURL
        }
        var request = URLRequest(url: base.appendingPathComponent("/api/settings"))
        request.httpMethod = "GET"
        request.setValue(apiToken, forHTTPHeaderField: "X-Api-Token")
        let data = try await execute(request)
        return try decode(UserSettings.self, from: data)
    }

    // MARK: - Settings

    public func getUserSettings() async throws -> UserSettings {
        try await request("GET", "/api/settings")
    }

    // MARK: - Categories & Places

    public func getCategories() async throws -> [CategoryItem] {
        try await request("GET", "/api/categories")
    }

    public func createCategory(_ payload: CategoryCreateRequest) async throws -> CategoryItem {
        try await request("POST", "/api/categories", body: payload)
    }

    public func getPlaces() async throws -> [PlaceItem] {
        try await request("GET", "/api/places")
    }

    public func getPlace(id: Int) async throws -> PlaceItem {
        try await request("GET", "/api/places/\(id)")
    }

    public func createPlace(_ payload: PlaceCreateRequest) async throws -> PlaceItem {
        try await request("POST", "/api/places", body: payload)
    }

    public func updatePlace(id: Int, _ payload: PlaceUpdateRequest) async throws -> PlaceItem {
        try await request("PUT", "/api/places/\(id)", body: payload)
    }

    public func deletePlace(id: Int) async throws {
        _ = try await requestData("DELETE", "/api/places/\(id)")
    }

    // MARK: - Provider Completions (Search, Geocode, Google Maps Shortlink Resolver)

    public func searchPlaces(query: String) async throws -> [ProviderPlaceResult] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return []
        }
        return try await request("GET", "/api/completions/search?q=\(encoded)")
    }

    public func resolveGoogleShortlink(linkId: String) async throws -> String? {
        struct ShortlinkResp: Decodable { let url: String?; let location: String?; let resolved: String? }
        let data = try await requestData("GET", "/api/completions/google/resolve-shortlink/\(linkId)")
        if let str = try? decoder.decode(String.self, from: data) { return str }
        if let obj = try? decoder.decode(ShortlinkResp.self, from: data) {
            return obj.url ?? obj.location ?? obj.resolved
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
    }

    // MARK: - Trips, Days, Items, Bookings, Lists & Attachments

    public func getTrips() async throws -> [TripSummary] {
        try await request("GET", "/api/trips")
    }

    public func getTrip(id: Int) async throws -> TripDetail {
        try await request("GET", "/api/trips/\(id)")
    }

    public func createTrip(_ payload: TripCreateRequest) async throws -> TripSummary {
        try await request("POST", "/api/trips", body: payload)
    }

    public func updateTripNotes(tripId: Int, notes: String) async throws -> TripDetail {
        try await request("PUT", "/api/trips/\(tripId)", body: TripNotesUpdateRequest(notes: notes))
    }

    public func deleteTrip(id: Int) async throws {
        _ = try await requestData("DELETE", "/api/trips/\(id)")
    }

    public func getTripBalance(tripId: Int) async throws -> [String: TripBalanceEntry] {
        try await request("GET", "/api/trips/\(tripId)/balance")
    }

    public func createDay(tripId: Int, _ payload: TripDayCreateRequest) async throws -> TripDay {
        try await request("POST", "/api/trips/\(tripId)/days", body: payload)
    }

    public func updateDayNotes(tripId: Int, dayId: Int, label: String, notes: String) async throws -> TripDay {
        try await request("PUT", "/api/trips/\(tripId)/days/\(dayId)", body: TripDayNotesUpdateRequest(label: label, notes: notes))
    }

    public func deleteDay(tripId: Int, dayId: Int) async throws {
        _ = try await requestData("DELETE", "/api/trips/\(tripId)/days/\(dayId)")
    }

    public func createItem(tripId: Int, dayId: Int, _ payload: TripItemCreateRequest) async throws -> TripItem {
        try await request("POST", "/api/trips/\(tripId)/days/\(dayId)/items", body: payload)
    }

    public func updateItemComment(tripId: Int, dayId: Int, itemId: Int, comment: String) async throws -> TripItem {
        try await request("PUT", "/api/trips/\(tripId)/days/\(dayId)/items/\(itemId)", body: TripItemCommentUpdateRequest(comment: comment))
    }

    public func deleteItem(tripId: Int, dayId: Int, itemId: Int) async throws {
        _ = try await requestData("DELETE", "/api/trips/\(tripId)/days/\(dayId)/items/\(itemId)")
    }

    public func createBooking(tripId: Int, dayId: Int, _ payload: TripBookingCreateRequest) async throws -> TripBooking {
        try await request("POST", "/api/trips/\(tripId)/days/\(dayId)/bookings", body: payload)
    }

    public func deleteBooking(bookingId: Int) async throws {
        _ = try await requestData("DELETE", "/api/bookings/\(bookingId)")
    }

    public func getPackingLists(tripId: Int) async throws -> [PackingList] {
        try await request("GET", "/api/trips/\(tripId)/packing-lists")
    }

    public func createPackingList(tripId: Int, name: String) async throws -> PackingList {
        try await request("POST", "/api/trips/\(tripId)/packing-lists", body: ["name": name])
    }

    public func createPackingEntry(tripId: Int, listId: Int, _ payload: PackingListEntryCreateRequest) async throws -> PackingListEntry {
        try await request("POST", "/api/trips/\(tripId)/packing-lists/\(listId)/items", body: payload)
    }

    public func updatePackingEntry(tripId: Int, listId: Int, itemId: Int, _ payload: PackingListEntryUpdateRequest) async throws -> PackingListEntry {
        try await request("PUT", "/api/trips/\(tripId)/packing-lists/\(listId)/items/\(itemId)", body: payload)
    }

    public func deletePackingEntry(tripId: Int, listId: Int, itemId: Int) async throws {
        _ = try await requestData("DELETE", "/api/trips/\(tripId)/packing-lists/\(listId)/items/\(itemId)")
    }

    public func getChecklists(tripId: Int) async throws -> [TripChecklist] {
        try await request("GET", "/api/trips/\(tripId)/checklists")
    }

    public func createChecklist(tripId: Int, name: String) async throws -> TripChecklist {
        try await request("POST", "/api/trips/\(tripId)/checklists", body: ["name": name])
    }

    public func createChecklistEntry(tripId: Int, listId: Int, _ payload: ChecklistEntryCreateRequest) async throws -> ChecklistEntry {
        try await request("POST", "/api/trips/\(tripId)/checklists/\(listId)/items", body: payload)
    }

    public func updateChecklistEntry(tripId: Int, listId: Int, itemId: Int, _ payload: ChecklistEntryUpdateRequest) async throws -> ChecklistEntry {
        try await request("PUT", "/api/trips/\(tripId)/checklists/\(listId)/items/\(itemId)", body: payload)
    }

    public func deleteChecklistEntry(tripId: Int, listId: Int, itemId: Int) async throws {
        _ = try await requestData("DELETE", "/api/trips/\(tripId)/checklists/\(listId)/items/\(itemId)")
    }

    public func getCalendarDetails(tripId: Int) async throws -> TripCalendarDetails {
        try await request("GET", "/api/trips/\(tripId)/calendar")
    }

    public func createCalendarFeed(tripId: Int) async throws -> TripCalendarDetails {
        try await request("POST", "/api/trips/\(tripId)/calendar")
    }

    public func downloadAttachment(tripId: Int, attachmentId: Int) async throws -> Data {
        try await requestData("GET", "/api/trips/\(tripId)/attachments/\(attachmentId)/download")
    }

    public func downloadAsset(path: String) async throws -> Data {
        guard let base = session?.baseURL, let url = TripURLResolver.assetURL(for: path, baseURL: base) else {
            throw TripAPIError.invalidServerURL
        }
        let req = URLRequest(url: url)
        return try await execute(req)
    }

    // MARK: - Core HTTP Engine (Single-Flight Refresh)

    private func performPublic<T: Decodable>(baseURL: URL, path: String) async throws -> T {
        let data = try await sendRaw(baseURL: baseURL, method: "GET", path: path, body: nil, authenticated: false)
        return try decode(T.self, from: data)
    }

    private func request<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        let data = try await requestData(method, path)
        return try decode(T.self, from: data)
    }

    private func request<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        let encoded = try encoder.encode(body)
        let data = try await requestData(method, path, body: encoded)
        return try decode(T.self, from: data)
    }

    private func requestData(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        guard let active = session, let base = active.baseURL else {
            throw TripAPIError.notAuthenticated
        }
        do {
            return try await sendRaw(baseURL: base, method: method, path: path, body: body, authenticated: true)
        } catch TripAPIError.httpError(let code, _) where code == 401 && active.authMode == .jwt && active.refreshToken != nil {
            _ = try await refreshAccessToken(baseURL: base)
            return try await sendRaw(baseURL: base, method: method, path: path, body: body, authenticated: true)
        }
    }

    private func refreshAccessToken(baseURL: URL) async throws -> String {
        if let existing = inFlightRefresh {
            return try await existing.value
        }
        let task = Task<String, Error> {
            guard var current = self.session, let rt = current.refreshToken else {
                throw TripAPIError.notAuthenticated
            }
            let body = try self.encoder.encode(["refresh_token": rt])
            let data = try await self.sendRaw(baseURL: baseURL, method: "POST", path: "/api/auth/refresh", body: body, authenticated: false)
            let refreshed = try self.decode(RefreshedAccessToken.self, from: data)
            current.accessToken = refreshed.accessToken
            self.session = current
            SessionStore.shared.save(current)
            return refreshed.accessToken
        }
        inFlightRefresh = task
        defer { inFlightRefresh = nil }
        return try await task.value
    }

    private func sendRaw(baseURL: URL, method: String, path: String, body: Data?, authenticated: Bool) async throws -> Data {
        guard let url = URL(string: baseURL.absoluteString + path) else {
            throw TripAPIError.invalidServerURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if authenticated {
            guard let active = session else { throw TripAPIError.notAuthenticated }
            switch active.authMode {
            case .jwt:
                guard let token = active.accessToken else { throw TripAPIError.notAuthenticated }
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            case .apiToken:
                guard let apiKey = active.apiToken else { throw TripAPIError.notAuthenticated }
                req.setValue(apiKey, forHTTPHeaderField: "X-Api-Token")
            }
        }
        return try await execute(req)
    }

    private func execute(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: req)
        } catch {
            throw TripAPIError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TripAPIError.networkError("Invalid HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = (try? decoder.decode(FastAPIErrorBody.self, from: data))?.detail ?? ""
            throw TripAPIError.httpError(statusCode: http.statusCode, message: detail)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw TripAPIError.decodingError(error.localizedDescription)
        }
    }
}
