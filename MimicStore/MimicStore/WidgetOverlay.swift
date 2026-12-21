import SwiftUI

// MARK: - 小组件覆盖层（内容 + 编辑手势，0.3.38）
//
// 非编辑模式：只展示内容，不拦截手势（桌面拖拽/翻页照常）。
// 编辑模式：点选模块出选中框与工具（编辑/复制/删除）、
// 拖动移动（吸附网格线与其它模块，显示辅助线）、角部
// 自由缩放（高级）、长按图标/文字自由摆放。

struct WidgetModuleOverlay: View {
    @ObservedObject var store: WidgetStore
    @Environment(\.colorScheme) var scheme
    let module: WidgetModule
    let layout: HomeLayout
    let editing: Bool
    let onEdit: () -> Void

    /// 拖动/拉伸中的实时矩形（本地状态 + 渲染器直读盒，不经 @Published）
    @State private var liveRect: CGRect? = nil
    @State private var dragStartRect: CGRect? = nil
    @State private var resizeStartRect: CGRect? = nil
    /// 自由摆放拖动中：长按进入自由拖动的条目与其实时中心（松手提交）
    @State private var freeDragID: UUID? = nil
    @State private var freeDragStart: CGPoint? = nil
    @State private var liveFreeCenter: CGPoint? = nil
    /// 排列中条目的实测中心（模块内坐标），长按转自由摆放时无跳变起点
    @State private var flowCenters: [UUID: CGPoint] = [:]

    private var selected: Bool { editing && store.selectedID == module.id }
    private var live: WidgetModule { store.module(with: module.id) ?? module }
    private var rect: CGRect { liveRect ?? live.rect }

