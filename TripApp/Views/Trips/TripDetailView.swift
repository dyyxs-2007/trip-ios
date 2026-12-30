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

    @State private var showAddDay = false
    @State private var addItemForDay: TripDay?
    @State private var addBookingForDay: TripDay?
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
                ContentUnavailableView("Trip Unavailable Offline", systemImage: "wifi.slash", description: Text("Connect once and tap Save Offline to access this trip without internet."))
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
                    Button("Subscribe in Apple Calendar (.ics)", systemImage: "calendar") {
                        Task { await subscribeCalendar() }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await loadTrip() }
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
        .sheet(item: $previewFileURL) { url in
            QuickLookPreview(url: url)
                .ignoresSafeArea()
        }
    }

    // MARK: - 1. Itinerary Timeline (Honors sc_trip.jpg clean card rhythm)

    private func itineraryView(_ trip: TripDetail) -> some View {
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
                        if let notes = day.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }

                        ForEach(day.items) { item in
                            TripItemRow(item: item, currency: currency) {
                                if let p = item.place { selectedPlace = p }
                            }
                        }

                        Button {
                            addItemForDay = day
                        } label: {
                            Label("Add Item", systemImage: "plus.circle")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    } header: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(day.label)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .textCase(nil)
                                if let dt = day.dt, !dt.isEmpty {
                                    Text(dt)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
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
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await loadTrip() }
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

    // MARK: - 4. Packing Lists & Checklists (With Haptics)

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

    // MARK: - 5. Summary, Notes & Expense Balance

    private func summaryView(_ trip: TripDetail) -> some View {
        List {
            Section("Overview") {
                LabeledContent("Days") {
                    Text("\(trip.days.count)").monospacedDigit()
                }
                LabeledContent("Linked Places") {
                    Text("\(trip.places.count)").monospacedDigit()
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

            if let notes = trip.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section("Trip Notes") {
                    Text(notes).font(.body)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Data Loading & Actions

    private func loadTrip() async {
        // Immediately hydrate from offline cache if present
        if let cached = OfflineStore.shared.loadTripBundle(tripId: tripSummary.id) {
            detail = cached.detail
            packingLists = cached.packingLists
            checklists = cached.checklists
            balance = cached.balance
            lastSyncedOffline = cached.syncedAt
        }

        isLoading = true
        defer { isLoading = false }
        do {
            async let dTask = appState.api.getTrip(id: tripSummary.id)
            async let pTask = appState.api.getPackingLists(tripId: tripSummary.id)
            async let cTask = appState.api.getChecklists(tripId: tripSummary.id)
            async let bTask = appState.api.getTripBalance(tripId: tripSummary.id)

            let d = try await dTask
            let p = (try? await pTask) ?? []
            let c = (try? await cTask) ?? []
            let b = (try? await bTask) ?? [:]

            detail = d
            packingLists = p
            checklists = c
            balance = b

            if lastSyncedOffline != nil {
                OfflineStore.shared.saveTripBundle(.init(detail: d, packingLists: p, checklists: c, balance: b, syncedAt: Date()))
                lastSyncedOffline = Date()
            }
        } catch {
            // Keep cached bundle if offline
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
        // Optimistic update
        if let lIdx = packingLists.firstIndex(where: { $0.id == listId }),
           let iIdx = packingLists[lIdx].items.firstIndex(where: { $0.id == entry.id }) {
            packingLists[lIdx].items[iIdx].packed = nextPacked
        }
        _ = try? await appState.api.updatePackingEntry(
            tripId: tripId,
            listId: listId,
            itemId: entry.id,
            PackingListEntryUpdateRequest(text: entry.text, qt: entry.qt, category: entry.category, packed: nextPacked)
        )
    }

    private func toggleChecklistEntry(tripId: Int, listId: Int, entry: ChecklistEntry) async {
        let nextChecked = !(entry.checked ?? false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let lIdx = checklists.firstIndex(where: { $0.id == listId }),
           let iIdx = checklists[lIdx].items.firstIndex(where: { $0.id == entry.id }) {
            checklists[lIdx].items[iIdx].checked = nextChecked
        }
        _ = try? await appState.api.updateChecklistEntry(
            tripId: tripId,
            listId: listId,
            itemId: entry.id,
            ChecklistEntryUpdateRequest(text: entry.text, checked: nextChecked)
        )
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

private struct TripItemRow: View {
    let item: TripItem
    let currency: String
    let onTapPlace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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

            if let place = item.place {
                let col = Color(hex: place.category.color)
                Button(action: onTapPlace) {
                    HStack(spacing: 6) {
                        Circle().fill(col).frame(width: 7, height: 7)
                        Text(place.name)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(col)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(col.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if let comment = item.comment, !comment.isEmpty {
                Text(comment)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
