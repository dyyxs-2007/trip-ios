import SwiftUI

struct TripsListView: View {
    @Environment(AppState.self) private var appState
    @State private var showArchived = false
    @State private var showCreateTrip = false
    @State private var autoOpenTripId: Int? = nil

    private var activeTrips: [TripSummary] {
        appState.trips.filter { $0.archived != true }
    }

    private var archivedTrips: [TripSummary] {
        appState.trips.filter { $0.archived == true }
    }

    var body: some View {
        NavigationStack {
            List {
                if appState.isOffline {
                    Section {
                        Label("Offline Mode — showing cached trips. Trips marked Offline Ready include attachments & checklists.", systemImage: "airplane")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if activeTrips.isEmpty && !appState.isSyncing {
                    ContentUnavailableView(
                        "No Trips Yet",
                        systemImage: "suitcase",
                        description: Text("Create a trip to organize your days, bookings, and saved POIs.")
                    )
                } else {
                    Section("Upcoming & Active") {
                        ForEach(activeTrips) { trip in
                            NavigationLink(value: trip) {
                                TripRowCard(
                                    trip: trip,
                                    baseURL: appState.baseURL,
                                    isCachedOffline: appState.cachedTripIDs.contains(trip.id)
                                )
                            }
                        }
                    }
                }

                if !archivedTrips.isEmpty {
                    Section {
                        DisclosureGroup("Archived (\(archivedTrips.count))", isExpanded: $showArchived) {
                            ForEach(archivedTrips) { trip in
                                NavigationLink(value: trip) {
                                    TripRowCard(
                                        trip: trip,
                                        baseURL: appState.baseURL,
                                        isCachedOffline: appState.cachedTripIDs.contains(trip.id)
                                    )
                                }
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
                await appState.syncAll()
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

                if isCachedOffline {
                    Label("Offline Ready", systemImage: "arrow.down.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
