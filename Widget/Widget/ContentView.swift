import SwiftUI
import UIKit

/// 签名小组件应用（1.0.6）：界面与桌面小组件同款——
/// SideStore AltWidget 的面（倒计时环、分页箭头），卡面换系统液态玻璃
/// （iOS 26+ glassEffect，低系统回退青绿渐变），
/// 数据打开即向宿主现读、前台轮询跟上，见 SigningChannel。
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var appsFile: SignedAppsFile?
    @State private var loading = true
    @State private var reloading = false
    @State private var failureMessage: String?
    /// 宿主这次有没有真回话；没回话时数据来自快照，界面明说。
    @State private var hostResponded = true
    /// 天数现算与相对时间的时钟：每轮轮询推进。
    @State private var nowTick = Date()
    /// 已签名应用列表的页（3 个一页，与桌面横版小组件同款）。
    @State private var page = 0

    @State private var refreshing = false
    @State private var addingWide: Bool?
    @State private var statusMessage: String?
    @State private var statusIsError = false

    /// 只有最新一轮读取的结果能落到界面，旧的慢结果不覆盖新的。
    @State private var loadGeneration = 0
    @State private var lastLoadAt = Date.distantPast
    @State private var lastSnapshotStamp: String?

    private var busy: Bool { refreshing || addingWide != nil }

    /// 卡面：iOS 26+ 系统液态玻璃，低系统回退 SideStore 青绿渐变。
    private var cardGlass: WidgetGlass { WidgetGlass(cornerRadius: 24) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if loading {
                        loadingCard
                    } else if let failureMessage {
                        failureCard(message: failureMessage)
                    } else if let appsFile {
                        appsCard(file: appsFile)
                        refreshButton
                        addWidgetSection(file: appsFile)
                        footer
                    }
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(statusIsError ? .red : .green)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemBackground))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        load(force: true)
                    } label: {
                        if reloading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(loading || busy)
                }
            }
            .refreshable { await reload() }
            .task { load(force: true) }
            .onAppear { load(force: false) }
            .onChange(of: scenePhase) { phase in
                // 切回前台就是重新打开：向宿主现读，不停在上次的数据上。
                if phase == .active {
                    load(force: true)
                }
            }
            .task(id: scenePhase) {
                await pollWhileActive()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("签名小组件")
                .font(.largeTitle.weight(.bold))
            Text("打开即实时刷新 · 与桌面小组件同款")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("点按小组件打开 SideStore")
            Text("数据与 SideStore 实时一致")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
    }

    // MARK: - 实时轮询

    /// 在前台时每 2 秒看一眼快照指纹：宿主自己重写了 apps.json
    /// （续签完成、回前台重读 SideStore 库）就立刻跟上；
    /// 每 30 秒再向宿主发一次现读请求，数据不过夜。
    @MainActor
    private func pollWhileActive() async {
        guard scenePhase == .active else { return }
        var ticks = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, scenePhase == .active else { return }
            ticks += 1
            nowTick = Date()
            if let stamp = SigningChannel.snapshotStamp(), stamp != lastSnapshotStamp {
                lastSnapshotStamp = stamp
                if let snapshot = await SigningChannel.readSnapshot() {
                    appsFile = snapshot
                    failureMessage = nil
                    loading = false
                }
            }
            if ticks % 15 == 0 {
                load(force: false)
            }
        }
    }

    // MARK: - 已签名应用卡

    private var loadingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.white)
            Text("正在读取签名状态…")
                .foregroundStyle(.white.opacity(0.8))
            Spacer()
        }
        .padding(16)
        .modifier(cardGlass)
    }

    private func failureCard(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title)
                .foregroundStyle(.white)
            Text(message)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button("重新读取") { load(force: true) }
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .modifier(cardGlass)
    }

    private func appsCard(file: SignedAppsFile) -> some View {
        let pageCount = max((file.apps.count + 2) / 3, 1)
        let currentPage = min(page, pageCount - 1)
        let shown = Array(file.apps.dropFirst(currentPage * 3).prefix(3))
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("已签名应用")
                    .font(.headline)
                Spacer()
                if reloading {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.7)
                        .frame(width: 16, height: 16)
                }
                Text(updateText(file.updatedAt))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)

            if !hostResponded {
                Text("宿主未响应 · 显示最近数据")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }

            if file.apps.isEmpty {
                VStack(spacing: 8) {
                    Text("暂无签名应用")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("在 SideStore 里安装应用后，这里会显示剩余天数。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                    Text(SigningChannel.lastDiagnostics)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
            } else {
                HStack(alignment: .center) {
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, app in
                            if index > 0 {
                                Divider()
                                    .overlay(Color.white.opacity(0.15))
                                    .padding(.leading, 72)
                            }
                            appRow(app)
                        }
                    }
                    if pageCount > 1 {
                        VStack {
                            pageArrow("arrow.up", enabled: currentPage > 0) {
                                page = max(currentPage - 1, 0)
                            }
                            Spacer()
                            pageArrow("arrow.down", enabled: currentPage < pageCount - 1) {
                                page = min(currentPage + 1, pageCount - 1)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.trailing, pageCount > 1 ? 6 : 16)
            }
            Color.clear.frame(height: 8)
        }
        .foregroundStyle(.white)
        .modifier(cardGlass)
    }

    private func pageArrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .resizable()
                .frame(width: 16, height: 16)
                .opacity(0.3)
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityHidden(true)
    }

    private func appRow(_ app: SignedApp) -> some View {
        HStack(spacing: 12) {
            AppIconView(app: app, size: 56)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name.isEmpty ? app.bundleId : app.name)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(daysText(app))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer()
            CountdownView(app: app, now: nowTick, strokeWidth: 3.0)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func daysText(_ app: SignedApp) -> String {
        app.isExpired(now: nowTick) ? "已到期" : "还剩 \(app.liveDaysRemaining(now: nowTick)) 天"
    }

    private func updateText(_ epoch: Double) -> String {
        guard epoch > 0 else { return "" }
        let age = nowTick.timeIntervalSince1970 - epoch
        if age < 10 { return "刚刚更新" }
        if age < 60 { return "\(Int(age)) 秒前更新" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "更新于 \(formatter.string(from: Date(timeIntervalSince1970: epoch)))"
    }

    // MARK: - 续签按钮

    private var refreshButton: some View {
        Button {
            refreshAll()
        } label: {
            HStack(spacing: 8) {
                if refreshing {
                    ProgressView()
                        .tint(.white)
                }
                Text(refreshing ? "续签中…" : "续签全部")
                    .font(.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .modifier(WidgetGlass(isCapsule: true, isInteractive: true))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy && !refreshing ? 0.5 : 1)
    }

    // MARK: - 添加到桌面（真预览卡）

    private func addWidgetSection(file: SignedAppsFile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("添加到桌面")
                .font(.headline)
            HStack(alignment: .top, spacing: 12) {
                addCard(wide: false, file: file)
                addCard(wide: true, file: file)
            }
        }
    }

    private func addCard(wide: Bool, file: SignedAppsFile) -> some View {
        let isAdding = addingWide == wide
        return VStack(spacing: 8) {
            Button {
                addWidget(wide: wide)
            } label: {
                ZStack {
                    if wide {
                        widePreview(file: file)
                    } else {
                        smallPreview(file: file)
                    }
                    if isAdding {
                        Color.black.opacity(0.25)
                        ProgressView()
                            .tint(.white)
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .modifier(WidgetGlass(cornerRadius: 20, isInteractive: true))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .opacity(busy && !isAdding ? 0.5 : 1)

            VStack(spacing: 2) {
                Text(wide ? "4×2" : "2×2")
                    .font(.headline)
                Text(isAdding ? "添加中…" : (wide ? "横版小组件" : "方形小组件"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 2×2 预览：AppDetail 面——最临近到期应用的图标、名字、到期行与倒计时。
    private func smallPreview(file: SignedAppsFile) -> some View {
        Group {
            if let app = file.apps.first {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top) {
                        AppIconView(app: app, size: 52)
                        Spacer()
                        badgeIcon(file: file)
                    }
                    Text((app.name.isEmpty ? app.bundleId : app.name).uppercased())
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Spacer(minLength: 0)
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.isExpired(now: nowTick) ? "" : "还剩")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.45))
                            Text(app.isExpired(now: nowTick) ? "已到期" : "\(app.liveDaysRemaining(now: nowTick)) 天")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                        Spacer()
                        CountdownView(app: app, now: nowTick, strokeWidth: 3.0)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                Text("暂无签名应用")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
    }

    /// 4×2 预览：ActiveApps 面——图标、名字、天数、倒计时，右侧分页箭头。
    private func widePreview(file: SignedAppsFile) -> some View {
        Group {
            if file.apps.isEmpty {
                Text("暂无签名应用")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .center) {
                    VStack(spacing: 10) {
                        ForEach(Array(file.apps.prefix(2))) { app in
                            HStack(spacing: 8) {
                                AppIconView(app: app, size: 30)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(app.name.isEmpty ? app.bundleId : app.name)
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .lineLimit(1)
                                    Text(daysText(app))
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .lineLimit(1)
                                }
                                Spacer()
                                CountdownView(app: app, now: nowTick, strokeWidth: 2.0)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                        }
                    }
                    VStack {
                        Image(systemName: "arrow.up")
                            .resizable().frame(width: 12, height: 12).opacity(0.3)
                        Spacer()
                        Image(systemName: "arrow.down")
                            .resizable().frame(width: 12, height: 12).opacity(0.3)
                    }
                    .padding(.vertical, 2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
    }

    /// 2×2 预览右上角的小徽标：有 zContainer 的图标就用它，没有用系统符号。
    @ViewBuilder
    private func badgeIcon(file: SignedAppsFile) -> some View {
        if let host = file.apps.first(where: { $0.bundleId == "app.reiko.zcontainer" }) {
            AppIconView(app: host, size: 26)
        } else {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.85))
        }
    }

    // MARK: - 动作

    /// 向宿主现读一遍。force=false 时 2 秒内的重复触发合并，
    /// 打开、切回前台、轮询共用这一条路，手动刷新走 force。
    private func load(force: Bool) {
        if !force, Date().timeIntervalSince(lastLoadAt) < 2 { return }
        lastLoadAt = Date()
        Task { await reload() }
    }

    @MainActor
    private func reload() async {
        loadGeneration += 1
        let generation = loadGeneration
        reloading = true
        let result = await SigningChannel.listSignedApps()
        guard generation == loadGeneration else { return }
        reloading = false
        loading = false
        lastSnapshotStamp = SigningChannel.snapshotStamp()
        switch result {
        case .success(let list):
            appsFile = list.file
            hostResponded = list.hostResponded
            failureMessage = nil
        case .failure(let error):
            if appsFile == nil {
                failureMessage = error.displayMessage
            } else {
                statusMessage = error.displayMessage
                statusIsError = true
            }
        }
    }

    @MainActor
    private func refreshAll() {
        refreshing = true
        statusMessage = nil
        Task {
            let result = await SigningChannel.refreshAll()
            refreshing = false
            switch result {
            case .success(let list):
                appsFile = list.file
                hostResponded = list.hostResponded
                failureMessage = nil
                statusMessage = "续签完成"
                statusIsError = false
                // 宿主续签后还会重写快照，稍等再现读一遍对齐。
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                load(force: true)
            case .failure(let error):
                statusMessage = error.displayMessage
                statusIsError = true
            }
        }
    }

    @MainActor
    private func addWidget(wide: Bool) {
        addingWide = wide
        statusMessage = nil
        Task {
            let result = await SigningChannel.addWidget(wide: wide)
            addingWide = nil
            switch result {
            case .success(let message):
                statusMessage = message
                statusIsError = false
            case .failure(let error):
                statusMessage = error.displayMessage
                statusIsError = true
            }
        }
    }
}

/// 系统液态玻璃面（1.0.6）：iOS 26+ 用 SwiftUI glassEffect——
/// 青绿 tint 保白字可读，按钮面 interactive 带按压形变；
/// iOS 16–25 回退 SideStore 小组件的青绿渐变（AltWidget altGradient，
/// display P3），与 1.0.5 的样子一致。布局与内容不随材质变。
private struct WidgetGlass: ViewModifier {
    var cornerRadius: CGFloat = 24
    var isCapsule = false
    var isInteractive = false

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if isCapsule {
                content.glassEffect(glass, in: Capsule(style: .continuous))
            } else {
                content.glassEffect(glass, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else if isCapsule {
            content.background(gradient, in: Capsule(style: .continuous))
        } else {
            content.background(gradient, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        let tinted = Glass.regular.tint(
            Color(.displayP3, red: 0.0 / 255.0, green: 128.0 / 255.0, blue: 132.0 / 255.0))
        return isInteractive ? tinted.interactive() : tinted
    }

    private var gradient: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(.displayP3, red: 0.0 / 255.0, green: 128.0 / 255.0, blue: 132.0 / 255.0),
                   Color(.displayP3, red: 2.0 / 255.0, green: 82.0 / 255.0, blue: 103.0 / 255.0)]
                : [Color(.displayP3, red: 123.0 / 255.0, green: 200.0 / 255.0, blue: 176.0 / 255.0),
                   Color(.displayP3, red: 0.0 / 255.0, green: 128.0 / 255.0, blue: 132.0 / 255.0)],
            startPoint: .top,
            endPoint: .bottom)
    }
}

/// SideStore 的 Countdown（AltWidget Components/Countdown.swift，
/// Riley Testut）：剩余天数环着签名跨度还剩的份额——
/// 两位数变胶囊，轨道 0.3 不透明。与桌面小组件同一套。
private struct CountdownView: View {
    let app: SignedApp
    let now: Date
    var strokeWidth: Double = 3.0

    @Environment(\.font) private var font

    private var numberOfDays: Int {
        max(app.liveDaysRemaining(now: now), 0)
    }

    @ViewBuilder
    private func overlay(progress: CGFloat) -> some View {
        let strokeStyle = StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
        if numberOfDays > 9 {
            Capsule(style: .continuous)
                .trim(from: 0.0, to: progress)
                .stroke(style: strokeStyle)
        } else {
            Circle()
                .trim(from: 0.0, to: progress)
                .rotation(Angle(degrees: -90), anchor: .center)
                .stroke(style: strokeStyle)
        }
    }

    var body: some View {
        Text("\(numberOfDays)")
            .font((font ?? .title).monospacedDigit())
            .bold()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .overlay(
                ZStack {
                    overlay(progress: 1.0)
                        .opacity(0.3)
                    overlay(progress: CGFloat(app.ringFraction(now: now)))
                }
            )
    }
}

/// 应用的真实图标：优先宿主写进快照目录的 PNG（SigningWidget/icons/），
/// 其次快照里的 iconURL（按 URL 重新取，不吃旧缓存），都没有才用通用图标。
private struct AppIconView: View {
    let app: SignedApp
    let size: CGFloat
    @State private var fileImage: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size / 5.0, style: .continuous)
        return Group {
            if let fileImage {
                Image(uiImage: fileImage).resizable().scaledToFill()
            } else if let urlString = app.iconURL, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        genericIcon
                    }
                }
                .id(urlString)
            } else {
                genericIcon
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .task(id: iconTaskKey) {
            fileImage = nil
            guard let url = SigningChannel.iconFileURL(for: app),
                  let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else { return }
            fileImage = image
        }
    }

    /// 图标文件路径 + 图标链接：宿主换了图标就重读。
    private var iconTaskKey: String {
        "\(app.id)|\(app.iconFile ?? "")|\(app.iconURL ?? "")"
    }

    private var genericIcon: some View {
        ZStack {
            Color.white.opacity(0.18)
            Image(systemName: "app.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}
