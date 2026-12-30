import SwiftUI

@main
struct TripIOSApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            Group {
                if appState.isAuthenticated {
                    MainTabView()
                } else {
                    ServerConnectView()
                }
            }
            .environment(appState)
            .preferredColorScheme(resolvedColorScheme)
        }
    }

    private var resolvedColorScheme: ColorScheme? {
        guard let dark = appState.userSettings?.modeDark else { return nil }
        return dark ? .dark : nil
    }
}

struct MainTabView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        TabView(selection: $state.selectedTab) {
            PlacesMapView()
                .tabItem {
                    Label("Map", systemImage: "map")
                }
                .tag(AppState.AppTab.map)

            TripsListView()
                .tabItem {
                    Label("Trips", systemImage: "suitcase")
                }
                .tag(AppState.AppTab.trips)

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .tag(AppState.AppTab.settings)
        }
    }
}
