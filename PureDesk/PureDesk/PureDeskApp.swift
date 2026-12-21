import SwiftUI

@main
struct PureDeskApp: App {
    @StateObject private var store = DeskStore()
    var body: some Scene {
        WindowGroup {
            DesktopView()
                .environmentObject(store)
                .preferredColorScheme(store.colorSchemeOverride)
        }
    }
}
