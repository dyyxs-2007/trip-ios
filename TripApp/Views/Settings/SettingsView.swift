import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var showSignOutConfirm = false
    @State private var showClearCacheConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section("Self-Hosted Server") {
                    LabeledContent("Instance") {
                        Text(appState.session?.serverURL ?? "—")
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    LabeledContent("Server Version") {
                        Text(appState.session?.serverVersion.map { "v\($0)" } ?? "Unknown")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Account") {
                        Text(appState.userSettings?.username ?? appState.session?.username ?? "—")
                    }
                    LabeledContent("Auth Mode") {
                        Text(appState.session?.authMode == .apiToken ? "API Token (X-Api-Token)" : "JWT + Refresh")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await appState.syncAll() }
                    } label: {
                        HStack {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if appState.isSyncing {
                                ProgressView()
                            } else if let last = appState.lastSyncedAt {
                                Text(last, style: .relative)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Offline Storage") {
                    LabeledContent("Saved Trips Offline") {
                        Text("\(appState.cachedTripIDs.count)")
                            .monospacedDigit()
                    }
                    LabeledContent("Cached Places") {
                        Text("\(appState.places.count)")
                            .monospacedDigit()
                    }
                    LabeledContent("Pending Offline Edits") {
                        Text("\(appState.pendingMutationCount)")
                            .monospacedDigit()
                            .foregroundStyle(appState.pendingMutationCount > 0 ? .orange : .secondary)
                    }
                    LabeledContent("Disk Usage") {
                        Text(ByteCountFormatter.string(fromByteCount: appState.offlineCacheBytes, countStyle: .file))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if !appState.cachedTripIDs.isEmpty {
                        Button {
                            Task { await appState.syncAllOfflineTrips() }
                        } label: {
                            HStack {
                                Label("Refresh All Offline Trips", systemImage: "arrow.clockwise.icloud")
                                Spacer()
                                if appState.isSyncingOfflineTrips { ProgressView() }
                            }
                        }
                    }
                    Button("Clear Offline Cache", role: .destructive) {
                        showClearCacheConfirm = true
                    }
                }

                if let stg = appState.userSettings {
                    Section("Server Preferences") {
                        LabeledContent("Currency", value: stg.currency)
                        LabeledContent("Map Provider", value: stg.mapProvider.uppercased())
                        LabeledContent("2FA (TOTP)", value: stg.totpEnabled ? "Enabled" : "Off")
                        LabeledContent("Low Network Mode", value: stg.modeLowNetwork == true ? "On" : "Off")
                    }
                }

                Section("About TRIP for iOS") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Community Companion Client for itskovacs/trip")
                            .font(.subheadline.weight(.semibold))
                        Text("Free, MIT open-source, zero telemetry, zero ads, zero tracking. Connects directly to your own self-hosted TRIP instance.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)

                    if let url = URL(string: "https://github.com/itskovacs/trip") {
                        Link(destination: url) {
                            Label("Upstream TRIP on GitHub", systemImage: "arrow.up.right.square")
                        }
                    }
                }

                Section {
                    Button("Sign Out & Disconnect", role: .destructive) {
                        showSignOutConfirm = true
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings")
            .confirmationDialog("Clear cached trips, images, and attachments?", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
                Button("Clear Cache", role: .destructive) {
                    OfflineStore.shared.clearAll()
                    appState.refreshCacheMetrics()
                }
            }
            .confirmationDialog("Disconnect from this TRIP server?", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) {
                    appState.signOut()
                }
            }
        }
    }
}
