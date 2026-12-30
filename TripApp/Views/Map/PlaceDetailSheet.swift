import SwiftUI
import MapKit

struct PlaceDetailSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let place: PlaceItem
    @State private var showEditor = false
    @State private var showDeleteConfirm = false

    private var livePlace: PlaceItem {
        appState.places.first(where: { $0.id == place.id }) ?? place
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let imgPath = livePlace.image, !imgPath.isEmpty {
                        CachedAsyncImage(remotePath: imgPath, baseURL: appState.baseURL) {
                            Rectangle()
                                .fill(Color(.secondarySystemGroupedBackground))
                                .overlay { ProgressView() }
                        }
                        .frame(height: 200)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }

                    // Header & Category
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(livePlace.category.name)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color(hex: livePlace.category.color).opacity(0.16), in: Capsule())
                                .foregroundStyle(Color(hex: livePlace.category.color))

                            if let count = livePlace.tripCount, count > 0 {
                                Label("\(count) Trip\(count > 1 ? "s" : "")", systemImage: "suitcase.fill")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(livePlace.name)
                            .font(.title2.bold())

                        Label(livePlace.place, systemImage: "mappin.and.ellipse")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    // Quick Action Row (One-Tap Navigation + Visited / Favorite)
                    HStack(spacing: 10) {
                        quickActionButton(title: "Apple Maps", icon: "map.fill", tint: .blue) {
                            openInAppleMaps()
                        }
                        quickActionButton(title: "Google Maps", icon: "location.north.fill", tint: .green) {
                            openInGoogleMaps()
                        }
                        quickActionButton(
                            title: livePlace.visited == true ? "Visited" : "Visit",
                            icon: livePlace.visited == true ? "checkmark.circle.fill" : "checkmark.circle",
                            tint: livePlace.visited == true ? .green : .secondary
                        ) {
                            Task { await appState.toggleVisited(livePlace) }
                        }
                        quickActionButton(
                            title: "Fav",
                            icon: livePlace.favorite == true ? "star.fill" : "star",
                            tint: livePlace.favorite == true ? .orange : .secondary
                        ) {
                            Task { await appState.toggleFavorite(livePlace) }
                        }
                    }

                    // Metadata Pills
                    metadataSection

                    // Description
                    if let desc = livePlace.description, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Notes")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(desc)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    // External Links
                    if let links = livePlace.links, !links.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Links")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(links) { link in
                                if let url = URL(string: link.url) {
                                    Button {
                                        openURL(url)
                                    } label: {
                                        HStack {
                                            Image(systemName: "link")
                                                .foregroundStyle(Color.accentColor)
                                            Text(link.displayTitle)
                                                .font(.subheadline.weight(.medium))
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "arrow.up.right")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(12)
                                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Coordinates card
                    HStack {
                        Label(String(format: "%.5f, %.5f", livePlace.lat, livePlace.lng), systemImage: "globe")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy") {
                            UIPasteboard.general.string = String(format: "%.6f, %.6f", livePlace.lat, livePlace.lng)
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Edit Place", systemImage: "pencil") {
                            showEditor = true
                        }
                        Button("Delete Place", systemImage: "trash", role: .destructive) {
                            showDeleteConfirm = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showEditor) {
                PlaceEditorSheet(existingPlace: livePlace)
            }
            .confirmationDialog("Delete \(livePlace.name)?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        try? await appState.deletePlace(livePlace)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var metadataSection: some View {
        let currency = appState.userSettings?.currency ?? "€"
        let hasAny = (livePlace.price ?? 0) > 0 || (livePlace.duration ?? 0) > 0 || livePlace.allowdog == true || livePlace.restroom == true
        if hasAny {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let price = livePlace.price, price > 0 {
                        metaChip(icon: "banknote", text: String(format: "%.0f %@", price, currency))
                    }
                    if let dur = livePlace.duration, dur > 0 {
                        metaChip(icon: "clock", text: "\(dur) min")
                    }
                    if livePlace.allowdog == true {
                        metaChip(icon: "pawprint.fill", text: "Dog-friendly")
                    }
                    if livePlace.restroom == true {
                        metaChip(icon: "figure.dress.line.vertical.figure", text: "Restroom")
                    }
                }
            }
        }
    }

    private func metaChip(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium).monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
    }

    private func quickActionButton(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func openInAppleMaps() {
        let coord = CLLocationCoordinate2D(latitude: livePlace.lat, longitude: livePlace.lng)
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coord))
        item.name = livePlace.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }

    private func openInGoogleMaps() {
        let query = "\(livePlace.lat),\(livePlace.lng)"
        if let url = URL(string: "https://www.google.com/maps/search/?api=1&query=\(query)") {
            openURL(url)
        }
    }
}
