import SwiftUI

public extension Color {
    init(hex: String, fallback: Color = .blue) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&int) else {
            self = fallback
            return
        }
        let r, g, b: UInt64
        switch cleaned.count {
        case 3:
            (r, g, b) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF)
        default:
            self = fallback
            return
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: 1
        )
    }
}

public enum TripURLResolver {
    /// Normalizes a user-typed server URL (strips trailing slash, defaults scheme if needed).
    public static func normalizeServerURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            withScheme = trimmed
        } else if trimmed.hasPrefix("localhost") || trimmed.hasPrefix("127.") || trimmed.hasPrefix("192.168.") || trimmed.hasPrefix("10.") {
            withScheme = "http://\(trimmed)"
        } else {
            withScheme = "https://\(trimmed)"
        }
        let stripped = withScheme.hasSuffix("/") ? String(withScheme.dropLast()) : withScheme
        return URL(string: stripped)
    }

    public static func assetURL(for path: String?, baseURL: URL?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            return URL(string: path)
        }
        guard let baseURL else { return nil }
        let normalized = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: baseURL.absoluteString + normalized)
    }
}
