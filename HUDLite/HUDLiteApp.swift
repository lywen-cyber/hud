import SwiftUI

@main
struct HUDLiteApp: App {
    @StateObject private var store = HUDStore()
    @AppStorage("appearance.theme") private var theme = AppTheme.light

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
                .preferredColorScheme(theme.scheme)
        }
    }
}
