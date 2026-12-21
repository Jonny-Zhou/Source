import SwiftUI

// MARK: - 模块覆盖层（内容 + 拖动/拉伸）

struct ModuleOverlay: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) var scheme
    let module: GlassModule
    let screenSize: CGSize
    let onEdit: () -> Void

    /// 拖动/拉伸中的实时矩形（本地状态 + 渲染器直读盒，不经 @Published）
    @State private var liveRect: CGRect? = nil
    @State private var dragStartRect: CGRect? = nil
    @State private var resizeStartRect: CGRect? = nil

    private var selected: Bool { state.selectedID == module.id }
    private var live: GlassModule { state.module(with: module.id) ?? module }
    private var rect: CGRect { liveRect ?? live.rect }

    var body: some View {
        let m = live
        let r = rect
        let radius = state.effectiveRadius(m)
        ZStack(alignment: .topLeading) {
            content(m, width: r.width)
                .frame(width: r.width, height: r.height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .contentShape(Rectangle())
                .gesture(moveGesture)
                .onTapGesture { state.selectedID = m.id }

            if selected {
                // 选中框与玻璃框同矩形同圆角，严格重合
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .frame(width: r.width, height: r.height)
                    .allowsHitTesting(false)

                HStack(spacing: 8) {
                    handleButton(icon: "pencil") { onEdit() }
                    handleButton(icon: "trash") { state.deleteModule(m.id) }
                }
                .offset(x: 8, y: -34)

                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 26, height: 26)
                    .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(.white))
                    .position(x: r.width, y: r.height)
                    .gesture(resizeGesture)
            }
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        // 位置走 offset 变换（不触发布局重算），与玻璃着色器矩形同帧对齐
        .offset(x: r.minX, y: r.minY)
    }

    private func handleButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func content(_ m: GlassModule, width: CGFloat) -> some View {
        let icons = m.items.filter { $0.kind == .icon }
        let texts = m.items.filter { $0.kind == .text }
        // 固定列数（按宽度算），拉伸时不自适应重排，避免布局反馈抖动
        let cols = max(1, Int((width - 28 + 10) / 56))
        VStack(alignment: .leading, spacing: 10) {
            if !icons.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(46), spacing: 10), count: cols),
                          alignment: .leading, spacing: 10) {
                    ForEach(icons) { item in
                        if let name = item.iconName {
                            Image(name)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                }
            }
            ForEach(texts) { item in
                Text(item.text ?? "")
                    .font(.system(size: item.fontSize, weight: .semibold))
                    .foregroundColor(state.textColor(for: m, item: item, scheme: scheme))
                    .shadow(color: state.haloColor(for: m, item: item, scheme: scheme),
                            radius: 3 + state.params.halo * 4, x: 0, y: 0)
                    .shadow(color: state.haloColor(for: m, item: item, scheme: scheme),
                            radius: 1.5, x: 0, y: 0)
            }
            if m.items.isEmpty {
                Text("点铅笔添加内容")
                    .font(.system(size: 13))
                    .foregroundColor(state.textColor(for: m, item: ModuleItem(kind: .text), scheme: scheme).opacity(0.7))
            }
        }
        .padding(14)
    }

    // 全局坐标系手势：位移不随视图自身移动漂移，无布局反馈环
    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { v in
                if dragStartRect == nil {
                    dragStartRect = live.rect
                    state.selectedID = module.id
                }
                guard let s = dragStartRect else { return }
                var r = s
                r.origin.x = min(max(0, s.minX + v.translation.width), screenSize.width - 40)
                r.origin.y = min(max(0, s.minY + v.translation.height), screenSize.height - 40)
                liveRect = r
                state.setLiveRect(r, for: module.id)
            }
            .onEnded { _ in
                commitLiveRect()
                dragStartRect = nil
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                if resizeStartRect == nil { resizeStartRect = live.rect }
                guard let s = resizeStartRect else { return }
                var r = s
                r.size.width = min(max(90, s.width + v.translation.width), screenSize.width - s.minX)
                r.size.height = min(max(70, s.height + v.translation.height), screenSize.height - s.minY)
                liveRect = r
                state.setLiveRect(r, for: module.id)
            }
            .onEnded { _ in
                commitLiveRect()
                resizeStartRect = nil
            }
    }

    /// 松手提交：一次发布 + 写盘；实时矩形盒由渲染器同步时清理，无跳帧
    private func commitLiveRect() {
        guard let r = liveRect else { return }
        var m = live
        m.x = r.minX; m.y = r.minY; m.w = r.width; m.h = r.height
        state.updateModule(m)
        liveRect = nil
    }
}

// MARK: - 模块编辑器

struct ModuleEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let moduleID: UUID

    @State private var newText: String = ""
    @State private var newTextSize: Double = 17
    @State private var newTextColor: Color = .white
    @State private var newTextAuto: Bool = true

    private var module: GlassModule? { state.module(with: moduleID) }

    var body: some View {
        NavigationStack {
            Form {
                if let m = module {
                    Section("圆角") {
                        HStack {
                            Text("圆角半径")
                            Slider(value: Binding(
                                get: { m.cornerRadius },
                                set: { var mm = m; mm.cornerRadius = $0; state.updateModule(mm) }
                            ), in: 0...60)
                            Text("\(Int(m.cornerRadius))")
                                .monospacedDigit().frame(width: 32)
                        }
                    }

                    Section("添加图标") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 12)], spacing: 12) {
                            ForEach(presetIcons, id: \.asset) { p in
                                Button {
                                    var mm = m
                                    mm.items.append(ModuleItem(kind: .icon, iconName: p.asset))
                                    state.updateModule(mm)
                                } label: {
                                    VStack(spacing: 4) {
                                        Image(p.asset)
                                            .resizable().scaledToFill()
                                            .frame(width: 46, height: 46)
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        Text(p.name).font(.system(size: 11)).foregroundColor(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section("添加文字") {
                        TextField("输入文字", text: $newText)
                        HStack {
                            Text("字号")
                            Slider(value: $newTextSize, in: 10...40)
                            Text("\(Int(newTextSize))").monospacedDigit().frame(width: 32)
                        }
                        Toggle("颜色自动（跟随壁纸亮度）", isOn: $newTextAuto)
                        if !newTextAuto {
                            ColorPicker("文字颜色", selection: $newTextColor)
                        }
                        Button("添加这段文字") {
                            guard !newText.isEmpty else { return }
                            var mm = m
                            mm.items.append(ModuleItem(
                                kind: .text, text: newText, fontSize: newTextSize,
                                colorMode: newTextAuto ? .auto : .custom,
                                colorHex: newTextAuto ? nil : newTextColor.hexString))
                            state.updateModule(mm)
                            newText = ""
                        }
                        .disabled(newText.isEmpty)
                    }

                    if !m.items.isEmpty {
                        Section("已有内容（左滑删除）") {
                            ForEach(m.items) { item in
                                HStack {
                                    if item.kind == .icon, let name = item.iconName {
                                        Image(name).resizable().scaledToFill()
                                            .frame(width: 30, height: 30)
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        Text(presetIcons.first { $0.asset == name }?.name ?? name)
                                    } else {
                                        Text(item.text ?? "").lineLimit(1)
                                        Spacer()
                                        Text("\(Int(item.fontSize))pt").foregroundColor(.secondary)
                                    }
                                }
                            }
                            .onDelete { idx in
                                var mm = m
                                mm.items.remove(atOffsets: idx)
                                state.updateModule(mm)
                            }
                        }
                    }

                    Section {
                        Button("删除这个模块", role: .destructive) {
                            state.deleteModule(m.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("编辑模块")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
