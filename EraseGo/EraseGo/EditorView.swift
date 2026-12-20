import SwiftUI

/// Dark editor screen (TouchRetouch-style): canvas center, candidate
/// chips + protect toggle above the bottom tool row, mint AI-erase
/// button with quality tier.
struct EditorView: View {
    @StateObject private var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var showExport = false
    @State private var showOriginal = false
    @State private var showToolSettings = false
    @State private var selectionAdjust: Double = 0

    init(loaded: PhotoIO.LoadedPhoto, projectID: String, createdAt: Date,
         restoredWorking: PixelImage? = nil, quickAction: QuickAction? = nil) {
        _model = StateObject(wrappedValue: EditorModel(
            loaded: loaded, projectID: projectID, createdAt: createdAt,
            restoredWorking: restoredWorking, quickAction: quickAction))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ZStack(alignment: .topLeading) {
                    CanvasView(model: model, showOriginal: $showOriginal)
                    if let loupe = model.loupePoint, model.tool.paintsMask || model.tool == .stamp {
                        loupeView(around: loupe)
                            .padding(12)
                    }
                    if model.processing {
                        processingOverlay
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomPanel
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.runAnalysis() }
        .onDisappear { model.saveDraft() }
        .sheet(isPresented: $showExport) {
            ExportView(model: model)
        }
        .alert("这是主体", isPresented: $model.showSmartConfirm) {
            Button("仍要消除", role: .destructive) { model.confirmSmartInstance() }
            Button("取消", role: .cancel) { model.pendingSmartInstance = nil }
        } message: {
            Text("保护主体已开启，你点中的是主体。仍要把它消除吗？")
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 18) {
            Button {
                model.saveDraft()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
            }
            Spacer()
            Button { model.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            Button { model.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!model.canRedo)
            Spacer()
            // Hold to compare with the original.
            Image(systemName: "eye")
                .font(.system(size: 17))
                .foregroundStyle(showOriginal ? Color.mint : .white)
                .onLongPressGesture(minimumDuration: 0.05, pressing: { pressing in
                    showOriginal = pressing
                }, perform: {})
            Button {
                showExport = true
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 18, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
            VStack(spacing: 10) {
                ProgressView()
                    .tint(.mint)
                    .scaleEffect(1.3)
                Text("正在消除…")
                    .font(.footnote)
                    .foregroundStyle(.white)
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func loupeView(around point: CGPoint) -> some View {
        Group {
            if let image = model.loupeImage(around: point) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: 120, height: 120)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 2))
                    .overlay(
                        Circle()
                            .stroke(Color.mint, lineWidth: 1.5)
                            .frame(width: 26, height: 26)
                    )
                    .shadow(radius: 6)
            }
        }
    }

    // MARK: - Bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 10) {
            candidateRow
            actionRow
            if showToolSettings {
                toolSettings
            }
            toolRow
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(Color.black.opacity(0.92))
    }

    private var candidateRow: some View {
        HStack(spacing: 8) {
            // Protect-subject toggle (always visible, default on).
            Button {
                model.protectSubject.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.protectSubject ? "shield.fill" : "shield")
                    Text("保护主体")
                        .font(.caption)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(model.protectSubject ? Color.mint.opacity(0.22) : Color.white.opacity(0.08),
                            in: Capsule())
                .foregroundStyle(model.protectSubject ? Color.mint : .gray)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if model.analyzing {
                        HStack(spacing: 6) {
                            ProgressView().tint(.mint).scaleEffect(0.7)
                            Text("识别中…").font(.caption).foregroundStyle(.gray)
                        }
                    }
                    if let analysis = model.analysis {
                        ForEach(analysis.candidates) { candidate in
                            Button {
                                model.selectCandidate(candidate)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: candidateIcon(candidate.kind))
                                    Text(candidate.label).font(.caption)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(model.selectedCandidateID == candidate.id
                                            ? Color.mint : Color.white.opacity(0.10),
                                            in: Capsule())
                                .foregroundStyle(model.selectedCandidateID == candidate.id ? .black : .white)
                            }
                        }
                        if analysis.candidates.isEmpty {
                            Text("未识别到候选，涂抹或点选要消除的内容")
                                .font(.caption)
                                .foregroundStyle(.gray)
                        }
                    }
                }
            }
            if model.hasSelection {
                Button("清除") { model.clearSelection() }
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func candidateIcon(_ kind: CandidateKind) -> String {
        switch kind {
        case .person: return "person.fill"
        case .object: return "shippingbox.fill"
        case .text: return "textformat"
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                model.eraseSelection()
            } label: {
                HStack(spacing: 6) {
                    Text("AI 消除").font(.headline)
                    Image(systemName: "sparkles")
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(model.hasSelection ? Color.mint : Color.mint.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(!model.hasSelection || model.processing)

            Spacer()

            if let message = model.statusMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.gray)
                    .lineLimit(2)
                    .frame(maxWidth: 150)
            }

            Menu {
                ForEach(QualityTier.allCases) { tier in
                    Button {
                        model.tier = tier
                    } label: {
                        if model.tier == tier {
                            Label(tier.title, systemImage: "checkmark")
                        } else {
                            Text(tier.title)
                        }
                    }
                }
            } label: {
                Text(model.tier.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.mint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var toolSettings: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("笔刷").font(.caption).foregroundStyle(.gray)
                Slider(value: Binding(
                    get: { Double(model.brushRadius) },
                    set: { model.brushRadius = CGFloat($0) }
                ), in: 4...140)
                .tint(.mint)
                Text("\(Int(model.brushRadius))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 34)
            }
            HStack(spacing: 10) {
                Text("选区").font(.caption).foregroundStyle(.gray)
                Slider(value: $selectionAdjust, in: -6...6, step: 1) { editing in
                    if !editing {
                        model.adjustSelection(by: Int(selectionAdjust))
                        selectionAdjust = 0
                    }
                }
                .tint(.mint)
                Text(selectionAdjust == 0 ? "外扩/收缩" : "\(Int(selectionAdjust))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 52)
            }
            if model.tool == .stamp {
                HStack {
                    Text(model.stampSourcePoint == nil ? "点一下设置取样点" : "已设置取样点")
                        .font(.caption).foregroundStyle(.gray)
                    Spacer()
                    Button("重选取样点") { model.resetStampSource() }
                        .font(.caption)
                        .foregroundStyle(Color.mint)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private var toolRow: some View {
        HStack(spacing: 4) {
            ForEach(EraseTool.allCases) { tool in
                Button {
                    model.tool = tool
                    if tool.paintsMask || tool == .stamp { showToolSettings = true }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tool.systemImage)
                            .font(.system(size: 19))
                        Text(tool.title)
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(model.tool == tool ? Color.mint : .gray)
                    .background(model.tool == tool ? Color.mint.opacity(0.14) : .clear,
                                in: RoundedRectangle(cornerRadius: 10))
                }
            }
            Button {
                showToolSettings.toggle()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 19))
                    Text("设置").font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundStyle(showToolSettings ? Color.mint : .gray)
            }
        }
    }
}
