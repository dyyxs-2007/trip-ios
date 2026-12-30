import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// Native iOS Share Sheet Extension:
/// Tap Share in Apple Maps, Google Maps, or Safari -> "Save to TRIP".
/// Resolves shared coordinates or Google shortlinks through the user's own self-hosted TRIP server.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let rootView = ShareSheetRootView(extensionContext: extensionContext) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: rootView)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct ShareSheetRootView: View {
    let extensionContext: NSExtensionContext?
    let onDismiss: () -> Void

    @State private var sharedText = ""
    @State private var sharedURLString = ""
    @State private var name = ""
    @State private var address = ""
    @State private var latText = ""
    @State private var lngText = ""
    @State private var categories: [CategoryItem] = []
    @State private var selectedCategoryId: Int = 0
    @State private var isResolving = true
    @State private var isSaving = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private let api = TripAPIClient()

    var body: some View {
        NavigationStack {
            Group {
                if SessionStore.shared.load() == nil {
                    ContentUnavailableView(
                        "Sign In to TRIP First",
                        systemImage: "person.crop.circle.badge.exclamationmark",
                        description: Text("Open the TRIP app and connect to your self-hosted server before sharing places.")
                    )
                } else {
                    Form {
                        if isResolving {
                            HStack {
                                ProgressView()
                                Text("Resolving shared link via TRIP…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Section("Place") {
                            TextField("Place Name", text: $name)
                            TextField("Address", text: $address)
                            if !categories.isEmpty {
                                Picker("Category", selection: $selectedCategoryId) {
                                    ForEach(categories) { cat in
                                        Text(cat.name).tag(cat.id)
                                    }
                                }
                            }
                        }

                        Section("Coordinates") {
                            HStack {
                                TextField("Lat", text: $latText).keyboardType(.numbersAndPunctuation)
                                Divider()
                                TextField("Lng", text: $lngText).keyboardType(.numbersAndPunctuation)
                            }
                        }

                        if !sharedURLString.isEmpty {
                            Section("Source Link") {
                                Text(sharedURLString).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }

                        if let statusMessage {
                            Section { Label(statusMessage, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                        }
                        if let errorMessage {
                            Section { Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.footnote) }
                        }
                    }
                }
            }
            .navigationTitle("Save to TRIP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Save") {
                        Task { await savePlace() }
                    }
                    .disabled(isSaving || name.isEmpty || Double(latText) == nil || Double(lngText) == nil || selectedCategoryId == 0)
                }
            }
            .task {
                await loadSharedPayloadAndCategories()
            }
        }
    }

    private func loadSharedPayloadAndCategories() async {
        defer { isResolving = false }
        guard let session = SessionStore.shared.load() else { return }
        await api.configure(session: session)

        // Load categories (live or cached fallback)
        if let liveCats = try? await api.getCategories(), !liveCats.isEmpty {
            categories = liveCats
        } else {
            categories = OfflineStore.shared.loadCategories()
        }
        selectedCategoryId = categories.first?.id ?? 0

        // Extract shared URL / text from NSExtensionItem
        let extracted = await extractSharedContent()
        sharedURLString = extracted.url ?? ""
        sharedText = extracted.text ?? ""
        if !sharedText.isEmpty && name.isEmpty {
            name = sharedText.components(separatedBy: .newlines).first ?? sharedText
        }

        // 1. Try direct coordinate extraction from Apple Maps (`ll=lat,lng`) or Google Maps (`@lat,lng`)
        var candidateURL = sharedURLString
        if candidateURL.contains("maps.app.goo.gl/") || candidateURL.contains("goo.gl/maps/") {
            if let shortId = URL(string: candidateURL)?.lastPathComponent,
               let resolved = try? await api.resolveGoogleShortlink(linkId: shortId) {
                candidateURL = resolved
            }
        }

        if let coords = Self.extractCoordinates(from: candidateURL) ?? Self.extractCoordinates(from: sharedText) {
            latText = String(format: "%.6f", coords.0)
            lngText = String(format: "%.6f", coords.1)
        }

        // 2. Try TRIP provider search if name/query available and coordinates still missing
        if latText.isEmpty {
            let query = !name.isEmpty ? name : candidateURL
            if !query.isEmpty, let first = (try? await api.searchPlaces(query: query))?.first {
                if let n = first.name { name = n }
                if let a = first.place { address = a }
                if let la = first.lat { latText = String(format: "%.6f", la) }
                if let ln = first.lng { lngText = String(format: "%.6f", ln) }
            }
        }
    }

    private func savePlace() async {
        guard let lat = Double(latText), let lng = Double(lngText) else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let links = sharedURLString.isEmpty ? nil : [sharedURLString]
            _ = try await api.createPlace(PlaceCreateRequest(
                name: name.trimmingCharacters(in: .whitespaces),
                lat: lat,
                lng: lng,
                place: address.isEmpty ? name : address,
                categoryId: selectedCategoryId,
                allowdog: nil,
                description: nil,
                price: nil,
                duration: nil,
                favorite: false,
                visited: false,
                restroom: nil,
                links: links,
                image: nil
            ))
            statusMessage = "Saved to your TRIP library!"
            try? await Task.sleep(for: .milliseconds(700))
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func extractSharedContent() async -> (url: String?, text: String?) {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return (nil, nil) }
        var foundURL: String?
        var foundText: String?

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                        foundURL = url.absoluteString
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let txt = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                        foundText = txt
                    }
                }
            }
        }
        return (foundURL, foundText)
    }

    static func extractCoordinates(from text: String) -> (Double, Double)? {
        let patterns = [
            #"@(-?\d+\.\d+),(-?\d+\.\d+)"#,
            #"[?&]ll=(-?\d+\.\d+),(-?\d+\.\d+)"#,
            #"[?&]q=(-?\d+\.\d+),(-?\d+\.\d+)"#,
            #"(-?\d{1,2}\.\d{3,}),\s*(-?\d{1,3}\.\d{3,})"#
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges >= 3,
               let r1 = Range(match.range(at: 1), in: text),
               let r2 = Range(match.range(at: 2), in: text),
               let lat = Double(text[r1]), let lng = Double(text[r2]),
               (-90...90).contains(lat), (-180...180).contains(lng) {
                return (lat, lng)
            }
        }
        return nil
    }
}
