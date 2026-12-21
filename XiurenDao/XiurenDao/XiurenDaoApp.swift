// 秀人岛 — 应用入口（隐私遮罩 + 应用锁 + 线路引导）
import SwiftUI
import UIKit
import LocalAuthentication

/// DownCore 后台会话唤醒转发（后台下载交接完成时系统回调）
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if !DownloadEngine.shared.handleBackgroundEvents(
            identifier: identifier, completionHandler: completionHandler) {
            completionHandler()
        }
    }
}

@main
struct XiurenDaoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var site = SiteClient()
    @StateObject private var store = Store()
    @StateObject private var downloads = DownloadManager()

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("privacyBlur") private var privacyBlur = true
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @State private var isLocked = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                    .environmentObject(site)
                    .environmentObject(store)
                    .environmentObject(downloads)

                if privacyBlur && scenePhase != .active {
                    PrivacyCover()
                }

                if isLocked {
                    LockScreen { Task { await unlock() } }
                }
            }
            .task {
                // DownCore 接入：日志进宿主日志；图片网络失败自动测速切线
                DownloadEngine.logger = { XRDLog.write($0) }
                ImagePipeline.shared.onNetworkFailure = { [weak site] in
                    await site?.retestMirrors()
                }
                if appLockEnabled { isLocked = true }
                await site.bootstrap(store: store)
                if appLockEnabled && isLocked { await unlock() }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background { store.flush() }
                switch phase {
                case .background:
                    if appLockEnabled { isLocked = true }
                case .active:
                    if appLockEnabled && isLocked {
                        Task { await unlock() }
                    }
                default:
                    break
                }
            }
        }
    }

    /// Face ID / Touch ID / 设备密码解锁；设备无密码时不锁死
    private func unlock() async {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isLocked = false
            return
        }
        let success: Bool = await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁秀人岛") { ok, _ in
                continuation.resume(returning: ok)
            }
        }
        if success {
            await MainActor.run { isLocked = false }
        }
    }
}

/// 后台隐私遮罩：毛玻璃 + 中性图标，不露出任何内容
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .light))
                .foregroundColor(XTheme.secondary)
                .frame(width: 96, height: 96)
                .glassCapsule(radius: 28)
        }
        .ignoresSafeArea()
    }
}

/// 锁定屏：中性图标 + 解锁按钮
struct LockScreen: View {
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            VStack(spacing: 28) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 52, weight: .light))
                    .foregroundColor(XTheme.accent)
                    .frame(width: 110, height: 110)
                    .glassCapsule(radius: 32)

                Button(action: onUnlock) {
                    HStack(spacing: 8) {
                        Image(systemName: "faceid")
                        Text("解锁")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundColor(XTheme.text)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 13)
                }
                .glassCapsule(radius: 24)
            }
        }
    }
}
