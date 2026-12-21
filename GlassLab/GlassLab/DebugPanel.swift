import SwiftUI

struct DebugPanel: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var importText: String = ""
    @State private var showImport = false
    @State private var copied = false

    private var p: Binding<GlassParams> {
        Binding(get: { state.params }, set: { state.params = $0; state.save() })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("预设") {
                    HStack {
                        presetButton("卡片") { p.wrappedValue = .card }
                        presetButton("控件") { p.wrappedValue = .control }
                        presetButton("液态") { p.wrappedValue = .liquid }
                        presetButton("磨砂") { p.wrappedValue = .frosted }
                    }
                }

                Section("弯曲与磨砂") {
                    slider("弯曲量 bend", p.bend, 0...0.6, "%.2f")
                    slider("衰减 decay", p.decay, 2...24, "%.0f")
                    slider("磨砂 frost", p.frost, 0...5, "%.1f")
                    slider("斜面宽 bevel", p.bevel, 4...60, "%.0f")
                }

                Section("颜色") {
                    slider("饱和 saturation", p.saturation, 0.5...2.0, "%.2f")
                    slider("染色 tint", p.tint, 0...0.9, "%.2f")
                }

                Section("光照") {
                    slider("边缘光 rim", p.rim, 0...1.5, "%.2f")
                    slider("内阴影 innerShadow", p.innerShadow, 0...1.0, "%.2f")
                    slider("顶部反射 topRefl", p.topRefl, 0...1.0, "%.2f")
                    slider("焦散 caustic", p.caustic, 0...0.5, "%.2f")
                    slider("菲涅尔 fresnel", p.fresnel, 0...1.0, "%.2f")
                }

                Section("色散与镜面反射") {
                    slider("色散 dispersion", p.dispersion, 0...2.0, "%.2f")
                    slider("镜面增益 mirrorGain", p.mirrorGain, 0...3.0, "%.2f")
                    slider("反射距离 mirrorReach", p.mirrorReach, 0...1.2, "%.2f")
                }

                Section("投影与圆角") {
                    slider("投影 shadow", p.shadow, 0...0.6, "%.2f")
                    Toggle("全局圆角覆盖", isOn: p.radiusOverride)
                    if p.radiusOverride.wrappedValue {
                        slider("圆角 radius", p.radiusValue, 0...80, "%.0f")
                    }
                }

                Section("字色迟滞与光晕") {
                    slider("上阈值 hiThresh", p.hiThresh, 0.3...0.8, "%.2f")
                    slider("下阈值 loThresh", p.loThresh, 0.2...0.7, "%.2f")
                    slider("光晕 halo", p.halo, 0...1.0, "%.2f")
                }

                Section("参数导出 / 导入") {
                    Button(copied ? "已复制" : "复制参数 JSON") {
                        UIPasteboard.general.string = state.params.exportJSON()
                        copied = true
                    }
                    ShareLink(item: state.params.exportJSON()) {
                        Text("分享参数 JSON")
                    }
                    Button("粘贴导入参数") { showImport = true }
                }

                Section {
                    Text("调好后点「复制参数 JSON」发回，即可按这组参数定版。")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("玻璃调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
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
        .presentationDetents([.large])
    }

    private func presetButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
    }

    private func slider(_ title: String, _ value: Binding<Double>,
                        _ range: ClosedRange<Double>, _ fmt: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: fmt, value.wrappedValue))
                    .font(.system(size: 13)).monospacedDigit().foregroundColor(.secondary)
            }
            Slider(value: value, in: range)
        }
    }
}
