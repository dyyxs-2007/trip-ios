import Foundation
import Security

public enum AuthMode: String, Codable, Sendable {
    case jwt
    case apiToken
}

public struct ServerSession: Codable, Sendable, Equatable {
    public var serverURL: String
    public var authMode: AuthMode
    public var username: String?
    public var accessToken: String?
    public var refreshToken: String?
    public var apiToken: String?
    public var serverVersion: String?

    public init(
        serverURL: String,
        authMode: AuthMode,
        username: String? = nil,
        accessToken: String? = nil,
        refreshToken: String? = nil,
        apiToken: String? = nil,
        serverVersion: String? = nil
    ) {
        self.serverURL = serverURL
        self.authMode = authMode
        self.username = username
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.apiToken = apiToken
        self.serverVersion = serverVersion
    }

    public var baseURL: URL? {
        TripURLResolver.normalizeServerURL(serverURL)
    }
}

/// Zero-telemetry Keychain storage shared between the main app and Share Extension via Keychain / UserDefaults fallback.
public final class SessionStore: Sendable {
    public static let shared = SessionStore()
    public static let appGroupID = "group.org.itskovacs.trip.ios"
    private let service = "org.itskovacs.trip.ios.session"
    private let account = "active_session_v1"

    private init() {}

    public func load() -> ServerSession? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess,
           let data = result as? Data,
           let session = try? JSONDecoder().decode(ServerSession.self, from: data) {
            return session
        }
        // Fallback for simulator / unsigned Share Extension dev builds without App Group entitlement
        if let defaults = UserDefaults(suiteName: Self.appGroupID),
           let data = defaults.data(forKey: account),
           let session = try? JSONDecoder().decode(ServerSession.self, from: data) {
            return session
        }
        if let data = UserDefaults.standard.data(forKey: account),
           let session = try? JSONDecoder().decode(ServerSession.self, from: data) {
            return session
        }
        return nil
    }

    public func save(_ session: ServerSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(baseQuery as CFDictionary)
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status != errSecSuccess {
            UserDefaults.standard.set(data, forKey: account)
        }
        if let defaults = UserDefaults(suiteName: Self.appGroupID) {
            defaults.set(data, forKey: account)
        }
    }

    public func clear() {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(baseQuery as CFDictionary)
        UserDefaults.standard.removeObject(forKey: account)
        UserDefaults(suiteName: Self.appGroupID)?.removeObject(forKey: account)
    }
}