    var body: some View {
        let m = live
        let r = rect
        let radius = store.effectiveRadius(m)
        ZStack(alignment: .topLeading) {
            content(m, width: r.width)
                .frame(width: r.width, height: r.height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .contentShape(Rectangle())
                .gesture(moveGesture, including: editing ? .all : .none)
                .onTapGesture { if editing { store.selectModule(m.id) } }

            if selected {
                // 选中框与玻璃框同矩形同圆角，严格重合
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .frame(width: r.width, height: r.height)
                    .allowsHitTesting(false)

                HStack(spacing: 8) {
                    handleButton(icon: "pencil") { onEdit() }
                    handleButton(icon: "plus.square.on.square") {
                        store.duplicateModule(m.id, screenSize: layout.size)
                    }
                    handleButton(icon: "trash") { store.deleteModule(m.id) }
                }
                .offset(x: 8, y: -34)

                // 参数标签：当前预设 + 关键参数（对比调参时一眼分辨）
                let ep = store.effectiveParams(for: m)
                Text("模块\(store.moduleIndex(m.id) ?? 0) · \(ep.presetName) · \(ep.keySummary)")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                    .offset(x: 8, y: r.height + 6)
                    .allowsHitTesting(false)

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
        // 位置走 position 定位（父层是居中 ZStack，offset 会叠加
        // 居中偏移使内容框与玻璃矩形错位，0.3.44 修）：框中心
        // 直接对齐玻璃矩形中心，框与玻璃严格重合。
        .position(x: r.midX, y: r.midY)
        .allowsHitTesting(editing)
    }

    private func handleButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func content(_ m: WidgetModule, width: CGFloat) -> some View {
        // 自由摆放条目脱离排列（自由优先），其余按九宫格对齐 + 图标网格
        let flowItems = m.items.filter { !$0.isFreePlaced }
        let freeItems = m.items.filter { $0.isFreePlaced }
        let flowIcons = flowItems.filter { $0.kind == .icon }
        let flowTexts = flowItems.filter { $0.kind == .text }
        let iconSize = m.effectiveIconSize
        let halo = store.effectiveParams(for: m).halo
        // 固定列数（按宽度与图标尺寸算），拉伸/调尺寸时按新列数重排
        let cols = max(1, Int((width - 28 + 10) / (iconSize + 10)))
        let hAlign: HorizontalAlignment = m.hAlign == .center ? .center : (m.hAlign == .trailing ? .trailing : .leading)
        ZStack(alignment: .topLeading) {
            VStack(alignment: hAlign, spacing: 10) {
                if !flowIcons.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(iconSize), spacing: 10), count: cols),
                              alignment: hAlign, spacing: 10) {
                        ForEach(flowIcons) { item in
                            itemView(item, in: m, iconSize: iconSize, halo: halo)
                        }
                    }
                }
                ForEach(flowTexts) { item in
                    itemView(item, in: m, iconSize: iconSize, halo: halo)
                }
                if m.items.isEmpty && editing {
                    Text("点铅笔添加内容")
                        .font(.system(size: 13))
                        .foregroundColor(store.textColor(for: m, item: WidgetItem(kind: .text), scheme: scheme).opacity(0.7))
                }
            }
            .padding(14)
            .frame(width: rect.width, height: rect.height, alignment: m.contentAlignment)

            // 自由摆放层：长按拖动定位，位置保存
            ForEach(freeItems) { item in
                itemView(item, in: m, iconSize: iconSize, halo: halo)
                    .position(freeCenter(of: item))
            }
        }
        // 模块内坐标系：条目实测中心在此系内取，与自由摆放的
        // position 同系（旧版用 .global 帧减页面矩形原点，
        // 分页偏移/居中偏移下中心算错，长按转自由会跳变）
        .coordinateSpace(name: "WidgetModuleContent")
    }

    /// 条目视图（图标/文字），编辑模式长按进入自由拖动
    @ViewBuilder
    private func itemView(_ item: WidgetItem, in m: WidgetModule, iconSize: Double, halo: Double) -> some View {
        let dragging = freeDragID == item.id
        Group {
            if item.kind == .icon, let appID = item.appID, let app = TestAppCatalog.app(appID) {
                TestAppIcon(app: app, size: iconSize, shadow: false, live: false)
            } else {
                Text(item.text ?? "")
                    .font(.system(size: item.fontSize, weight: .semibold))
                    .foregroundColor(store.textColor(for: m, item: item, scheme: scheme))
                    .shadow(color: store.haloColor(for: m, item: item, scheme: scheme),
                            radius: 3 + halo * 4, x: 0, y: 0)
                    .shadow(color: store.haloColor(for: m, item: item, scheme: scheme),
                            radius: 1.5, x: 0, y: 0)
            }
        }
        .scaleEffect(dragging ? 1.1 : 1)
        .shadow(color: .black.opacity(dragging ? 0.25 : 0), radius: dragging ? 8 : 0)
        // 排列中条目转自由拖动时跟手偏移（已自由的靠 position 跟随，不叠加）
        .offset(x: dragging && item.freeCenter == nil ? (liveFreeCenter?.x ?? 0) - (freeDragStart?.x ?? 0) : 0,
                y: dragging && item.freeCenter == nil ? (liveFreeCenter?.y ?? 0) - (freeDragStart?.y ?? 0) : 0)
        .background(
            GeometryReader { g in
                Color.clear
                    .onAppear {
                        let f = g.frame(in: .named("WidgetModuleContent"))
                        flowCenters[item.id] = CGPoint(x: f.midX, y: f.midY)
                    }
                    .onChange(of: g.frame(in: .named("WidgetModuleContent"))) { f in
                        flowCenters[item.id] = CGPoint(x: f.midX, y: f.midY)
                    }
            }
        )
        .onLongPressGesture(minimumDuration: 0.3) {
            guard editing else { return }
            freeDragID = item.id
            freeDragStart = freeCenter(of: item)
            liveFreeCenter = freeDragStart
            store.selectModule(m.id)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { v in
                    guard editing, freeDragID == item.id, let s = freeDragStart else { return }
                    let half = item.kind == .icon ? iconSize / 2 : 20
                    liveFreeCenter = CGPoint(
                        x: min(max(half, s.x + v.translation.width), rect.width - half),
                        y: min(max(half, s.y + v.translation.height), rect.height - half))
                }
                .onEnded { _ in
                    guard freeDragID == item.id else { return }
                    commitFreeCenter(itemID: item.id)
                    freeDragID = nil
                    freeDragStart = nil
                    liveFreeCenter = nil
                }
        )
    }

    /// 自由条目当前中心：拖动中用实时值；排列中条目用实测中心（长按转自由无跳变）
    private func freeCenter(of item: WidgetItem) -> CGPoint {
        if freeDragID == item.id, let live = liveFreeCenter { return live }
        return item.freeCenter ?? flowCenters[item.id] ?? CGPoint(x: rect.width / 2, y: rect.height / 2)
    }

    /// 松手提交自由位置（保存到模块条目）
    private func commitFreeCenter(itemID: UUID) {
        guard let c = liveFreeCenter else { return }
        var m = live
        guard let i = m.items.firstIndex(where: { $0.id == itemID }) else { return }
        m.items[i].freeCenterX = c.x
        m.items[i].freeCenterY = c.y
        store.updateModule(m)
    }

    // 全局坐标系手势：位移不随视图自身移动漂移，无布局反馈环
    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { v in
                // 条目自由拖动中：模块不动
                guard freeDragID == nil else { return }
                if dragStartRect == nil {
                    dragStartRect = live.rect
                    store.selectModule(module.id)
                }
                guard let s = dragStartRect else { return }
                var r = s
                r.origin.x = min(max(0, s.minX + v.translation.width), layout.size.width - 40)
                r.origin.y = min(max(0, s.minY + v.translation.height), layout.size.height - 40)
                // 吸附：网格线 + 其它模块边/中心 + 屏幕中心
                let snapped = WidgetSnapEngine.snap(
                    rect: r,
                    others: store.modules(onPage: live.page).filter { $0.id != module.id }.map(\.rect),
                    gridV: WidgetGrid.verticalLines(layout: layout),
                    gridH: WidgetGrid.horizontalLines(layout: layout),
                    screen: layout.size)
                r = snapped.rect
                store.setSnapGuides(vertical: snapped.vertical, horizontal: snapped.horizontal)
                liveRect = r
                store.setLiveRect(r, for: module.id)
            }
            .onEnded { _ in
                commitLiveRect()
                dragStartRect = nil
                store.clearSnapGuides()
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { v in
                if resizeStartRect == nil { resizeStartRect = live.rect }
                guard let s = resizeStartRect else { return }
                var r = s
                r.size.width = min(max(90, s.width + v.translation.width), layout.size.width - s.minX)
                r.size.height = min(max(70, s.height + v.translation.height), layout.size.height - s.minY)
                liveRect = r
                store.setLiveRect(r, for: module.id)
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
        store.updateModule(m)
        liveRect = nil
    }
}

