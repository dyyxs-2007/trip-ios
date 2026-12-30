import SwiftUI

struct CreateTripSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var currency = "€"
    @State private var notes = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Trip Info") {
                    TextField("Trip Name (e.g. Kyoto Autumn)", text: $name)
                    TextField("Currency (e.g. €, $, ¥)", text: $currency)
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...6)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("New Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Creating…" : "Create") {
                        Task { await create() }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                currency = appState.userSettings?.currency ?? "€"
            }
        }
    }

    private func create() async {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await appState.api.createTrip(TripCreateRequest(
                name: name.trimmingCharacters(in: .whitespaces),
                currency: currency.isEmpty ? nil : currency,
                notes: notes.isEmpty ? nil : notes,
                placeIds: []
            ))
            await appState.syncAll()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AddDaySheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let tripId: Int
    let onSaved: () -> Void

    @State private var label = ""
    @State private var includeDate = true
    @State private var date = Date()
    @State private var notes = ""
    @State private var isSaving = false

    private static let ymdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Day Label (e.g. Day 1 - Arashiyama)", text: $label)
                Toggle("Set Calendar Date", isOn: $includeDate)
                if includeDate {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }
                TextField("Notes (optional)", text: $notes, axis: .vertical)
            }
            .navigationTitle("Add Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            isSaving = true
                            _ = try? await appState.api.createDay(tripId: tripId, TripDayCreateRequest(
                                label: label.trimmingCharacters(in: .whitespaces),
                                dt: includeDate ? Self.ymdFormatter.string(from: date) : nil,
                                notes: notes.isEmpty ? nil : notes
                            ))
                            isSaving = false
                            onSaved()
                            dismiss()
                        }
                    }
                    .disabled(isSaving || label.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct AddItemSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let tripId: Int
    let day: TripDay
    let places: [PlaceItem]
    let onSaved: () -> Void

    @State private var timeText = "09:30"
    @State private var text = ""
    @State private var comment = ""
    @State private var priceText = ""
    @State private var selectedStatus: TripItemStatus = .pending
    @State private var selectedPlaceId: Int? = nil
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section(day.label) {
                    TextField("Activity Title", text: $text)
                    TextField("Time (HH:MM, optional)", text: $timeText)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.body.monospacedDigit())
                    Picker("Status", selection: $selectedStatus) {
                        ForEach(TripItemStatus.allCases, id: \.self) { st in
                            Text(st.label).tag(st)
                        }
                    }
                    Picker("Link Saved Place", selection: $selectedPlaceId) {
                        Text("None").tag(Int?.none)
                        ForEach(places) { p in
                            Text(p.name).tag(Int?.some(p.id))
                        }
                    }
                    TextField("Price (optional)", text: $priceText)
                        .keyboardType(.decimalPad)
                    TextField("Comment", text: $comment, axis: .vertical)
                }
            }
            .navigationTitle("Add Itinerary Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            isSaving = true
                            let trimmedTime = timeText.trimmingCharacters(in: .whitespaces)
                            _ = try? await appState.api.createItem(tripId: tripId, dayId: day.id, TripItemCreateRequest(
                                time: trimmedTime.isEmpty ? nil : trimmedTime,
                                text: text.trimmingCharacters(in: .whitespaces),
                                comment: comment.isEmpty ? nil : comment,
                                lat: nil, lng: nil,
                                price: Double(priceText),
                                place: selectedPlaceId,
                                status: selectedStatus,
                                paidBy: appState.session?.username
                            ))
                            isSaving = false
                            onSaved()
                            dismiss()
                        }
                    }
                    .disabled(isSaving || text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct AddBookingSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let tripId: Int
    let day: TripDay
    let onSaved: () -> Void

    @State private var type: BookingType = .hotel
    @State private var label = ""
    @State private var reference = ""
    @State private var notes = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $type) {
                    ForEach(BookingType.allCases, id: \.self) { bt in
                        Label(bt.label, systemImage: bt.sfSymbol).tag(bt)
                    }
                }
                TextField("Label (e.g. Shinkansen Nozomi 24)", text: $label)
                TextField("Confirmation / Reference #", text: $reference)
                TextField("Notes", text: $notes, axis: .vertical)
            }
            .navigationTitle("Add Booking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            isSaving = true
                            _ = try? await appState.api.createBooking(tripId: tripId, dayId: day.id, TripBookingCreateRequest(
                                type: type,
                                label: label.trimmingCharacters(in: .whitespaces),
                                reference: reference.isEmpty ? nil : reference,
                                notes: notes.isEmpty ? nil : notes,
                                attachmentIds: []
                            ))
                            isSaving = false
                            onSaved()
                            dismiss()
                        }
                    }
                    .disabled(isSaving || label.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
