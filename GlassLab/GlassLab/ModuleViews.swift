import SwiftUI

// MARK: - 模块覆盖层（内容 + 拖动/拉伸）

struct ModuleOverlay: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) var scheme
    let module: GlassModule
    let screenSize: CGSize
    let onEdit: () -> Void

    @State private var dragStart: GlassModule? = nil
    @State private var resizeStart: GlassModule? = nil

    private var selected: Bool { state.selectedID == module.id }
    private var live: GlassModule { state.module(with: module.id) ?? module }

    var body: some View {
        let m = live
        ZStack(alignment: .topLeading) {
            content(m)
                .frame(width: m.w, height: m.h, alignment: .topLeading)
                .clipped()
                .contentShape(Rectangle())
                .gesture(moveGesture)
                .onTapGesture { state.selectedID = m.id }

            if selected {
                RoundedRectangle(cornerRadius: state.effectiveRadius(m), style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .frame(width: m.w, height: m.h)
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
                    .position(x: m.w, y: m.h)
                    .gesture(resizeGesture)
            }
        }
        .frame(width: m.w, height: m.h)
        .position(x: m.x + m.w / 2, y: m.y + m.h / 2)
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
    private func content(_ m: GlassModule) -> some View {
        let icons = m.items.filter { $0.kind == .icon }
        let texts = m.items.filter { $0.kind == .text }
        VStack(alignment: .leading, spacing: 10) {
            if !icons.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 10)], spacing: 10) {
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

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                if dragStart == nil {
                    dragStart = live
                    state.selectedID = module.id
                }
                guard let s = dragStart else { return }
                var m = s
                m.x = min(max(0, s.x + v.translation.width), screenSize.width - 40)
                m.y = min(max(0, s.y + v.translation.height), screenSize.height - 40)
                state.updateModule(m)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if resizeStart == nil { resizeStart = live }
                guard let s = resizeStart else { return }
                var m = s
                m.w = min(max(90, s.w + v.translation.width), screenSize.width - s.x)
                m.h = min(max(70, s.h + v.translation.height), screenSize.height - s.y)
                state.updateModule(m)
            }
            .onEnded { _ in resizeStart = nil }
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
