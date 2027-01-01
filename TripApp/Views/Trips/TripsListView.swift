import SwiftUI

struct TripsListView: View {
    @Environment(AppState.self) private var appState
    @State private var showArchived = false
    @State private var showCreateTrip = false
    @State private var autoOpenTripId: Int? = nil
    @State private var busyTripId: Int? = nil

    private var activeTrips: [TripSummary] {
        appState.trips.filter { $0.archived != true }
    }

    private var archivedTrips: [TripSummary] {
        appState.trips.filter { $0.archived == true }
    }

    var body: some View {
        NavigationStack {
            List {
                if appState.isOffline || appState.pendingMutationCount > 0 {
                    Section {
                        if appState.isOffline {
                            Label("Offline Mode — showing cached trips. Trips marked Offline Ready keep itineraries, links & attachments intact.", systemImage: "airplane")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                        if appState.pendingMutationCount > 0 {
                            HStack {
                                Label("\(appState.pendingMutationCount) offline edit\(appState.pendingMutationCount == 1 ? "" : "s") waiting to sync", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.indigo)
                                Spacer()
                                Button("Sync") {
                                    Task { await appState.syncAll(refreshPinnedOfflineTrips: true) }
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }

                if activeTrips.isEmpty && !appState.isSyncing {
                    ContentUnavailableView(
                        "No Trips Yet",
                        systemImage: "suitcase",
                        description: Text("Create a trip to organize your days, bookings, and saved POIs.")
                    )
                } else {
                    Section {
                        ForEach(activeTrips) { trip in
                            tripNavigationRow(trip)
                        }
                    } header: {
                        HStack {
                            Text("Upcoming & Active")
                            Spacer()
                            if !appState.cachedTripIDs.isEmpty {
                                Text("\(appState.cachedTripIDs.count) offline")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.green)
                                    .textCase(nil)
                            }
                        }
                    } footer: {
                        if !activeTrips.isEmpty {
                            Text("Swipe a trip to pin or unpin offline storage (includes attachments & photos).")
                        }
                    }
                }

                if !archivedTrips.isEmpty {
                    Section {
                        DisclosureGroup("Archived (\(archivedTrips.count))", isExpanded: $showArchived) {
                            ForEach(archivedTrips) { trip in
                                tripNavigationRow(trip)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Trips")
            .navigationDestination(for: TripSummary.self) { trip in
                TripDetailView(tripSummary: trip)
            }
            .navigationDestination(item: $autoOpenTripId) { tid in
                if let match = appState.trips.first(where: { $0.id == tid }) {
                    TripDetailView(tripSummary: match)
                }
            }
            .toolbar {
                if !appState.cachedTripIDs.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            Task { await appState.syncAllOfflineTrips() }
                        } label: {
                            if appState.isSyncingOfflineTrips {
                                ProgressView()
                            } else {
                                Label("Sync Offline", systemImage: "arrow.clockwise.icloud")
                            }
                        }
                        .accessibilityLabel("Refresh all offline trips")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreateTrip = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Create Trip")
                }
            }
            .refreshable {
                await appState.syncAll(refreshPinnedOfflineTrips: true)
            }
            .sheet(isPresented: $showCreateTrip) {
                CreateTripSheet()
            }
            .onAppear {
                checkAutoOpen(appState.trips)
            }
            .onChange(of: appState.trips) { _, newTrips in
                checkAutoOpen(newTrips)
            }
        }
    }

    private func tripNavigationRow(_ trip: TripSummary) -> some View {
        let isCached = appState.cachedTripIDs.contains(trip.id)
        return NavigationLink(value: trip) {
            TripRowCard(
                trip: trip,
                baseURL: appState.baseURL,
                isCachedOffline: isCached,
                isBusy: busyTripId == trip.id
            )
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if isCached {
                Button(role: .destructive) {
                    appState.unpinOfflineTrip(tripId: trip.id)
                } label: {
                    Label("Remove Offline", systemImage: "trash")
                }
            } else {
                Button {
                    Task {
                        busyTripId = trip.id
                        _ = try? await appState.downloadTripForOffline(tripId: trip.id)
                        busyTripId = nil
                    }
                } label: {
                    Label("Save Offline", systemImage: "arrow.down.circle")
                }
                .tint(.green)
            }
        }
    }

    private func checkAutoOpen(_ list: [TripSummary]) {
        #if DEBUG
        if autoOpenTripId == nil,
           let envIdStr = ProcessInfo.processInfo.environment["TRIP_DEMO_TRIP_ID"],
           let tid = Int(envIdStr),
           list.contains(where: { $0.id == tid }) {
            autoOpenTripId = tid
        }
        #endif
    }
}

private struct TripRowCard: View {
    let trip: TripSummary
    let baseURL: URL?
    let isCachedOffline: Bool
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 14) {
            CachedAsyncImage(remotePath: trip.image, baseURL: baseURL) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .overlay {
                        Image(systemName: "suitcase.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                    }
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            VStack(alignment: .leading, spacing: 5) {
                Text(trip.name)
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    Label("\(trip.days) day\(trip.days == 1 ? "" : "s")", systemImage: "calendar")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    if !trip.collaborators.isEmpty {
                        Label("\(trip.collaborators.count)", systemImage: "person.2")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let currency = trip.currency, !currency.isEmpty {
                        Text(currency)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                if isBusy {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.75)
                        Text("Downloading offline…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if isCachedOffline {
                    Label("Offline Ready", systemImage: "arrow.down.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
