import SwiftUI
import UIKit

/// Offline-aware image view that caches TRIP /api/assets/* images to disk automatically.
struct CachedAsyncImage<Placeholder: View>: View {
    let remotePath: String?
    let baseURL: URL?
    let contentMode: ContentMode
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var uiImage: UIImage?

    init(
        remotePath: String?,
        baseURL: URL?,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.remotePath = remotePath
        self.baseURL = baseURL
        self.contentMode = contentMode
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: remotePath) {
            await load()
        }
    }

    private func load() async {
        guard let remotePath, !remotePath.isEmpty else { return }
        if let cached = OfflineStore.shared.loadImageData(for: remotePath),
           let img = UIImage(data: cached) {
            self.uiImage = img
            return
        }
        guard let url = TripURLResolver.assetURL(for: remotePath, baseURL: baseURL) else { return }
        if let (data, resp) = try? await URLSession.shared.data(from: url),
           let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
           let img = UIImage(data: data) {
            OfflineStore.shared.saveImageData(data, for: remotePath)
            self.uiImage = img
        }
    }
}
