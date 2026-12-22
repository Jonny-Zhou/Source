// 美人图 — 入口：深浅跟随系统（设置可改）、隐私锁、后台遮罩
import SwiftUI
import LocalAuthentication

@main
struct MeiRenTuApp: App {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("privacyLock") private var privacyLock = false
    @AppStorage("privacyBlur") private var privacyBlur = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var locked = false
    @State private var covered = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                if covered && privacyBlur && !locked {
                    // 后台模糊：毛玻璃盖住界面，不露出内容
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .ignoresSafeArea()
                }
                if locked {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        VStack(spacing: 14) {
                            Text("美")
                                .font(.system(size: 54, weight: .bold, design: .serif))
                                .foregroundColor(.white)
                            if locked {
                                Button("解锁") { unlock() }
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 26).padding(.vertical, 12)
                                    .glassCapsule()
                            }
                        }
                    }
                }
            }
            .preferredColorScheme(colorScheme)
            .onChange(of: scenePhase) { phase in
                switch phase {
                case .background:
                    covered = true
                    if privacyLock { locked = true }
                case .inactive:
                    covered = true
                case .active:
                    covered = false
                    if locked { unlock() }
                @unknown default:
                    break
                }
            }
            .onAppear {
                AppLog.shared.log("launch")
                if privacyLock { locked = true; unlock() }
            }
        }
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private func unlock() {
        let ctx = LAContext()
        var error: NSError?
        let policy: LAPolicy = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication
        ctx.evaluatePolicy(policy, localizedReason: "解锁美人图") { ok, _ in
            DispatchQueue.main.async {
                if ok { locked = false }
            }
        }
    }
}