// MARK: - 模块编辑器

struct WidgetModuleEditor: View {
    @ObservedObject var store: WidgetStore
    @Environment(\.dismiss) var dismiss
    let moduleID: UUID

    @State private var newText: String = ""
    @State private var newTextSize: Double = 17
    @State private var newTextColor: Color = .white
    @State private var newTextAuto: Bool = true
    /// 正在编辑的已有文字条目（点行展开编辑）
    @State private var editingItemID: UUID? = nil

    private var module: WidgetModule? { store.module(with: moduleID) }

    var body: some View {
        NavigationStack {
            Form {
                if let m = module {
                    Section("尺寸") {
                        HStack {
                            Text("网格档位")
                            Spacer()
                            Text(m.sizeKind.title).foregroundColor(.secondary)
                        }
                        HStack {
                            Text("圆角半径")
                            Slider(value: Binding(
                                get: { m.cornerRadius },
                                set: { var mm = m; mm.cornerRadius = $0; store.updateModule(mm) }
                            ), in: 0...60)
                            Text("\(Int(m.cornerRadius))")
                                .monospacedDigit().frame(width: 32)
                        }
                        Text("拖模块右下角可自由缩放（高级）；拖动时吸附网格线。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    Section("图标大小") {
                        HStack {
                            Text("图标边长")
                            Slider(value: Binding(
                                get: { m.effectiveIconSize },
                                set: { var mm = m; mm.iconSize = $0; store.updateModule(mm) }
                            ), in: 28...72, step: 1)
                            Text("\(Int(m.effectiveIconSize))")
                                .monospacedDigit().frame(width: 32)
                        }
                        Text("图标网格按新尺寸自动重排列数。长按模块内图标可自由拖动摆放。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    Section("内容位置") {
                        VStack(spacing: 6) {
                            ForEach(WidgetContentVAlign.allCases, id: \.self) { va in
                                HStack(spacing: 6) {
                                    ForEach(WidgetContentHAlign.allCases, id: \.self) { ha in
                                        let on = m.hAlign == ha && m.vAlign == va
                                        Button {
                                            var mm = m
                                            mm.contentHAlign = ha
                                            mm.contentVAlign = va
                                            store.updateModule(mm)
                                        } label: {
                                            ZStack(alignment: Alignment(horizontal: ha == .center ? .center : (ha == .trailing ? .trailing : .leading),
                                                                        vertical: va == .middle ? .center : (va == .bottom ? .bottom : .top))) {
                                                RoundedRectangle(cornerRadius: 6)
                                                    .fill(on ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05))
                                                Circle()
                                                    .fill(on ? Color.accentColor : Color.primary.opacity(0.35))
                                                    .frame(width: 7, height: 7)
                                                    .padding(4)
                                            }
                                            .frame(width: 44, height: 32)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        Text("内容在模块内的位置：\(m.vAlign.title)\(m.hAlign.title)。自由摆放的图标不受此影响。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    Section("添加图标") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 12)], spacing: 12) {
                            ForEach(TestAppCatalog.all) { app in
                                Button {
                                    var mm = m
                                    mm.items.append(WidgetItem(kind: .icon, appID: app.id))
                                    store.updateModule(mm)
                                } label: {
                                    VStack(spacing: 4) {
                                        TestAppIcon(app: app, size: 46, shadow: false, live: false)
                                        Text(app.name).font(.system(size: 11)).foregroundColor(.primary).lineLimit(1)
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
                            mm.items.append(WidgetItem(
                                kind: .text, text: newText, fontSize: newTextSize,
                                colorMode: newTextAuto ? .auto : .custom,
                                colorHex: newTextAuto ? nil : newTextColor.widgetHexString))
                            store.updateModule(mm)
                            newText = ""
                        }
                        .disabled(newText.isEmpty)
                    }

                    if !m.items.isEmpty {
                        Section("已有内容（点文字可编辑，左滑删除）") {
                            ForEach(m.items) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        if item.kind == .icon, let appID = item.appID, let app = TestAppCatalog.app(appID) {
                                            TestAppIcon(app: app, size: 30, shadow: false, live: false)
                                            Text(app.name)
                                        } else {
                                            Text(item.text ?? "").lineLimit(1)
                                            Spacer()
                                            Text("\(Int(item.fontSize))pt").foregroundColor(.secondary)
                                            Image(systemName: editingItemID == item.id ? "chevron.up" : "pencil")
                                                .font(.system(size: 12)).foregroundColor(.secondary)
                                        }
                                        if item.isFreePlaced {
                                            Button("回到排列") {
                                                var mm = m
                                                if let i = mm.items.firstIndex(where: { $0.id == item.id }) {
                                                    mm.items[i].freeCenterX = nil
                                                    mm.items[i].freeCenterY = nil
                                                    store.updateModule(mm)
                                                }
                                            }
                                            .font(.system(size: 12))
                                            .buttonStyle(.bordered)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        guard item.kind == .text else { return }
                                        editingItemID = editingItemID == item.id ? nil : item.id
                                    }
                                    if item.kind == .text, editingItemID == item.id {
                                        textEditor(item, in: m)
                                    }
                                }
                            }
                            .onDelete { idx in
                                var mm = m
                                mm.items.remove(atOffsets: idx)
                                if let eid = editingItemID, !mm.items.contains(where: { $0.id == eid }) {
                                    editingItemID = nil
                                }
                                store.updateModule(mm)
                            }
                        }
                    }

                    Section {
                        Button("删除这个小组件", role: .destructive) {
                            store.deleteModule(m.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("编辑小组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: 已有文字编辑（内容/字号/颜色/删除，改动即时保存）

    @ViewBuilder
    private func textEditor(_ item: WidgetItem, in m: WidgetModule) -> some View {
        TextField("文字内容", text: Binding(
            get: { currentItem(item.id, in: m)?.text ?? "" },
            set: { v in updateItem(item.id, in: m) { $0.text = v } }
        ))
        HStack {
            Text("字号")
            Slider(value: Binding(
                get: { currentItem(item.id, in: m)?.fontSize ?? item.fontSize },
                set: { v in updateItem(item.id, in: m) { $0.fontSize = v } }
            ), in: 10...40)
            Text("\(Int(currentItem(item.id, in: m)?.fontSize ?? item.fontSize))")
                .monospacedDigit().frame(width: 32)
        }
        Toggle("颜色自动（跟随壁纸亮度）", isOn: Binding(
            get: { (currentItem(item.id, in: m)?.colorMode ?? item.colorMode) == .auto },
            set: { auto in updateItem(item.id, in: m) { $0.colorMode = auto ? .auto : .custom; if auto { $0.colorHex = nil } } }
        ))
        if (currentItem(item.id, in: m)?.colorMode ?? item.colorMode) == .custom {
            ColorPicker("文字颜色", selection: Binding(
                get: { Color(widgetHex: currentItem(item.id, in: m)?.colorHex ?? item.colorHex ?? "#FFFFFF") },
                set: { c in updateItem(item.id, in: m) { $0.colorHex = c.widgetHexString } }
            ), supportsOpacity: false)
        }
        Button("删除这段文字", role: .destructive) {
            var mm = store.module(with: m.id) ?? m
            mm.items.removeAll { $0.id == item.id }
            editingItemID = nil
            store.updateModule(mm)
        }
        .font(.system(size: 13))
    }

    private func currentItem(_ id: UUID, in m: WidgetModule) -> WidgetItem? {
        (store.module(with: m.id) ?? m).items.first { $0.id == id }
    }

    private func updateItem(_ id: UUID, in m: WidgetModule, _ mutate: (inout WidgetItem) -> Void) {
        var mm = store.module(with: m.id) ?? m
        guard let i = mm.items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&mm.items[i])
        store.updateModule(mm)
    }
}
