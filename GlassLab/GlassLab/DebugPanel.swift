import SwiftUI

/// 调试面板：底部半透明浮层，模块保持可见，拖参数实时生效。
/// 顶部把手可拖动调高度，点收起只留标题栏，不遮挡被调模块。
struct DebugPanel: View {
    @EnvironmentObject var state: AppState
    @Binding var isPresented: Bool
    let maxHeight: CGFloat

    @State private var panelHeight: CGFloat = 400
    @State private var collapsed = false
    @State private var dragStartHeight: CGFloat? = nil
    @State private var showCommon = true
    @State private var showLight = false
    @State private var showAdvanced = false
    @State private var importText: String = ""
    @State private var showImport = false
    @State private var copied = false

    private var p: Binding<GlassParams> {
        Binding(get: { state.params }, set: { state.params = $0; state.save() })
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
                    Text("边调边看，模块在上面").font(.system(size: 11)).foregroundColor(.secondary)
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
                        presetSection
                        commonSection
                        lightSection
                        advancedSection
                        exportSection
                        Text("调好后点「复制参数 JSON」发回，即可按这组参数定版。")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    .padding(16)
                }
            }
        }
        .frame(height: collapsed ? 62 : panelHeight)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 16, y: -2)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .alert("导入参数", isPresented: $showImport) {
            TextField("粘贴 JSON", text: $importText)
            Button("取消", role: .cancel) { importText = "" }
            Button("导入") {
                if let parsed = GlassParams.fromJSON(importText) {
                    p.wrappedValue = parsed
                }
                importText = ""
            }
        }
    }

    // MARK: 预设一键

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("预设（点一下直接套用）").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                presetButton("液态", "折射最强") { p.wrappedValue = .liquid }
                presetButton("磨砂", "安静模糊") { p.wrappedValue = .frosted }
                presetButton("纯透", "壁纸全透") { p.wrappedValue = .clear }
                presetButton("控件", "按钮感") { p.wrappedValue = .control }
            }
            Button {
                p.wrappedValue = .recommended
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill").font(.system(size: 11))
                    Text("推荐起步参数（卡片配方，不知道调什么先用这个）")
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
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

    // MARK: 常用组（默认展开）

    private var commonSection: some View {
        DisclosureGroup(isExpanded: $showCommon) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("折射模式").font(.system(size: 14))
                    Picker("折射模式", selection: p.refractionMode) {
                        ForEach(RefractionMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("径向弯曲：背景向模块中心弯；边缘折射：只在边框一圈折，中间清；关闭：不弯，只剩磨砂染色。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
                slider("弯曲量", "调大背景弯得越狠、透镜感越强；调小接近平玻璃。", p.bend, 0...0.6, "%.2f")
                slider("磨砂", "调大越糊、壁纸细节越看不清；0 是完全清晰。", p.frost, 0...5, "%.1f")
                slider("饱和", "调大玻璃里的颜色越艳；调小发灰。", p.saturation, 0.5...2.0, "%.2f")
                slider("染色", "调大玻璃越白（深色越灰）、越不透；调小壁纸透得越多。", p.tint, 0...0.9, "%.2f")
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("全局圆角覆盖", isOn: p.radiusOverride)
                        .font(.system(size: 14))
                    Text("打开后所有模块用同一个圆角；关掉用各模块自己的圆角。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                    if p.radiusOverride.wrappedValue {
                        slider("圆角", "调大边角越圆；0 是直角。", p.radiusValue, 0...80, "%.0f")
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
                slider("衰减", "调大弯曲越贴边、中间越平；调小整块都在弯。", p.decay, 2...24, "%.0f")
                slider("斜面宽", "边缘折射和内阴影的作用宽度，调大边框带越宽。", p.bevel, 4...60, "%.0f")
                slider("边缘光", "边框那圈高光，调大边越亮越立体。", p.rim, 0...1.5, "%.2f")
                slider("内阴影", "靠边压暗的影子，调大玻璃越显厚。", p.innerShadow, 0...1.0, "%.2f")
                slider("顶部反射", "上半部的冷色反光，调大顶部越亮。", p.topRefl, 0...1.0, "%.2f")
                slider("焦散", "底部暖色聚光，调大底部越暖亮。", p.caustic, 0...0.5, "%.2f")
                slider("投影", "模块落在壁纸上的影子，调大浮得越高。", p.shadow, 0...0.6, "%.2f")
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
                slider("色散", "边缘彩虹色边，调大红蓝错位越明显。", p.dispersion, 0...2.0, "%.2f")
                slider("镜面增益", "边缘反射周围环境色的强度，调大边越「活」。", p.mirrorGain, 0...3.0, "%.2f")
                slider("反射距离", "镜面反射取多远的环境色，调大反射范围越广。", p.mirrorReach, 0...1.2, "%.2f")
                slider("菲涅尔", "贴边增亮，调大边缘越透亮。", p.fresnel, 0...1.0, "%.2f")
                slider("字色上阈值", "壁纸亮度高于它文字变深色，调高更难变深。", p.hiThresh, 0.3...0.8, "%.2f")
                slider("字色下阈值", "壁纸亮度低于它文字变浅色，调低更难变浅。", p.loThresh, 0.2...0.7, "%.2f")
                slider("文字光晕", "文字背后的光晕，调大字越清楚、越糊。", p.halo, 0...1.0, "%.2f")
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
            HStack(spacing: 8) {
                Button(copied ? "已复制" : "复制参数 JSON") {
                    UIPasteboard.general.string = state.params.exportJSON()
                    copied = true
                }
                .buttonStyle(.bordered)
                ShareLink(item: state.params.exportJSON()) {
                    Text("分享")
                }
                .buttonStyle(.bordered)
                Button("粘贴导入") { showImport = true }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func slider(_ title: String, _ hint: String, _ value: Binding<Double>,
                        _ range: ClosedRange<Double>, _ fmt: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: fmt, value.wrappedValue))
                    .font(.system(size: 13)).monospacedDigit().foregroundColor(.secondary)
            }
            Slider(value: value, in: range)
            Text(hint).font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
}
