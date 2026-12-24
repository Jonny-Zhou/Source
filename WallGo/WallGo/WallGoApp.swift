// WallGo（壁纸走起）— 入口。图源 Wallhaven 官方 API，默认只看安全壁纸。
import SwiftUI

@main
struct WallGoApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var favorites = FavoritesStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(favorites)
                .onAppear { AppLog.shared.log("launch WallGo 1.0.2 (3)") }
        }
    }
}
