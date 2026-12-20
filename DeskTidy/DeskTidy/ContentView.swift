import SwiftUI

struct ContentView: View {
    // 默认组合：经典（iOS 靠前、安卓靠后）+ 按名称排序。每次打开都是默认组合，点整理直接可用。
    @State private var groupingRaw = GroupingMode.classic.rawValue
    @State private var sortRaw = SortMode.name.rawValue
    @State private var androidOnly = false

    @State private var snapshot: HostSnapshot?
    @State private var loading = true
    @State private var busy = false
    @State private var status = "正在读取桌面…"
    @State private var done = false

    private var grouping: GroupingMode { GroupingMode(rawValue: groupingRaw) ?? .classic }
    private var sort: SortMode { SortMode(rawValue: sortRaw) ?? .name }

    var body: some View {
        NavigationStack {
            Form {
                Section("桌面概况") {
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在读取桌面…")
                                .foregroundStyle(.secondary)
                        }
                    } else if let snapshot {
                        let ios = snapshot.apps.filter { !$0.isAndroid }.count
                        let android = snapshot.apps.filter { $0.isAndroid }.count
                        Text("iOS \(ios) 个 · 安卓 \(android) 个 · 文件夹 \(snapshot.layout.folders.count) 个")
                        if let version = snapshot.hostVersion {
                            Text("ZC \(version)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(status)
                            .foregroundStyle(.secondary)
                    }
                    Button("重新读取") { load() }
                        .disabled(loading || busy)
                }

                Section("分组方式") {
                    ForEach(GroupingMode.allCases, id: \.self) { mode in
                        optionRow(title: mode.title, subtitle: mode.subtitle,
                                  selected: grouping == mode) {
                            groupingRaw = mode.rawValue
                        }
                    }
                }

                Section("排序方式") {
                    ForEach(SortMode.allCases, id: \.self) { mode in
                        optionRow(title: mode.title, subtitle: mode.subtitle,
                                  selected: sort == mode) {
                            sortRaw = mode.rawValue
                        }
                    }
                }

                Section {
                    Toggle("只排安卓（不动 iOS）", isOn: $androidOnly)
                }

                Section {
                    Button {
                        organize()
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text(busy ? "整理中…" : "开始整理")
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(busy || loading || snapshot == nil)
                    if !loading {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(done ? .green : .secondary)
                    }
                } footer: {
                    Text("Dock 不动，已在文件夹里的应用不动。整理逻辑在 DeskTidy 内计算，ZC 只负责应用新布局。")
                }
            }
            .navigationTitle("桌面整理")
            .task { load() }
        }
    }

    private func optionRow(title: String, subtitle: String, selected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? .blue : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }

    private func load() {
        loading = true
        done = false
        Task {
            let result = await OrganizeChannel.listApps()
            await MainActor.run {
                loading = false
                switch result {
                case .success(let snap):
                    snapshot = snap
                    status = "选好分组和排序，点「开始整理」"
                case .failure(let error):
                    snapshot = nil
                    status = error.displayMessage
                }
            }
        }
    }

    private func organize() {
        busy = true
        done = false
        status = "正在读取桌面…"
        let options = OrganizeOptions(grouping: grouping, sort: sort, androidOnly: androidOnly)
        Task {
            // 整理前重新读一份最新清单与布局，再本地算、发给宿主。
            let listed = await OrganizeChannel.listApps()
            switch listed {
            case .failure(let error):
                await finish(ok: false, message: error.displayMessage)
            case .success(let snap):
                switch Organizer.computeLayout(apps: snap.apps, layout: snap.layout, options: options) {
                case .failure(let error):
                    await finish(ok: false, message: error.message)
                case .success(let computed):
                    let applied = await OrganizeChannel.applyLayout(pages: computed.pages,
                                                                    folders: computed.folders)
                    switch applied {
                    case .failure(let error):
                        await finish(ok: false, message: error.displayMessage)
                    case .success(let message):
                        await finish(ok: true, message: message)
                        await refreshSnapshot()
                    }
                }
            }
        }
    }

    @MainActor
    private func finish(ok: Bool, message: String) {
        busy = false
        done = ok
        status = message
    }

    private func refreshSnapshot() async {
        if case .success(let snap) = await OrganizeChannel.listApps() {
            await MainActor.run { snapshot = snap }
        }
    }
}
