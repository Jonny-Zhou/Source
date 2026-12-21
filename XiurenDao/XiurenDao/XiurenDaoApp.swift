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
    @State private var lockError: String?
    @State private var unlocking = false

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
                    LockScreen(errorMessage: lockError, unlocking: unlocking,
                               onFaceID: { Task { await unlock(mode: .biometrics) } },
                               onPasscode: { Task { await unlock(mode: .passcode) } })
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
                if appLockEnabled && isLocked { await unlock(mode: .biometrics) }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background { store.flush() }
                switch phase {
                case .background:
                    if appLockEnabled { isLocked = true }
                case .active:
                    if appLockEnabled && isLocked {
                        Task { await unlock(mode: .biometrics) }
                    }
                default:
                    break
                }
            }
        }
    }

    private enum UnlockMode { case biometrics, passcode }

    /// 解锁：人脸/指纹可重试，失败给重试与密码兜底；设备无密码时不锁死
    private func unlock(mode: UnlockMode) async {
        guard !unlocking else { return }
        await MainActor.run { unlocking = true; lockError = nil }
        defer { Task { @MainActor in unlocking = false } }
        let context = LAContext()
        context.localizedFallbackTitle = mode == .passcode ? "输入密码" : ""
        let policy: LAPolicy = mode == .biometrics
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication
        var error: NSError?
        guard context.canEvaluatePolicy(policy, error: &error) else {
            if mode == .biometrics {
                // 人脸不可用（未录入/被锁）：直接走密码兜底
                await MainActor.run { lockError = "人脸不可用，请用密码解锁" }
                await unlockWithPasscode(context: context)
            } else {
                await MainActor.run { isLocked = false }
            }
            return
        }
        let result: (Bool, Error?) = await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: "解锁秀人岛") { ok, err in
                continuation.resume(returning: (ok, err))
            }
        }
        await MainActor.run {
            if result.0 {
                isLocked = false
                lockError = nil
            } else if let laError = result.1 as? LAError {
                switch laError.code {
                case .userCancel, .systemCancel, .appCancel:
                    lockError = "已取消，可重试人脸或用密码解锁"
                case .authenticationFailed:
                    lockError = "人脸验证未通过，可重试或用密码解锁"
                case .biometryLockout:
                    lockError = "人脸已被锁定，请用密码解锁"
                case .biometryNotAvailable, .biometryNotEnrolled:
                    lockError = "人脸不可用，请用密码解锁"
                default:
                    lockError = "解锁失败，可重试或用密码解锁"
                }
            } else {
                lockError = "解锁失败，可重试或用密码解锁"
            }
        }
    }

    private func unlockWithPasscode(context: LAContext) async {
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            await MainActor.run { isLocked = false }
            return
        }
        let success: Bool = await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁秀人岛") { ok, _ in
                continuation.resume(returning: ok)
            }
        }
        await MainActor.run {
            if success {
                isLocked = false
                lockError = nil
            } else {
                lockError = "密码验证未通过，可重试"
            }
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

/// 锁定屏：中性图标 + 人脸重试 + 密码兜底（验证失败给明确提示）
struct LockScreen: View {
    var errorMessage: String? = nil
    var unlocking: Bool = false
    let onFaceID: () -> Void
    let onPasscode: () -> Void

    var body: some View {
        ZStack {
            XTheme.bg.ignoresSafeArea()
            VStack(spacing: 24) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 52, weight: .light))
                    .foregroundColor(XTheme.accent)
                    .frame(width: 110, height: 110)
                    .glassCapsule(radius: 32)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(XTheme.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                VStack(spacing: 12) {
                    Button(action: onFaceID) {
                        HStack(spacing: 8) {
                            if unlocking {
                                ProgressView().scaleEffect(0.85).tint(XTheme.text)
                            } else {
                                Image(systemName: "faceid")
                            }
                            Text(errorMessage == nil ? "人脸解锁" : "重试人脸")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundColor(XTheme.text)
                        .frame(width: 220)
                        .padding(.vertical, 13)
                    }
                    .glassCapsule(radius: 24)
                    .disabled(unlocking)

                    Button(action: onPasscode) {
                        HStack(spacing: 8) {
                            Image(systemName: "key.fill")
                            Text("输入密码")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(width: 220)
                        .padding(.vertical, 13)
                        .background(XTheme.accent)
                        .clipShape(Capsule())
                    }
                    .disabled(unlocking)
                }
            }
        }
    }
}
