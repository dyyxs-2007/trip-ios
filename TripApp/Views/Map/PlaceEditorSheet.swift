import SwiftUI

struct PlaceEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let existingPlace: PlaceItem?

    @State private var searchQuery = ""
    @State private var searchResults: [ProviderPlaceResult] = []
    @State private var isSearching = false

    @State private var name = ""
    @State private var address = ""
    @State private var latText = ""
    @State private var lngText = ""
    @State private var selectedCategoryId: Int = 0
    @State private var descriptionText = ""
    @State private var priceText = ""
    @State private var durationText = ""
    @State private var allowdog = false
    @State private var restroom = false
    @State private var visited = false
    @State private var favorite = false

    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if existingPlace == nil {
                    Section("Lookup via TRIP Provider") {
                        HStack {
                            TextField("Search place name or address…", text: $searchQuery)
                                .submitLabel(.search)
                                .onSubmit { Task { await runSearch() } }
                            if isSearching {
                                ProgressView()
                            } else {
                                Button("Search") { Task { await runSearch() } }
                                    .disabled(searchQuery.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }

                        ForEach(searchResults.prefix(5)) { res in
                            Button {
                                applyProviderResult(res)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(res.name ?? "Unnamed")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    if let addr = res.place {
                                        Text(addr)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Place Details") {
                    TextField("Name", text: $name)
                    TextField("Address / Location", text: $address)
                    Picker("Category", selection: $selectedCategoryId) {
                        ForEach(appState.categories) { cat in
                            Text(cat.name).tag(cat.id)
                        }
                    }
                }

                Section("Coordinates") {
                    HStack {
                        TextField("Latitude", text: $latText)
                            .keyboardType(.numbersAndPunctuation)
                            .font(.body.monospacedDigit())
                        Divider()
                        TextField("Longitude", text: $lngText)
                            .keyboardType(.numbersAndPunctuation)
                            .font(.body.monospacedDigit())
                    }
                }

                Section("Notes & Attributes") {
                    TextField("Description / Notes", text: $descriptionText, axis: .vertical)
                        .lineLimit(3...6)
                    HStack {
                        TextField("Price (\(appState.userSettings?.currency ?? "€"))", text: $priceText)
                            .keyboardType(.decimalPad)
                        Divider()
                        TextField("Duration (min)", text: $durationText)
                            .keyboardType(.numberPad)
                    }
                    Toggle("Favorite", isOn: $favorite)
                    Toggle("Visited", isOn: $visited)
                    Toggle("Dog-friendly", isOn: $allowdog)
                    Toggle("Restroom available", isOn: $restroom)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }
            }
            .navigationTitle(existingPlace == nil ? "New Place" : "Edit Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Save") {
                        Task { await save() }
                    }
                    .disabled(isSaving || !isValid)
                }
            }
            .onAppear { populateInitialValues() }
        }
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && Double(latText) != nil
            && Double(lngText) != nil
            && selectedCategoryId != 0
    }

    private func populateInitialValues() {
        if let p = existingPlace {
            name = p.name
            address = p.place
            latText = String(format: "%.6f", p.lat)
            lngText = String(format: "%.6f", p.lng)
            selectedCategoryId = p.category.id
            descriptionText = p.description ?? ""
            priceText = p.price.map { String($0) } ?? ""
            durationText = p.duration.map { String($0) } ?? ""
            allowdog = p.allowdog ?? false
            restroom = p.restroom ?? false
            visited = p.visited ?? false
            favorite = p.favorite ?? false
        } else {
            selectedCategoryId = appState.categories.first?.id ?? 0
            if let stg = appState.userSettings {
                latText = String(format: "%.5f", stg.mapLat)
                lngText = String(format: "%.5f", stg.mapLng)
            }
        }
    }

    private func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            searchResults = try await appState.api.searchPlaces(query: q)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyProviderResult(_ res: ProviderPlaceResult) {
        if let n = res.name { name = n }
        if let a = res.place { address = a }
        if let la = res.lat { latText = String(format: "%.6f", la) }
        if let ln = res.lng { lngText = String(format: "%.6f", ln) }
        if let d = res.description { descriptionText = d }
        searchResults = []
    }

    private func save() async {
        guard let lat = Double(latText), let lng = Double(lngText) else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let cleanedName = name.trimmingCharacters(in: .whitespaces)
        let cleanedAddr = address.trimmingCharacters(in: .whitespaces).isEmpty ? cleanedName : address.trimmingCharacters(in: .whitespaces)
        let cleanedDesc = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            if let existing = existingPlace {
                _ = try await appState.updatePlace(id: existing.id, PlaceUpdateRequest(
                    name: cleanedName,
                    lat: lat,
                    lng: lng,
                    place: cleanedAddr,
                    categoryId: selectedCategoryId,
                    allowdog: allowdog,
                    description: cleanedDesc.isEmpty ? nil : cleanedDesc,
                    price: Double(priceText),
                    duration: Int(durationText),
                    favorite: favorite,
                    visited: visited,
                    restroom: restroom,
                    links: nil,
                    image: nil
                ))
            } else {
                _ = try await appState.createPlace(PlaceCreateRequest(
                    name: cleanedName,
                    lat: lat,
                    lng: lng,
                    place: cleanedAddr,
                    categoryId: selectedCategoryId,
                    allowdog: allowdog,
                    description: cleanedDesc.isEmpty ? nil : cleanedDesc,
                    price: Double(priceText),
                    duration: Int(durationText),
                    favorite: favorite,
                    visited: visited,
                    restroom: restroom,
                    links: nil,
                    image: nil
                ))
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
