import SwiftUI

/// 玻璃调试面板（超级编辑器，0.3.39）：底部浮层，桌面
/// 模块与各玻璃表面保持可见，滑杆一动着色器实时重绘。
/// 目标可选：小组件模块 / Dock / 文件夹 / 搜索胶囊 /
/// 编辑面板 / 弹窗；表面尺寸圆角不动，只调玻璃参数。
/// 面板背景本身也是自研玻璃（编辑面板表面）。
/// 顶部把手可拖动调高度，点收起只留标题栏。
struct WidgetDebugPanel: View {
    @ObservedObject var store: WidgetStore
    @Binding var isPresented: Bool
    let maxHeight: CGFloat
    var wallpaperImage: UIImage? = nil
    var viewSize: CGSize = .zero
    var dark = false

    @State private var panelHeight: CGFloat = 400
    @State private var collapsed = false
    @State private var dragStartHeight: CGFloat? = nil
    @State private var showCommon = true
    @State private var showLight = false
    @State private var showAdvanced = false
    @State private var importText: String = ""
    @State private var showImport = false
    @State private var copied = false
    @State private var copiedCode = false
    @State private var showClearConfirm = false

    /// 调参目标：表面 / Dock / 选中模块 / 第一个模块
    private enum Target {
        case surface(GlassSurface)
        case dock
        case module(WidgetModule)
        case none
    }

    private var target: Target {
        if let surface = store.selectedSurface { return .surface(surface) }
        if store.dockSelected { return .dock }
        if let id = store.selectedID, let m = store.module(with: id) { return .module(m) }
        if let m = store.modules.first { return .module(m) }
        return .none
    }

    /// 目标是否为固定几何表面（Dock/文件夹/胶囊/面板/弹窗）
    private var isSurfaceTarget: Bool {
        switch target {
        case .surface, .dock: return true
        case .module, .none: return false
        }
    }

    private var targetLabel: String {
        switch target {
        case .surface(let surface):
            return "\(surface.title)（已选中）· \(store.params(for: surface).presetName)"
        case .dock:
            return "Dock（已选中）· \(store.dockParams.presetName)"
        case .module(let m):
            let idx = store.moduleIndex(m.id) ?? 0
            let ep = store.effectiveParams(for: m)
            let sel = store.selectedID == m.id ? "已选中" : "未选中，调参将选中"
            return "模块\(idx)（\(sel)）· \(ep.presetName)"
        case .none:
            return "无模块"
        }
    }

    /// 复位目标：液态玻璃9号（单项复位与全部复位都回到这档）
    private var defaults: WidgetGlassParams { .liquidGlass9 }

    /// 参数绑定到当前目标（表面参数 / Dock 参数 / 模块独立快照），实时生效
    private var p: Binding<WidgetGlassParams> {
        Binding(
            get: {
                switch target {
                case .surface(let surface): return store.params(for: surface)
                case .dock: return store.dockParams
                case .module(let m): return store.effectiveParams(for: m)
                case .none: return store.params
                }
            },
            set: { newValue in
                switch target {
                case .surface(let surface):
                    store.setParams(newValue, for: surface)
                case .dock:
                    store.dockParams = newValue
                    store.save()
                case .module(let m):
                    if store.selectedID != m.id { store.selectModule(m.id) }
                    store.setParams(newValue, forModuleID: m.id)
                case .none:
                    store.params = newValue
                    store.save()
                }
            })
    }

