import SwiftUI

struct ContentView: View {
    @State private var appsFile: SignedAppsFile?
    @State private var loading = true
    @State private var failureMessage: String?

    @State private var refreshing = false
    @State private var addingWide: Bool?
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var busy: Bool { refreshing || addingWide != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if loading {
                        loadingCard
                    } else if let failureMessage {
                        failureCard(message: failureMessage)
                    } else if let appsFile {
                        appsCard(file: appsFile)
                        refreshButton
                        addWidgetSection
                    }
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(statusIsError ? .red : .green)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("签名小组件")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        load()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading || busy)
                }
            }
            .refreshable { await reload() }
            .task { load() }
        }
    }

    // MARK: - 卡片

    private var loadingCard: some View {
        card {
            HStack(spacing: 12) {
                ProgressView()
                Text("正在读取签名状态…")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
        }
    }

    private func failureCard(message: String) -> some View {
        card {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text(message)
                    .multilineTextAlignment(.center)
                Button("重新读取") { load() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(20)
        }
    }

    private func appsCard(file: SignedAppsFile) -> some View {
        card {
            VStack(spacing: 0) {
                HStack {
                    Text("已签名应用")
                        .font(.headline)
                    Spacer()
                    if file.updatedAt > 0 {
                        Text("更新于 \(timeText(file.updatedAt))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

                if file.apps.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("暂无签名应用")
                            .font(.headline)
                        Text("在 SideStore 里安装应用后，这里会显示剩余天数。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                } else {
                    // 最多显示 3 个（最临近到期的在前），有几个应用就几行，不留空行。
                    let shown = Array(file.apps.prefix(3))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, app in
                        if index > 0 {
                            Divider().padding(.leading, 72)
                        }
                        appRow(app)
                    }
                    if file.apps.count > 3 {
                        Text("仅显示最临近到期的 3 个")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    }
                }
                Color.clear.frame(height: 8)
            }
        }
    }

    private func appRow(_ app: SignedApp) -> some View {
        HStack(spacing: 12) {
            appIcon(app)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name.isEmpty ? app.bundleId : app.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(daysText(app.daysRemaining))
                    .font(.footnote)
                    .foregroundStyle(daysColor(app.daysRemaining))
            }
            Spacer()
            daysRing(app.daysRemaining)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func appIcon(_ app: SignedApp) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Group {
            if let urlString = app.iconURL, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        genericIcon
                    }
                }
            } else {
                genericIcon
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(shape)
        .overlay(shape.stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private var genericIcon: some View {
        ZStack {
            Color(.tertiarySystemFill)
            Image(systemName: "app.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private func daysRing(_ days: Int) -> some View {
        let color = daysColor(days)
        let fraction = min(max(Double(days), 0), 7) / 7
        return ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: 5)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.4), value: days)
            Text("\(max(days, 0))")
                .font(.callout.weight(.semibold))
                .foregroundStyle(color)
        }
        .frame(width: 42, height: 42)
    }

    // MARK: - 续签按钮（玻璃胶囊）

    private var refreshButton: some View {
        Button {
            refreshAll()
        } label: {
            HStack(spacing: 8) {
                if refreshing {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise.circle.fill")
                }
                Text(refreshing ? "续签中…" : "续签全部")
                    .font(.headline)
            }
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .overlay(Capsule().stroke(Color.primary.opacity(0.10), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
            )
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy && !refreshing ? 0.5 : 1)
    }

    // MARK: - 添加到桌面

    private var addWidgetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("添加到桌面")
                .font(.headline)
                .padding(.leading, 4)
            HStack(spacing: 12) {
                addButton(wide: false, title: "2×2", subtitle: "方形小组件")
                addButton(wide: true, title: "4×2", subtitle: "横版小组件")
            }
        }
    }

    private func addButton(wide: Bool, title: String, subtitle: String) -> some View {
        let isAdding = addingWide == wide
        return Button {
            addWidget(wide: wide)
        } label: {
            VStack(spacing: 8) {
                if isAdding {
                    ProgressView()
                        .frame(height: 30)
                } else {
                    gridPreview(wide: wide)
                        .frame(height: 30)
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(isAdding ? "添加中…" : subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy && !isAdding ? 0.5 : 1)
    }

    /// 迷你网格预览：2×2 四方块 / 4×2 八方块，和应用图标同一套方块语言。
    private func gridPreview(wide: Bool) -> some View {
        let columns = wide ? 4 : 2
        let cell: CGFloat = 13
        return VStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: 3) {
                    ForEach(0..<columns, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: cell, height: cell)
                    }
                }
            }
        }
    }

    // MARK: - 通用

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }

    private func daysText(_ days: Int) -> String {
        days <= 0 ? "已到期" : "剩 \(days) 天"
    }

    private func daysColor(_ days: Int) -> Color {
        if days >= 4 { return .green }
        if days >= 2 { return .orange }
        return .red
    }

    private func timeText(_ epoch: Double) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: epoch))
    }

    // MARK: - 动作

    private func load() {
        loading = true
        Task { await reload() }
    }

    private func reload() async {
        let result = await SigningChannel.listSignedApps()
        await MainActor.run {
            loading = false
            switch result {
            case .success(let file):
                appsFile = file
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
    }

    private func refreshAll() {
        refreshing = true
        statusMessage = nil
        Task {
            let result = await SigningChannel.refreshAll()
            await MainActor.run {
                refreshing = false
                switch result {
                case .success(let file):
                    appsFile = file
                    failureMessage = nil
                    statusMessage = "续签完成"
                    statusIsError = false
                case .failure(let error):
                    statusMessage = error.displayMessage
                    statusIsError = true
                }
            }
        }
    }

    private func addWidget(wide: Bool) {
        addingWide = wide
        statusMessage = nil
        Task {
            let result = await SigningChannel.addWidget(wide: wide)
            await MainActor.run {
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
}
