// 秀人岛 — 四页签根视图（深色优先）
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                FeedView(feedKey: "home", listPath: "/", title: "热点", isHome: true)
            }
            .tabItem { Label("热点", systemImage: "flame") }

            NavigationStack {
                CategoryView()
            }
            .tabItem { Label("分类", systemImage: "square.grid.2x2") }

            NavigationStack {
                DownloadedView()
            }
            .tabItem { Label("已下载", systemImage: "arrow.down.circle") }

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(XTheme.accent)
        .preferredColorScheme(.dark)
    }
}
