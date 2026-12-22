import SwiftUI

@main
struct HUDLiteApp: App {
    @StateObject private var store = HUDStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance.theme") private var theme = AppTheme.light

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
                .preferredColorScheme(theme.scheme)
                .onChange(of: phase) { _, newPhase in
                    // Writes are queued off-main; drain before the app
                    // can be killed in the background.
                    if newPhase != .active { store.flushPendingWrites() }
                }
        }
    }
}
