import SwiftUI
import MapKit

struct TripDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL

    let tripSummary: TripSummary

    enum SubTab: String, CaseIterable {
        case itinerary = "Itinerary"
        case map = "Map"
        case bookings = "Bookings"
        case lists = "Lists"
        case info = "Summary"
    }

    @State private var selectedSubTab: SubTab = .itinerary
    @State private var detail: TripDetail?
    @State private var packingLists: [PackingList] = []
    @State private var checklists: [TripChecklist] = []
    @State private var balance: [String: TripBalanceEntry] = [:]
    @State private var lastSyncedOffline: Date?

    @State private var isLoading = false
    @State private var isDownloadingOffline = false
    @State private var previewFileURL: URL?
    @State private var selectedPlace: PlaceItem?
    @State private var selectedItem: TripItem?

    @State private var showAddDay = false
    @State private var addItemForDay: TripDay?
    @State private var addBookingForDay: TripDay?
    @State private var editingDayNotes: TripDay?
    @State private var showEditTripNotes = false
    @State private var statusBanner: String?

    private var currency: String {
        detail?.currency ?? tripSummary.currency ?? appState.userSettings?.currency ?? "€"
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $selectedSubTab) {
                ForEach(SubTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.systemGroupedBackground))

            if let statusBanner {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(statusBanner).font(.caption.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.10))
            }

            if isLoading && detail == nil {
                Spacer()
                ProgressView("Loading trip…")
                Spacer()
            } else if let detail {
                switch selectedSubTab {
                case .itinerary: itineraryView(detail)
                case .map: tripMapView(detail)
                case .bookings: bookingsAndAttachmentsView(detail)
                case .lists: listsView(detail)
                case .info: summaryView(detail)
                }
            } else {
                ContentUnavailableView(
                    "Trip Unavailable Offline",
                    systemImage: "wifi.slash",
                    description: Text("Connect once and tap Save Offline to access this trip, links, and attachments without internet.")
                )
            }
        }
        .navigationTitle(tripSummary.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await saveForOffline() }
                } label: {
                    if isDownloadingOffline {
                        ProgressView()
                    } else {
                        Image(systemName: lastSyncedOffline != nil ? "arrow.down.circle.fill" : "arrow.down.circle")
                            .foregroundStyle(lastSyncedOffline != nil ? .green : Color.accentColor)
                    }
                }
                .accessibilityLabel("Download trip for offline use")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add Day", systemImage: "calendar.badge.plus") {
                        showAddDay = true
                    }
                    Button("Edit Trip Notes", systemImage: "note.text") {
                        showEditTripNotes = true
                    }
                    Button("Subscribe in Apple Calendar (.ics)", systemImage: "calendar") {
                        Task { await subscribeCalendar() }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await loadTrip() }
                    }
                    if lastSyncedOffline != nil {
                        Divider()
                        Button("Remove Offline Copy", systemImage: "trash", role: .destructive) {
                            appState.unpinOfflineTrip(tripId: tripSummary.id)
                            lastSyncedOffline = nil
                            showTemporaryBanner("Removed local offline copy")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task {
            #if DEBUG
            if let sub = ProcessInfo.processInfo.environment["TRIP_DEMO_SUBTAB"],
               let parsed = SubTab(rawValue: sub) {
                selectedSubTab = parsed
            }
            #endif
            await loadTrip()
        }
        .sheet(item: $selectedPlace) { place in
            PlaceDetailSheet(place: place)
        }
        .sheet(item: $selectedItem) { item in
            TripItemDetailSheet(
                tripId: tripSummary.id,
                item: item,
                currency: currency,
                baseURL: appState.baseURL,
                onTapPlace: { place in
                    selectedItem = nil
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        selectedPlace = place
                    }
                },
                onOpenAttachment: { att in
                    Task { await openAttachment(tripId: tripSummary.id, att: att) }
                },
                onSaveComment: { newComment in
                    await saveItemComment(dayId: item.dayId, itemId: item.id, comment: newComment)
                }
            )
        }
        .sheet(isPresented: $showAddDay) {
            AddDaySheet(tripId: tripSummary.id) {
                Task { await loadTrip() }
            }
        }
        .sheet(item: $addItemForDay) { day in
            AddItemSheet(tripId: tripSummary.id, day: day, places: detail?.places ?? []) {
                Task { await loadTrip() }
            }
        }
        .sheet(item: $addBookingForDay) { day in
            AddBookingSheet(tripId: tripSummary.id, day: day) {
                Task { await loadTrip() }
            }
        }
        .sheet(item: $editingDayNotes) { day in
            QuickNoteEditorSheet(
                title: "Notes · \(day.label)",
                initialText: day.notes ?? ""
            ) { newNotes in
                await saveDayNotes(day: day, notes: newNotes)
            }
        }
        .sheet(isPresented: $showEditTripNotes) {
            QuickNoteEditorSheet(
                title: "Trip Notes",
                initialText: detail?.notes ?? ""
            ) { newNotes in
                await saveTripNotes(notes: newNotes)
            }
        }
        .sheet(item: $previewFileURL) { url in
            QuickLookPreview(url: url)
                .ignoresSafeArea()
        }
    }

    // MARK: - 1. Itinerary Timeline (Jump-to-Day Bar + Weekday Headers + Inline Links & Attachments)

    private func itineraryView(_ trip: TripDetail) -> some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if trip.days.count >= 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(trip.days.enumerated()), id: \.element.id) { idx, day in
                                Button {
                                    withAnimation(.easeOut(duration: 0.25)) {
                                        proxy.scrollTo(day.id, anchor: .top)
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("D\(idx + 1)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(Color.accentColor)
                                        Text(shortDayChipTitle(day.label))
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }
                    .background(Color(.systemGroupedBackground))
                }

                List {
                    if trip.days.isEmpty {
                        ContentUnavailableView(
                            "No Days Planned",
                            systemImage: "calendar.badge.plus",
                            description: Text("Add days to start building your itinerary.")
                        )
                    } else {
                        ForEach(trip.days) { day in
                            let dayTotal = day.items.compactMap(\.price).reduce(0, +)
                            Section {
                                if let notes = day.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Button {
                                        editingDayNotes = day
                                    } label: {
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "note.text")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .padding(.top, 2)
                                            Text(notes)
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            Image(systemName: "pencil")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }

                                ForEach(day.items) { item in
                                    TripItemRow(
                                        item: item,
                                        currency: currency,
                                        tripId: trip.id,
                                        onTapRow: { selectedItem = item },
                                        onTapPlace: {
                                            if let p = item.place { selectedPlace = p }
                                        },
                                        onOpenLink: { raw in
                                            if let url = URL(string: raw) { openURL(url) }
                                        },
                                        onOpenAttachment: { att in
                                            Task { await openAttachment(tripId: trip.id, att: att) }
                                        }
                                    )
                                }

                                HStack(spacing: 16) {
                                    Button {
                                        addItemForDay = day
                                    } label: {
                                        Label("Add Item", systemImage: "plus.circle")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .buttonStyle(.plain)

                                    Spacer()

                                    Button {
                                        editingDayNotes = day
                                    } label: {
                                        Label(day.notes?.isEmpty == false ? "Edit Note" : "Day Note", systemImage: "square.and.pencil")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            } header: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(day.label)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .textCase(nil)
                                        if let formatted = TripDateFormatting.dayHeaderDate(day.dt) {
                                            Text(formatted)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .textCase(nil)
                                        }
                                    }
                                    Spacer()
                                    if dayTotal > 0 {
                                        Text(String(format: "%.0f %@", dayTotal, currency))
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                    }
                                }
                                .id(day.id)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await loadTrip() }
            }
        }
    }

    private func shortDayChipTitle(_ label: String) -> String {
        let base: String
        if let range = label.range(of: "·") ?? label.range(of: "-") {
            let suffix = label[range.upperBound...].trimmingCharacters(in: .whitespaces)
            base = suffix.isEmpty ? label : suffix
        } else {
            base = label
        }
        // Keep clean first word/phrase instead of slicing mid-word
        if let first = base.split(whereSeparator: { $0 == "&" || $0 == "," || $0 == "/" }).first {
            let trimmed = first.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return base
    }

    // MARK: - 2. Trip Map (Linked Places + Itinerary Route)

    private func tripMapView(_ trip: TripDetail) -> some View {
        let routeCoords: [CLLocationCoordinate2D] = trip.days
            .flatMap(\.items)
            .compactMap(\.resolvedCoordinate)
            .map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }

        return Map {
            if routeCoords.count >= 2 {
                MapPolyline(coordinates: routeCoords)
                    .stroke(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 5]))
            }
            ForEach(trip.places) { place in
                Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lng)) {
                    Button {
                        selectedPlace = place
                    } label: {
                        PlacePinMarker(place: place, baseURL: appState.baseURL)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    // MARK: - 3. Bookings & Offline Attachments (QuickLook PDF/Tickets)

    private func bookingsAndAttachmentsView(_ trip: TripDetail) -> some View {
        let allBookings: [(TripDay, TripBooking)] = trip.days.flatMap { day in
            day.bookings.map { (day, $0) }
        }
        return List {
            Section("Reservations & Bookings") {
                if allBookings.isEmpty {
                    Text("No bookings added yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(allBookings, id: \.1.id) { day, booking in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(booking.label, systemImage: booking.type.sfSymbol)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(day.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if let ref = booking.reference, !ref.isEmpty {
                                HStack {
                                    Text("Ref: \(ref)")
                                        .font(.caption.monospaced().weight(.medium))
                                        .foregroundStyle(Color.accentColor)
                                    Spacer()
                                    Button("Copy") {
                                        UIPasteboard.general.string = ref
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        showTemporaryBanner("Copied reference \(ref)")
                                    }
                                    .font(.caption2.weight(.semibold))
                                }
                            }
                            if let notes = booking.notes, !notes.isEmpty {
                                Text(notes)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !booking.attachments.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(booking.attachments) { att in
                                            Button {
                                                Task { await openAttachment(tripId: trip.id, att: att) }
                                            } label: {
                                                Label(att.filename, systemImage: "doc.richtext")
                                                    .font(.caption2.weight(.medium))
                                                    .lineLimit(1)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                if let firstDay = trip.days.first {
                    Button {
                        addBookingForDay = firstDay
                    } label: {
                        Label("Add Booking", systemImage: "plus.circle")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }

            Section {
                if trip.attachments.isEmpty {
                    Text("No attachments uploaded for this trip.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(trip.attachments) { att in
                        let isOffline = OfflineStore.shared.hasLocalAttachment(tripId: trip.id, attachment: att)
                        Button {
                            Task { await openAttachment(tripId: trip.id, att: att) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: att.filename.lowercased().hasSuffix(".pdf") ? "doc.richtext.fill" : "paperclip")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(att.filename)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 8) {
                                        Text(att.formattedSize)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        if isOffline {
                                            Label("Saved Offline", systemImage: "checkmark.circle.fill")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.green)
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: "eye")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text("Documents & Tickets (QuickLook Offline)")
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - 4. Packing Lists & Checklists (Offline-Queued Haptics)

    private func listsView(_ trip: TripDetail) -> some View {
        List {
            Section("Packing Lists") {
                if packingLists.isEmpty {
                    Button {
                        Task { await createDefaultPackingList(tripId: trip.id) }
                    } label: {
                        Label("Create Packing List", systemImage: "bag.badge.plus")
                    }
                } else {
                    ForEach(packingLists) { list in
                        let packedCount = list.items.filter { $0.packed == true }.count
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(list.name).font(.subheadline.weight(.bold))
                                Spacer()
                                Text("\(packedCount)/\(list.items.count)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            if !list.items.isEmpty {
                                ProgressView(value: Double(packedCount), total: Double(list.items.count))
                                    .tint(.green)
                            }
                        }
                        .padding(.vertical, 2)

                        ForEach(list.items) { entry in
                            Button {
                                Task { await togglePackingEntry(tripId: trip.id, listId: list.id, entry: entry) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: entry.packed == true ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20))
                                        .foregroundStyle(entry.packed == true ? .green : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.text ?? "")
                                            .font(.subheadline)
                                            .strikethrough(entry.packed == true)
                                            .foregroundStyle(entry.packed == true ? .secondary : .primary)
                                        if let cat = entry.category {
                                            Label(cat.label, systemImage: cat.sfSymbol)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if let qt = entry.qt, qt > 1 {
                                        Text("×\(qt)")
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Section("Checklists") {
                if checklists.isEmpty {
                    Button {
                        Task { await createDefaultChecklist(tripId: trip.id) }
                    } label: {
                        Label("Create Checklist", systemImage: "checklist")
                    }
                } else {
                    ForEach(checklists) { cl in
                        Text(cl.name).font(.subheadline.weight(.bold))
                        ForEach(cl.items) { entry in
                            Button {
                                Task { await toggleChecklistEntry(tripId: trip.id, listId: cl.id, entry: entry) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: entry.checked == true ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 20))
                                        .foregroundStyle(entry.checked == true ? Color.accentColor : .secondary)
                                    Text(entry.text ?? "")
                                        .font(.subheadline)
                                        .strikethrough(entry.checked == true)
                                        .foregroundStyle(entry.checked == true ? .secondary : .primary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - 5. Summary, Editable Notes & Expense Balance

    private func summaryView(_ trip: TripDetail) -> some View {
        List {
            Section("Overview") {
                LabeledContent("Days") {
                    Text("\(trip.days.count)").monospacedDigit()
                }
                LabeledContent("Linked Places") {
                    Text("\(trip.places.count)").monospacedDigit()
                }
                LabeledContent("Attachments") {
                    Text("\(trip.attachments.count)").monospacedDigit()
                }
                LabeledContent("Estimated Total") {
                    Text(String(format: "%.0f %@", trip.totalEstimatedCost, currency))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                if let synced = lastSyncedOffline {
                    LabeledContent("Offline Snapshot") {
                        Text(synced, style: .relative)
                            .foregroundStyle(.green)
                    }
                }
            }

            if !balance.isEmpty {
                Section("Expense Split") {
                    ForEach(balance.keys.sorted(), id: \.self) { member in
                        if let entry = balance[member] {
                            HStack {
                                Label(member, systemImage: "person.circle")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(String(format: "Paid %.0f %@", entry.paid, currency))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(String(format: "%+.0f %@", entry.balance, currency))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(entry.balance >= 0 ? .green : .red)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                if let notes = trip.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(notes).font(.body)
                } else {
                    Text("No trip notes yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    showEditTripNotes = true
                } label: {
                    Label("Edit Trip Notes (Works Offline)", systemImage: "square.and.pencil")
                        .font(.subheadline.weight(.medium))
                }
            } header: {
                Text("Trip Notes")
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Data Loading & Offline-Safe Mutations

    private func loadTrip() async {
        // Immediately hydrate from offline cache so flaky networks NEVER blank the screen
        if let cached = OfflineStore.shared.loadTripBundle(tripId: tripSummary.id) {
            detail = cached.detail
            packingLists = cached.packingLists
            checklists = cached.checklists
            balance = cached.balance
            lastSyncedOffline = cached.syncedAt
        }

        isLoading = true
        defer { isLoading = false }

        // Flush any queued edits before fetching fresh server state
        await appState.flushPendingMutations()

        do {
            if lastSyncedOffline != nil {
                // Keep pinned offline bundle completely up to date (including newly added attachments & images)
                let bundle = try await appState.downloadTripForOffline(tripId: tripSummary.id)
                detail = bundle.detail
                packingLists = bundle.packingLists
                checklists = bundle.checklists
                balance = bundle.balance
                lastSyncedOffline = bundle.syncedAt
            } else {
                async let dTask = appState.api.getTrip(id: tripSummary.id)
                async let pTask = appState.api.getPackingLists(tripId: tripSummary.id)
                async let cTask = appState.api.getChecklists(tripId: tripSummary.id)
                async let bTask = appState.api.getTripBalance(tripId: tripSummary.id)

                detail = try await dTask
                packingLists = (try? await pTask) ?? []
                checklists = (try? await cTask) ?? []
                balance = (try? await bTask) ?? [:]
            }
        } catch {
            // Never wipe hydrated offline cache on transient network errors
        }
    }

    private func saveForOffline() async {
        isDownloadingOffline = true
        defer { isDownloadingOffline = false }
        do {
            let bundle = try await appState.downloadTripForOffline(tripId: tripSummary.id)
            detail = bundle.detail
            packingLists = bundle.packingLists
            checklists = bundle.checklists
            balance = bundle.balance
            lastSyncedOffline = bundle.syncedAt
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showTemporaryBanner("Saved trip, photos & \(bundle.detail.attachments.count) attachment(s) for offline use")
        } catch {
            showTemporaryBanner("Offline download failed: \(error.localizedDescription)")
        }
    }

    private func saveTripNotes(notes: String) async {
        let synced = await appState.performOrQueue(.tripNotes(tripId: tripSummary.id, notes: notes))
        if let cur = detail {
            detail = TripDetail(
                id: cur.id, name: cur.name, archived: cur.archived,
                currency: cur.currency, notes: notes, archivalReview: cur.archivalReview,
                image: cur.image, imageId: cur.imageId, days: cur.days,
                places: cur.places, collaborators: cur.collaborators,
                shared: cur.shared, attachments: cur.attachments
            )
            persistLocalIfPinned()
        }
        showTemporaryBanner(synced ? "Trip notes saved" : "Saved offline · will sync when online")
    }

    private func saveDayNotes(day: TripDay, notes: String) async {
        let synced = await appState.performOrQueue(.dayNotes(tripId: tripSummary.id, dayId: day.id, label: day.label, notes: notes))
        if let cur = detail {
            let updatedDays = cur.days.map { d in
                d.id == day.id ? TripDay(id: d.id, label: d.label, dt: d.dt, notes: notes, items: d.items, bookings: d.bookings) : d
            }
            detail = TripDetail(
                id: cur.id, name: cur.name, archived: cur.archived,
                currency: cur.currency, notes: cur.notes, archivalReview: cur.archivalReview,
                image: cur.image, imageId: cur.imageId, days: updatedDays,
                places: cur.places, collaborators: cur.collaborators,
                shared: cur.shared, attachments: cur.attachments
            )
            persistLocalIfPinned()
        }
        showTemporaryBanner(synced ? "Day notes saved" : "Saved offline · will sync when online")
    }

    private func saveItemComment(dayId: Int, itemId: Int, comment: String) async {
        let synced = await appState.performOrQueue(.itemComment(tripId: tripSummary.id, dayId: dayId, itemId: itemId, comment: comment))
        if let cur = detail {
            let updatedDays = cur.days.map { day -> TripDay in
                guard day.id == dayId else { return day }
                let updatedItems = day.items.map { item -> TripItem in
                    guard item.id == itemId else { return item }
                    return TripItem(
                        id: item.id, time: item.time, text: item.text, comment: comment,
                        lat: item.lat, lng: item.lng, price: item.price, dayId: item.dayId,
                        status: item.status, place: item.place, image: item.image,
                        imageId: item.imageId, images: item.images, gpx: item.gpx,
                        paidBy: item.paidBy, links: item.links, attachments: item.attachments
                    )
                }
                return TripDay(id: day.id, label: day.label, dt: day.dt, notes: day.notes, items: updatedItems, bookings: day.bookings)
            }
            detail = TripDetail(
                id: cur.id, name: cur.name, archived: cur.archived,
                currency: cur.currency, notes: cur.notes, archivalReview: cur.archivalReview,
                image: cur.image, imageId: cur.imageId, days: updatedDays,
                places: cur.places, collaborators: cur.collaborators,
                shared: cur.shared, attachments: cur.attachments
            )
            persistLocalIfPinned()
        }
        showTemporaryBanner(synced ? "Note updated" : "Saved offline · will sync when online")
    }

    private func persistLocalIfPinned() {
        guard lastSyncedOffline != nil, let detail else { return }
        OfflineStore.shared.saveTripBundle(.init(
            detail: detail,
            packingLists: packingLists,
            checklists: checklists,
            balance: balance,
            syncedAt: lastSyncedOffline ?? Date()
        ))
    }

    private func openAttachment(tripId: Int, att: TripAttachment) async {
        let localURL = OfflineStore.shared.localAttachmentURL(tripId: tripId, attachment: att)
        if FileManager.default.fileExists(atPath: localURL.path) {
            previewFileURL = localURL
            return
        }
        do {
            let data = try await appState.api.downloadAttachment(tripId: tripId, attachmentId: att.id)
            let saved = try OfflineStore.shared.saveAttachmentData(data, tripId: tripId, attachment: att)
            appState.refreshCacheMetrics()
            previewFileURL = saved
        } catch {
            showTemporaryBanner("Could not download attachment offline")
        }
    }

    private func togglePackingEntry(tripId: Int, listId: Int, entry: PackingListEntry) async {
        let nextPacked = !(entry.packed ?? false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let lIdx = packingLists.firstIndex(where: { $0.id == listId }),
           let iIdx = packingLists[lIdx].items.firstIndex(where: { $0.id == entry.id }) {
            packingLists[lIdx].items[iIdx].packed = nextPacked
        }
        let synced = await appState.performOrQueue(.packingToggle(
            tripId: tripId, listId: listId, itemId: entry.id,
            text: entry.text, qt: entry.qt, category: entry.category, packed: nextPacked
        ))
        persistLocalIfPinned()
        if !synced {
            showTemporaryBanner("Saved offline · will sync when online")
        }
    }

    private func toggleChecklistEntry(tripId: Int, listId: Int, entry: ChecklistEntry) async {
        let nextChecked = !(entry.checked ?? false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let lIdx = checklists.firstIndex(where: { $0.id == listId }),
           let iIdx = checklists[lIdx].items.firstIndex(where: { $0.id == entry.id }) {
            checklists[lIdx].items[iIdx].checked = nextChecked
        }
        let synced = await appState.performOrQueue(.checklistToggle(
            tripId: tripId, listId: listId, itemId: entry.id,
            text: entry.text, checked: nextChecked
        ))
        persistLocalIfPinned()
        if !synced {
            showTemporaryBanner("Saved offline · will sync when online")
        }
    }

    private func createDefaultPackingList(tripId: Int) async {
        if let created = try? await appState.api.createPackingList(tripId: tripId, name: "Essentials") {
            packingLists.append(created)
        }
    }

    private func createDefaultChecklist(tripId: Int) async {
        if let created = try? await appState.api.createChecklist(tripId: tripId, name: "Before Departure") {
            checklists.append(created)
        }
    }

    private func subscribeCalendar() async {
        var details = try? await appState.api.getCalendarDetails(tripId: tripSummary.id)
        if details == nil {
            details = try? await appState.api.createCalendarFeed(tripId: tripSummary.id)
        }
        guard let rawURL = details?.url,
              let fullURL = TripURLResolver.assetURL(for: rawURL, baseURL: appState.baseURL) else { return }
        let webcalString = fullURL.absoluteString
            .replacingOccurrences(of: "https://", with: "webcal://")
            .replacingOccurrences(of: "http://", with: "webcal://")
        if let webcalURL = URL(string: webcalString) {
            openURL(webcalURL)
        }
    }

    private func showTemporaryBanner(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) { statusBanner = text }
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeOut(duration: 0.2)) { statusBanner = nil }
        }
    }
}

// MARK: - Rich Itinerary Row (Inline Links, Attachments & Multi-Line Comments)

private struct TripItemRow: View {
    let item: TripItem
    let currency: String
    let tripId: Int
    let onTapRow: () -> Void
    let onTapPlace: () -> Void
    let onOpenLink: (String) -> Void
    let onOpenAttachment: (TripAttachment) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onTapRow) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let time = item.time, !time.isEmpty {
                        Text(time)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }

                    Text(item.text)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 6)

                    if let status = item.status {
                        Text(status.label)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(statusColor(status).opacity(0.14), in: Capsule())
                            .foregroundStyle(statusColor(status))
                    }

                    if let price = item.price, price > 0 {
                        Text(String(format: "%.0f %@", price, currency))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)

            // Linked Place pill + inline route/tel/mailto links + inline attachment pills
            let hasPills = item.place != nil || !(item.links ?? []).isEmpty || !item.attachments.isEmpty
            if hasPills {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let place = item.place {
                            let col = Color(hex: place.category.color)
                            Button(action: onTapPlace) {
                                HStack(spacing: 5) {
                                    Circle().fill(col).frame(width: 7, height: 7)
                                    Text(place.name).font(.caption.weight(.semibold))
                                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                                }
                                .foregroundStyle(col)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(col.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(item.links ?? []) { link in
                            Button {
                                onOpenLink(link.url)
                            } label: {
                                Label(link.displayTitle, systemImage: link.sfSymbol)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.blue.opacity(0.11), in: Capsule())
                                    .foregroundStyle(.blue)
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(item.attachments) { att in
                            Button {
                                onOpenAttachment(att)
                            } label: {
                                Label(att.filename, systemImage: "paperclip")
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                                    .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let comment = item.comment, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(action: onTapRow) {
                    Text(comment)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 3)
    }

    private func statusColor(_ status: TripItemStatus) -> Color {
        switch status {
        case .booked: return .green
        case .pending: return .indigo
        case .constraint: return .orange
        case .optional: return .secondary
        }
    }
}

// MARK: - Item Detail Sheet (Full Multi-line Notes, Quick Offline Note Edit, Links, Photos & Attachments)

private struct TripItemDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let tripId: Int
    let item: TripItem
    let currency: String
    let baseURL: URL?
    let onTapPlace: (PlaceItem) -> Void
    let onOpenAttachment: (TripAttachment) -> Void
    let onSaveComment: (String) async -> Void

    @State private var commentDraft: String
    @State private var isEditingNote = false
    @State private var isSaving = false

    init(
        tripId: Int,
        item: TripItem,
        currency: String,
        baseURL: URL?,
        onTapPlace: @escaping (PlaceItem) -> Void,
        onOpenAttachment: @escaping (TripAttachment) -> Void,
        onSaveComment: @escaping (String) async -> Void
    ) {
        self.tripId = tripId
        self.item = item
        self.currency = currency
        self.baseURL = baseURL
        self.onTapPlace = onTapPlace
        self.onOpenAttachment = onOpenAttachment
        self.onSaveComment = onSaveComment
        _commentDraft = State(initialValue: item.comment ?? "")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            if let time = item.time, !time.isEmpty {
                                Label(time, systemImage: "clock")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let status = item.status {
                                Text(status.label)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                            if let price = item.price, price > 0 {
                                Text(String(format: "%.0f %@", price, currency))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(item.text)
                            .font(.title3.bold())
                    }
                    .padding(.vertical, 4)

                    if let place = item.place {
                        Button {
                            onTapPlace(place)
                        } label: {
                            HStack {
                                Circle().fill(Color(hex: place.category.color)).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Text(place.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                // Quick on-the-go note editing (works offline!)
                Section {
                    if isEditingNote {
                        TextEditor(text: $commentDraft)
                            .frame(minHeight: 110)
                        HStack {
                            Button("Cancel") {
                                commentDraft = item.comment ?? ""
                                isEditingNote = false
                            }
                            .foregroundStyle(.secondary)
                            Spacer()
                            Button(isSaving ? "Saving…" : "Save Note") {
                                Task {
                                    isSaving = true
                                    await onSaveComment(commentDraft)
                                    isSaving = false
                                    isEditingNote = false
                                }
                            }
                            .fontWeight(.semibold)
                            .disabled(isSaving)
                        }
                    } else {
                        if commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("No note yet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(commentDraft)
                                .font(.body)
                                .textSelection(.enabled)
                        }
                        Button {
                            isEditingNote = true
                        } label: {
                            Label(commentDraft.isEmpty ? "Add Quick Note" : "Edit Note (Works Offline)", systemImage: "square.and.pencil")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                } header: {
                    Text("Notes")
                }

                if let links = item.links, !links.isEmpty {
                    Section("Links & Routes") {
                        ForEach(links) { link in
                            if let url = URL(string: link.url) {
                                Button {
                                    openURL(url)
                                } label: {
                                    HStack {
                                        Image(systemName: link.sfSymbol)
                                            .foregroundStyle(Color.accentColor)
                                            .frame(width: 22)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(link.displayTitle)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(link.url)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                let gallery = item.images ?? []
                if !gallery.isEmpty {
                    Section("Photos") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(gallery) { img in
                                    CachedAsyncImage(remotePath: img.url, baseURL: baseURL) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color(.secondarySystemGroupedBackground))
                                    }
                                    .frame(width: 160, height: 110)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                if !item.attachments.isEmpty {
                    Section("Attachments (QuickLook Offline)") {
                        ForEach(item.attachments) { att in
                            Button {
                                onOpenAttachment(att)
                            } label: {
                                HStack {
                                    Image(systemName: "doc.richtext.fill")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(att.filename).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                        Text(att.formattedSize).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if OfflineStore.shared.hasLocalAttachment(tripId: tripId, attachment: att) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Itinerary Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Quick Note Editor Sheet (Trip Notes & Day Notes)

private struct QuickNoteEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var text: String
    let onSave: (String) async -> Void
    @State private var isSaving = false

    init(title: String, initialText: String, onSave: @escaping (String) async -> Void) {
        self.title = title
        _text = State(initialValue: initialText)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $text)
                    .padding(10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                Label("Saves immediately when online, or queues locally in Airplane Mode and syncs automatically once back online.", systemImage: "airplane")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Save") {
                        Task {
                            isSaving = true
                            await onSave(text)
                            isSaving = false
                            dismiss()
                        }
                    }
                    .disabled(isSaving)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
