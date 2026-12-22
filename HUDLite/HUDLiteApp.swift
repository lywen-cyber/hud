import SwiftUI

@main
struct HUDLiteApp: App {
    @StateObject private var store = HUDStore()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
