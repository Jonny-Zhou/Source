// GlassLab — 液态玻璃仿制测试软件
// 玻璃手法与参数源自 bilalgursen/liquid-glass 与 Glass-HQ（MIT），
// 字色迟滞与性能预算源自 Atrium Desktop 简报。

import SwiftUI

@main
struct GlassLabApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
        }
    }
}