    private var currentExport: WidgetParamsExport? {
        switch target {
        case .surface(let surface):
            let params = store.params(for: surface)
            return WidgetParamsExport(moduleID: surface.exportID, moduleIndex: 0,
                                      preset: params.presetName, params: params)
        case .dock:
            return WidgetParamsExport(moduleID: "dock", moduleIndex: 0,
                                      preset: store.dockParams.presetName, params: store.dockParams)
        case .module(let m):
            guard let idx = store.moduleIndex(m.id) else { return nil }
            let ep = store.effectiveParams(for: m)
            return WidgetParamsExport(moduleID: m.id.uuidString, moduleIndex: idx, preset: ep.presetName, params: ep)
        case .none:
            return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 把手 + 标题栏
            VStack(spacing: 4) {
                Capsule()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: 40, height: 5)
                HStack {
                    Text("玻璃调试").font(.system(size: 15, weight: .semibold))
                    Text(targetLabel).font(.system(size: 11)).foregroundColor(.secondary)
                    Spacer()
                    Button(collapsed ? "展开" : "收起") { collapsed.toggle() }
                        .font(.system(size: 13))
                    Button("完成") { isPresented = false }
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { v in
                        if dragStartHeight == nil { dragStartHeight = panelHeight }
                        guard let s = dragStartHeight else { return }
                        collapsed = false
                        panelHeight = min(max(180, s - v.translation.height), maxHeight)
                    }
                    .onEnded { _ in dragStartHeight = nil }
            )

            if !collapsed {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("点哪个调哪一个：点模块调模块、点 Dock/文件夹/胶囊调对应表面，也可在下面直接选目标。滑杆一动立刻变；每个参数右侧的复位键只把该项恢复液态玻璃9号。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                        targetSection
                        presetSection
                        commonSection
                        lightSection
                        advancedSection
                        exportSection
                        dangerSection
                        Text("调好后点「一键复制参数码」发回，即可按这组参数定版。")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    .padding(16)
                }
            }
        }
        .frame(height: collapsed ? 62 : panelHeight)
        .background { panelGlassBackground }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 16, y: -2)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .alert("导入参数", isPresented: $showImport) {
            TextField("粘贴参数码或 JSON", text: $importText)
            Button("取消", role: .cancel) { importText = "" }
            Button("导入") {
                if let parsed = WidgetParamsExport.decodeImport(importText) {
                    if let surface = GlassSurface(rawValue: parsed.moduleID) {
                        store.setParams(parsed.params, for: surface)
                        store.selectSurface(surface)
                    } else if parsed.moduleID == "dock" {
                        store.dockParams = parsed.params
                        store.selectDock()
                        store.save()
                    } else if let mid = UUID(uuidString: parsed.moduleID), store.module(with: mid) != nil {
                        store.setParams(parsed.params, forModuleID: mid)
                        store.selectModule(mid)
                    } else {
                        p.wrappedValue = parsed.params
                    }
                }
                importText = ""
            }
        }
    }

    // MARK: 目标选择

    private var targetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("调参目标").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(GlassSurface.allCases, id: \.self) { surface in
                    targetChip(title: surface.title, selected: store.selectedSurface == surface) {
                        store.selectSurface(surface)
                    }
                }
            }
            HStack(spacing: 8) {
                targetChip(title: "小组件", selected: store.selectedSurface == nil && !store.dockSelected) {
                    if let m = store.modules.first {
                        store.selectModule(m.id)
                    } else {
                        store.clearSelection()
                    }
                }
                Text("表面尺寸与圆角保持系统规格，只调玻璃。")
                    .font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
            }
        }
    }

    private func targetChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                .foregroundColor(selected ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.06),
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 面板背景可读参数：编辑面板参数打底，染色罩与宽模糊
    /// 抬到可读档位（浅罩 0.52 / 深罩 0.41 / 锐利路不高于
    /// 0.29，约系统 regularMaterial 强度），壁纸细节糊掉、
    /// 文字压得住。只影响调试面板背景渲染，编辑胶囊等其它
    /// 编辑面板表面仍走原参数，调参预览在胶囊上看。
    private var readablePanelParams: WidgetGlassParams {
        var p = store.params(for: .editPanel)
        p.veilLight = max(p.veilLight, 0.52)
        p.veilDark = max(p.veilDark, 0.41)
        p.sharpFrac = min(p.sharpFrac, 0.29)
        p.wideFrost = max(p.wideFrost, 5.2)
        p.saturation = min(p.saturation, 1.08)
        return p
    }

    /// 面板背景：自研编辑面板玻璃（按面板在桌面中的帧裁切采样），
    /// 垫 regularMaterial 兜底（Metal 不可用时文字仍可读）
    @ViewBuilder
    private var panelGlassBackground: some View {
        if viewSize != .zero {
            GeometryReader { geo in
                let rect = geo.frame(in: .named(DesktopView.rootSpace))
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    SurfaceGlassCropView(
                        rect: rect,
                        cornerRadius: 22,
                        params: readablePanelParams,
                        wallpaperImage: wallpaperImage,
                        dark: dark,
                        viewSize: viewSize,
                        live: store.selectedSurface == .editPanel
                    )
                }
            }
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    // MARK: 预设一键

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("预设（液态玻璃1–9号，点一下直接套用）").font(.system(size: 13, weight: .semibold))
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { col in
                        let preset = WidgetGlassParams.liquidGlassPresets[row * 3 + col]
                        presetButton(preset.name, preset.sub) { p.wrappedValue = preset.params }
                    }
                }
            }
            Text("三组投影：1–3 无投影、4–6 轻投影、7–9 小组件档；每组内透度 100% / 50% / 0%（最透→最不透）。")
                .font(.system(size: 11)).foregroundColor(.secondary)
            Button {
                p.wrappedValue = defaults
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 11))
                    Text("全部复位（恢复液态玻璃9号）")
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(p.wrappedValue == defaults)
            Button {
                store.applyParamsToAll(p.wrappedValue)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 11))
                    Text("把当前参数应用到全部小组件")
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(store.modules.count < 2)
        }
    }

    private func presetButton(_ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(sub).font(.system(size: 10)).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    /// 深度滑杆（仿 iOS 27 液态玻璃设置：左「透明」更通透、右「色调」更不透明）
    /// 联动染色罩/锐利路/宽模糊：透明端 veil 0.30/0.28、sharpFrac 0.38、wideFrost 4.6；
    /// 色调端 veil 0.52/0.41、sharpFrac 0.29、wideFrost 5.2（9号基准）。
    private var depthBinding: Binding<Double> {
        Binding(
            get: { min(1, max(0, (p.veilLight.wrappedValue - 0.30) / 0.22)) },
            set: { t in
                p.veilLight.wrappedValue = 0.30 + 0.22 * t
                p.veilDark.wrappedValue = 0.28 + 0.13 * t
                p.sharpFrac.wrappedValue = 0.38 - 0.09 * t
                p.wideFrost.wrappedValue = 4.6 + 0.6 * t
            })
    }

    private var depthSlider: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("深度").font(.system(size: 14))
                Spacer()
                Text(depthBinding.wrappedValue < 0.5 ? "偏透明" : "偏色调")
                    .font(.system(size: 13)).foregroundColor(.secondary)
                resetButton(isDefault: depthBinding.wrappedValue > 0.999) {
                    depthBinding.wrappedValue = 1
                }
            }
            Slider(value: depthBinding, in: 0...1)
            Text("左「透明」更通透，右「色调」更不透明、对比更强。")
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
    }

    // MARK: 常用组（默认展开）

    private var commonSection: some View {
        DisclosureGroup(isExpanded: $showCommon) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("折射模式").font(.system(size: 14))
                        Spacer()
                        resetButton(isDefault: p.refractionMode.wrappedValue == defaults.refractionMode) {
                            p.refractionMode.wrappedValue = defaults.refractionMode
                        }
                    }
                    Picker("折射模式", selection: p.refractionMode) {
                        ForEach(WidgetRefractionMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("径向弯曲：背景向模块中心弯；边缘折射：只在边框一圈折，中间清；关闭：不弯，只剩磨砂染色。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
                depthSlider
                slider("弯曲量", "调大背景弯得越狠、透镜感越强；调小接近平玻璃。", p.bend, 0...0.6, "%.2f", def: defaults.bend)
                slider("磨砂", "调大越糊、壁纸细节越看不清；0 是完全清晰。", p.frost, 0...5, "%.1f", def: defaults.frost)
                slider("饱和", "调大玻璃里的颜色越艳；调小发灰。", p.saturation, 0.5...2.0, "%.2f", def: defaults.saturation)
                slider("染色", "调大玻璃越白（深色越灰）、越不透；调小壁纸透得越多。", p.tint, 0...0.9, "%.2f", def: defaults.tint)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ColorPicker("填充颜色", selection: Binding(
                            get: { Color(widgetHex: p.fillColorHex.wrappedValue) },
                            set: { p.fillColorHex.wrappedValue = $0.widgetHexString }
                        ), supportsOpacity: false)
                        .font(.system(size: 14))
                        resetButton(isDefault: p.fillColorHex.wrappedValue.uppercased() == defaults.fillColorHex.uppercased()) {
                            p.fillColorHex.wrappedValue = defaults.fillColorHex
                        }
                    }
                    Text("玻璃本体色，配合下面透明度用；透明度为 0 时不填充。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
                slider("填充透明度", "调大玻璃越接近填充纯色；0 是不填充，1 是纯色玻璃。", p.fillOpacity, 0...1, "%.2f", def: defaults.fillOpacity)
                if isSurfaceTarget {
                    Text("该表面尺寸与圆角保持系统规格，只调玻璃参数。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Toggle("本模块圆角覆盖", isOn: p.radiusOverride)
                                .font(.system(size: 14))
                            resetButton(isDefault: !p.radiusOverride.wrappedValue && abs(p.radiusValue.wrappedValue - defaults.radiusValue) < 0.0005) {
                                p.radiusOverride.wrappedValue = defaults.radiusOverride
                                p.radiusValue.wrappedValue = defaults.radiusValue
                            }
                        }
                        Text("打开后本模块用下面这个圆角；关掉用模块自己的圆角（编辑里调）。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                        if p.radiusOverride.wrappedValue {
                            slider("圆角", "调大边角越圆；0 是直角。", p.radiusValue, 0...80, "%.0f", def: defaults.radiusValue)
                        }
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text("常用").font(.system(size: 14, weight: .semibold))
        }
    }

    // MARK: 光照组（折叠）

    private var lightSection: some View {
        DisclosureGroup(isExpanded: $showLight) {
            VStack(alignment: .leading, spacing: 12) {
                slider("衰减", "调大弯曲越贴边、中间越平；调小整块都在弯。", p.decay, 2...24, "%.0f", def: defaults.decay)
                slider("斜面宽", "边缘折射和内阴影的作用宽度，调大边框带越宽。", p.bevel, 4...60, "%.0f", def: defaults.bevel)
                slider("峰值位移", "边缘折射最大偏移 pt；0=由弯曲推导。iOS27 约 14–16。", p.peakDisp, 0...24, "%.1f", def: defaults.peakDisp)
                slider("曲线指数", "位移衰减曲线，iOS27 实测约 2.2；调大折叠越明显。", p.profileP, 1.2...4.0, "%.2f", def: defaults.profileP)
                slider("锐利路占比", "双路磨砂中不模糊那路的比例，iOS27 约 0.29。", p.sharpFrac, 0...1.0, "%.2f", def: defaults.sharpFrac)
                slider("宽模糊", "宽模糊路的 mip 层级，调大背景糊得越开。", p.wideFrost, 0...8.0, "%.1f", def: defaults.wideFrost)
                slider("边缘光", "边框那圈高光，调大边越亮越立体。", p.rim, 0...1.5, "%.2f", def: defaults.rim)
                slider("内阴影", "靠边压暗的影子，调大玻璃越显厚。", p.innerShadow, 0...1.0, "%.2f", def: defaults.innerShadow)
                slider("顶部反射", "上半部的冷色反光，调大顶部越亮。", p.topRefl, 0...1.0, "%.2f", def: defaults.topRefl)
                slider("焦散", "底部暖色聚光，调大底部越暖亮。", p.caustic, 0...0.5, "%.2f", def: defaults.caustic)
                slider("投影", "模块落在壁纸上的影子，调大浮得越高。", p.shadow, 0...0.6, "%.2f", def: defaults.shadow)
            }
            .padding(.top, 8)
        } label: {
            Text("光照").font(.system(size: 14, weight: .semibold))
        }
    }

    // MARK: 高级组（折叠）

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                slider("色散", "边缘彩虹色边，调大红蓝错位越明显。", p.dispersion, 0...2.0, "%.2f", def: defaults.dispersion)
                slider("镜面增益", "边缘反射周围环境色的强度，调大边越「活」。", p.mirrorGain, 0...3.0, "%.2f", def: defaults.mirrorGain)
                slider("反射距离", "镜面反射取多远的环境色，调大反射范围越广。", p.mirrorReach, 0...1.2, "%.2f", def: defaults.mirrorReach)
                slider("菲涅尔", "贴边增亮，调大边缘越透亮。", p.fresnel, 0...1.0, "%.2f", def: defaults.fresnel)
                slider("浅色染色罩", "浅色外观的中性罩强度，iOS27 约 0.52；0=不用。", p.veilLight, 0...0.9, "%.2f", def: defaults.veilLight)
                slider("深色染色罩", "深色外观的中性罩强度，iOS27 约 0.41。", p.veilDark, 0...0.9, "%.2f", def: defaults.veilDark)
                slider("外侧暗线", "轮廓外侧的深色边，iOS27 侧边最强；1=实测值。", p.contour, 0...2.0, "%.2f", def: defaults.contour)
                slider("字色上阈值", "壁纸亮度高于它文字变深色，调高更难变深。", p.hiThresh, 0.3...0.8, "%.2f", def: defaults.hiThresh)
                slider("字色下阈值", "壁纸亮度低于它文字变浅色，调低更难变浅。", p.loThresh, 0.2...0.7, "%.2f", def: defaults.loThresh)
                slider("文字光晕", "文字背后的光晕，调大字越清楚、越糊。", p.halo, 0...1.0, "%.2f", def: defaults.halo)
            }
            .padding(.top, 8)
        } label: {
            Text("高级").font(.system(size: 14, weight: .semibold))
        }
    }

    // MARK: 导出导入

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("参数导出 / 导入").font(.system(size: 13, weight: .semibold))
            Button(copiedCode ? "已复制参数码" : "一键复制参数码（短码+JSON，发给 Muse）") {
                if let exp = currentExport {
                    UIPasteboard.general.string = exp.exportCode()
                    copiedCode = true
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(currentExport == nil)
            HStack(spacing: 8) {
                Button(copied ? "已复制" : "复制参数 JSON") {
                    UIPasteboard.general.string = currentExport?.exportJSON() ?? store.params.exportJSON()
                    copied = true
                }
                .buttonStyle(.bordered)
                ShareLink(item: currentExport?.exportCode() ?? store.params.exportJSON()) {
                    Text("分享")
                }
                .buttonStyle(.bordered)
                Button("粘贴导入") { showImport = true }
                    .buttonStyle(.bordered)
            }
            Text("导出带标识（模块 / Dock / 文件夹 / 搜索胶囊 / 编辑面板 / 弹窗）；导入参数码/JSON 时按标识对号入座，找不到对应目标则应用到当前目标。")
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
    }

    // MARK: 危险操作

    private var dangerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("小组件管理").font(.system(size: 13, weight: .semibold))
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash").font(.system(size: 11))
                    Text("清空全部小组件").font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(store.modules.isEmpty)
        }
        .confirmationDialog("清空全部小组件？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部（\(store.modules.count) 个）", role: .destructive) {
                store.clearAllModules()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有小组件及其参数、内容都会删除，不能恢复。Dock 参数保留。")
        }
    }

    /// 单项复位键：点一下只把该参数恢复液态玻璃9号值；已是默认值时变淡禁用
    private func resetButton(isDefault: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(isDefault ? 0.03 : 0.07), in: Circle())
                .foregroundColor(isDefault ? Color.secondary.opacity(0.4) : Color.accentColor)
        }
        .buttonStyle(.plain)
        .disabled(isDefault)
    }

    private func slider(_ title: String, _ hint: String, _ value: Binding<Double>,
                        _ range: ClosedRange<Double>, _ fmt: String, def: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: fmt, value.wrappedValue))
                    .font(.system(size: 13)).monospacedDigit().foregroundColor(.secondary)
                resetButton(isDefault: abs(value.wrappedValue - def) < 0.0005) {
                    value.wrappedValue = def
                }
            }
            Slider(value: value, in: range)
            Text(hint).font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
}
