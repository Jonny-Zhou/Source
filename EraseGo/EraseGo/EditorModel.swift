import Foundation
import UIKit
import SwiftUI

/// Editor state machine: working image, selection mask, tools, undo,
/// subject protection, candidates, and erase execution.
@MainActor
final class EditorModel: ObservableObject {
    // Source photo
    let originalData: Data
    let originalProperties: [String: Any]
    let assetIdentifier: String?
    let projectID: String
    let projectCreatedAt: Date

    /// The pristine (orientation-baked) image, for compare + protection.
    let pristine: PixelImage
    let pristineImage: UIImage?
    /// Current edited image.
    @Published private(set) var working: PixelImage
    @Published private(set) var displayImage: UIImage?

    // Selection. `mask` is deliberately NOT @Published: brush stamps
    // write it per pixel, and publishing per write flooded SwiftUI
    // with view updates (the freeze/heat root cause). The overlay
    // image (throttled) is what the UI observes.
    private(set) var mask: [UInt8]
    /// Set-pixel count, maintained incrementally so selection checks
    /// never rescan the full mask.
    private var maskCount = 0
    @Published private(set) var overlayImage: UIImage?
    @Published private(set) var hasSelection = false

    // Tools
    @Published var tool: EraseTool = .brush
    @Published var brushRadius: CGFloat = 28  // in image pixels (display-scaled by UI)
    @Published var tier: QualityTier = .auto
    @Published var protectSubject = true

    // Analysis
    @Published private(set) var analysis: Segmentation.Analysis?
    @Published private(set) var analyzing = false
    @Published var selectedCandidateID: UUID?
    /// Instances the user explicitly chose to erase (excluded from protection).
    private var unprotectedInstances: Set<Int> = []
    private var textUnprotected = false

    // Undo/redo (image snapshots; mask snapshots for selection edits)
    private var undoStack: [PixelImage] = []
    private var redoStack: [PixelImage] = []
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    // Stroke state
    private var strokePoints: [CGPoint] = []
    private var strokeMaskSnapshot: [UInt8]?
    private var lastStrokePoint: CGPoint?
    private var stampSource: CGPoint?
    private var stampDelta: CGPoint?
    @Published private(set) var stampSourcePoint: CGPoint?
    /// Pre-rendered loupe crop (throttled); the view never computes it.
    @Published private(set) var loupeImage: UIImage?
    /// Read directly by the canvas ring layer; not published (per-move
    /// publishes were another update flood).
    var brushRingPoint: CGPoint?

    // Smart-tap confirmation (protect subject)
    @Published var pendingSmartInstance: Int?
    @Published var showSmartConfirm = false

    // Processing
    @Published private(set) var processing = false
    @Published var statusMessage: String?

    private var overlayThrottle = Date.distantPast
    private var loupeThrottle = Date.distantPast
    private var displayThrottle = Date.distantPast
    private var lastHaptic = Date.distantPast
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    /// Bumped on every wholesale selection change; async selection
    /// work applies only if its token is still current.
    private var selectionToken = 0
    private var eraseToken = 0
    private var eraseCancellation: EraseCancellation?

    init(loaded: PhotoIO.LoadedPhoto, projectID: String, createdAt: Date,
         restoredWorking: PixelImage? = nil, quickAction: QuickAction? = nil) {
        self.originalData = loaded.originalData
        self.originalProperties = loaded.properties
        self.assetIdentifier = loaded.assetIdentifier
        self.projectID = projectID
        self.projectCreatedAt = createdAt
        self.pristine = loaded.pixelImage
        self.pristineImage = loaded.pixelImage.makeUIImage()
        let start = restoredWorking ?? loaded.pixelImage
        self.working = start
        self.mask = [UInt8](repeating: 0, count: start.width * start.height)
        // Reuse the pristine render when nothing was restored (one
        // full-frame render instead of two).
        self.displayImage = restoredWorking == nil ? self.pristineImage : start.makeUIImage()
        switch quickAction {
        case .line: tool = .line
        case .quickFix: tool = .quickRepair
        case .object, .text, .none: tool = .brush
        }
        pendingQuickAction = quickAction
    }

    private var pendingQuickAction: QuickAction?

    var width: Int { working.width }
    var height: Int { working.height }

    // MARK: - Analysis

    /// Single-entry analysis cache (same project re-opened in one
    /// session skips the Vision pass entirely).
    private static var analysisCache: (projectID: String, analysis: Segmentation.Analysis)?

    func runAnalysis() {
        // Compile/warm the MI-GAN model in the background now so the
        // first erase never pays the compile cost mid-interaction.
        MIGAN.shared.preloadAsync()
        guard analysis == nil, !analyzing else { return }
        if let cached = Self.analysisCache, cached.projectID == projectID {
            analysis = cached.analysis
            if pendingQuickAction == .text,
               let text = cached.analysis.candidates.first(where: { $0.kind == .text }) {
                selectCandidate(text)
            }
            pendingQuickAction = nil
            return
        }
        analyzing = true
        let source = pristine
        let pid = projectID
        Task.detached(priority: .userInitiated) { [weak self] in
            // Analyse at most 2048 px on the long side: Vision masks
            // are coarse by nature, and full-res passes on 12–48 MP
            // photos were a major heat source. Masks are scaled back
            // to full size inside analyze().
            let maxSide = 2048
            let scale = Float(maxSide) / Float(max(source.width, source.height))
            let small = scale < 1
                ? source.resized(toWidth: max(1, Int(Float(source.width) * scale)),
                                 height: max(1, Int(Float(source.height) * scale)))
                : source
            guard let cg = small.makeCGImage() else {
                await MainActor.run { self?.analyzing = false }
                return
            }
            let result = Segmentation.analyze(cgImage: cg,
                                              targetWidth: source.width,
                                              targetHeight: source.height)
            await MainActor.run {
                guard let self else { return }
                Self.analysisCache = (pid, result)
                self.analysis = result
                self.analyzing = false
                // Home quick action "去文字": preselect the text candidate.
                if self.pendingQuickAction == .text,
                   let text = result.candidates.first(where: { $0.kind == .text }) {
                    self.selectCandidate(text)
                }
                self.pendingQuickAction = nil
            }
        }
    }

    private var cachedProtectMask: [UInt8]?
    private var protectCacheKey = ""

    /// Effective protection mask: subjects minus explicitly chosen ones.
    /// Cached — brush stamps consult it per segment.
    var effectiveProtectMask: [UInt8] {
        let key = "\(protectSubject)|\(analysis != nil)|\(unprotectedInstances.sorted())|\(textUnprotected)"
        if key == protectCacheKey, let cached = cachedProtectMask {
            return cached
        }
        let result: [UInt8]
        if protectSubject, let analysis, analysis.hasSubject {
            var protect = analysis.subjectMask
            for index in unprotectedInstances {
                if let m = analysis.instanceMasks[index] {
                    protect = MaskOps.subtract(protect, m)
                }
            }
            if textUnprotected, let text = analysis.candidates.first(where: { $0.kind == .text }) {
                protect = MaskOps.subtract(protect, text.mask)
            }
            result = protect
        } else {
            result = [UInt8](repeating: 0, count: width * height)
        }
        cachedProtectMask = result
        protectCacheKey = key
        return result
    }

    // MARK: - Candidates / smart selection

    func selectCandidate(_ candidate: EraseCandidate) {
        selectionToken += 1
        let token = selectionToken
        if let index = candidate.instanceIndex {
            unprotectedInstances.insert(index)
        }
        if candidate.kind == .text { textUnprotected = true }
        // Apply the candidate immediately; the person-shadow pass runs
        // in the background (it used to freeze the UI on tap).
        mask = candidate.mask
        recountMask()
        selectedCandidateID = candidate.id
        refreshSelectionState(force: true)
        if tier != .auto {
            statusMessage = "已选中\(candidate.label)，点 AI 消除"
        }
        if candidate.kind == .person {
            let image = working
            let personMask = candidate.mask
            Task.detached(priority: .userInitiated) { [weak self] in
                let shadow = Segmentation.shadowMask(personMask: personMask, image: image)
                await MainActor.run {
                    guard let self, self.selectionToken == token else { return }
                    self.mask = MaskOps.union(self.mask, shadow)
                    self.recountMask()
                    self.refreshSelectionState(force: true)
                    self.maybeAutoErase()
                }
            }
        } else {
            maybeAutoErase()
        }
    }

    func clearCandidateSelection() {
        selectedCandidateID = nil
    }

    /// Smart tap: instance first, region-grow fallback.
    func smartTap(at point: CGPoint) {
        guard let analysis else {
            // Analysis not ready: region grow still works.
            applyRegionGrow(at: point)
            return
        }
        if let index = Segmentation.instanceAt(point: point, analysis: analysis, width: width, height: height) {
            if protectSubject && !unprotectedInstances.contains(index) {
                pendingSmartInstance = index
                showSmartConfirm = true
                return
            }
            applyInstance(index)
        } else {
            applyRegionGrow(at: point)
        }
    }

    func confirmSmartInstance() {
        if let index = pendingSmartInstance {
            unprotectedInstances.insert(index)
            applyInstance(index)
        }
        pendingSmartInstance = nil
        showSmartConfirm = false
    }

    private func applyInstance(_ index: Int) {
        guard let analysis, let m = analysis.instanceMasks[index] else { return }
        selectionToken += 1
        let token = selectionToken
        mask = MaskOps.union(mask, m)
        recountMask()
        refreshSelectionState(force: true)
        if tier != .auto {
            statusMessage = "已选中，点 AI 消除"
        }
        if analysis.personInstances.contains(index) {
            let image = working
            Task.detached(priority: .userInitiated) { [weak self] in
                let shadow = Segmentation.shadowMask(personMask: m, image: image)
                await MainActor.run {
                    guard let self, self.selectionToken == token else { return }
                    self.mask = MaskOps.union(self.mask, shadow)
                    self.recountMask()
                    self.refreshSelectionState(force: true)
                    self.maybeAutoErase()
                }
            }
        } else {
            maybeAutoErase()
        }
    }

    private func applyRegionGrow(at point: CGPoint) {
        selectionToken += 1
        let token = selectionToken
        statusMessage = "正在选中…"
        let image = working
        Task.detached(priority: .userInitiated) { [weak self] in
            let grown = Segmentation.regionGrow(image: image, seed: point)
            await MainActor.run {
                guard let self, self.selectionToken == token else { return }
                self.mask = MaskOps.union(self.mask, grown)
                self.recountMask()
                self.refreshSelectionState(force: true)
                if self.tier != .auto {
                    self.statusMessage = "已选中，点 AI 消除"
                }
                self.maybeAutoErase()
            }
        }
    }

    // MARK: - Stroke handling (image-space points from the canvas)

    func beginStroke(at point: CGPoint) {
        strokePoints = [point]
        lastStrokePoint = point
        strokeMaskSnapshot = mask
        switch tool {
        case .brush, .eraser, .line:
            stampBrush(at: point, erase: tool == .eraser)
        case .lasso:
            break
        case .stamp:
            if stampSource == nil {
                stampSource = point
                stampSourcePoint = point
                statusMessage = "已设置取样点，在目标处涂抹复制"
            } else {
                pushUndo()
                stampDelta = CGPoint(x: stampSource!.x - point.x, y: stampSource!.y - point.y)
                stampClone(at: point)
            }
        case .quickRepair:
            pushUndo()
            quickRepair(at: point)
        case .smart:
            smartTap(at: point)
        }
        updateLoupe(point)
    }

    func continueStroke(at point: CGPoint) {
        // Decimate stored points (lasso fill is O(rows × points)).
        if let last = strokePoints.last {
            if hypot(point.x - last.x, point.y - last.y) >= 3 {
                strokePoints.append(point)
            }
        } else {
            strokePoints.append(point)
        }
        switch tool {
        case .brush, .eraser, .line:
            if let last = lastStrokePoint,
               hypot(point.x - last.x, point.y - last.y) >= 1 {
                stampSegment(from: last, to: point, erase: tool == .eraser)
                lastStrokePoint = point
            }
        case .stamp:
            if stampDelta != nil { stampClone(at: point) }
            lastStrokePoint = point
        case .lasso, .smart, .quickRepair:
            lastStrokePoint = point
        }
        updateLoupe(point)
    }

    func endStroke() {
        switch tool {
        case .lasso:
            if strokePoints.count >= 3 {
                fillLasso(points: strokePoints)
            }
        case .line:
            growLineSelectionAsync()
        case .stamp:
            if stampDelta != nil {
                stampDelta = nil
                displayImage = working.makeUIImage()
                saveDraft()
            }
        default:
            break
        }
        strokePoints = []
        lastStrokePoint = nil
        loupeImage = nil
        brushRingPoint = nil
        refreshSelectionState(force: true)
        // AUTO: lifting the finger starts the erase (Jonny 19:20 CST).
        // The eraser only edits the selection, so it never auto-erases;
        // the line tool erases after its async grow lands.
        switch tool {
        case .brush, .lasso:
            maybeAutoErase()
        default:
            break
        }
    }

    /// AUTO tier: erase as soon as a selection is complete.
    private func maybeAutoErase() {
        guard tier == .auto, hasSelection, !processing else { return }
        eraseSelection()
    }

    func cancelStroke() {
        if let snapshot = strokeMaskSnapshot {
            mask = snapshot
            recountMask()
        }
        strokePoints = []
        loupeImage = nil
        brushRingPoint = nil
        refreshSelectionState(force: true)
    }

    private func updateLoupe(_ point: CGPoint) {
        brushRingPoint = point
        // Render the loupe crop at most ~12×/s, here in the model —
        // never inside the SwiftUI body.
        let now = Date()
        guard now.timeIntervalSince(loupeThrottle) >= 0.08 else { return }
        loupeThrottle = now
        loupeImage = makeLoupeImage(around: point)
    }

    // MARK: - Mask painting

    private func stampBrush(at point: CGPoint, erase: Bool) {
        stampCircle(center: point, radius: brushRadius, value: erase ? 0 : 255)
        refreshSelectionState()
    }

    private func stampSegment(from a: CGPoint, to b: CGPoint, erase: Bool) {
        let dist = hypot(b.x - a.x, b.y - a.y)
        let step = max(1, brushRadius / 3)
        let steps = max(1, Int(dist / step))
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            stampCircle(center: p, radius: brushRadius, value: erase ? 0 : 255)
        }
        refreshSelectionState()
    }

    private func stampCircle(center: CGPoint, radius: CGFloat, value: UInt8) {
        let r = max(1, Int(radius))
        let cx = Int(center.x), cy = Int(center.y)
        let protect = protectSubject ? effectiveProtectMask : nil
        var overSubject = false
        for y in max(0, cy - r)...min(height - 1, cy + r) {
            for x in max(0, cx - r)...min(width - 1, cx + r) {
                let dx = x - cx, dy = y - cy
                guard dx * dx + dy * dy <= r * r else { continue }
                let i = y * width + x
                // Explicit paint is deliberate: protection warns
                // (haptic) but never blocks the brush. Blocking
                // made brush-erasing text on a segmented card a
                // silent no-op. Protection still guards smart
                // selection, mask fringe growth and unpainted
                // subject pixels in the engine.
                if value == 255, let protect, protect[i] > 0 {
                    overSubject = true
                }
                if mask[i] != value {
                    mask[i] = value
                    maskCount += value == 255 ? 1 : -1
                }
            }
        }
        if overSubject {
            // One throttled haptic (a fresh generator per stamp was
            // firing dozens of times per stroke segment).
            let now = Date()
            if now.timeIntervalSince(lastHaptic) >= 0.3 {
                lastHaptic = now
                haptic.impactOccurred()
            }
        }
    }

    private func recountMask() {
        maskCount = MaskOps.countSet(mask)
    }

    private func fillLasso(points: [CGPoint]) {
        guard let bbox = pointsBBox(points) else { return }
        // Explicit lasso selection is deliberate, like brush paint:
        // protection does not carve holes in it (the engine still
        // guards fringe growth into unpainted subject pixels).
        let y0 = max(0, Int(bbox.minY)), y1 = min(height - 1, Int(bbox.maxY))
        for y in y0...y1 {
            // Scanline even-odd fill.
            var nodes: [CGFloat] = []
            let fy = CGFloat(y) + 0.5
            for i in 0..<points.count {
                let a = points[i]
                let b = points[(i + 1) % points.count]
                if (a.y <= fy && b.y > fy) || (b.y <= fy && a.y > fy) {
                    let t = (fy - a.y) / (b.y - a.y)
                    nodes.append(a.x + t * (b.x - a.x))
                }
            }
            nodes.sort()
            var k = 0
            while k + 1 < nodes.count {
                let x0 = max(0, Int(nodes[k].rounded()))
                let x1 = min(width - 1, Int(nodes[k + 1].rounded()))
                if x1 >= x0 {
                    for x in x0...x1 {
                        let i = y * width + x
                        if mask[i] == 0 {
                            mask[i] = 255
                            maskCount += 1
                        }
                    }
                }
                k += 2
            }
        }
    }

    private func pointsBBox(_ points: [CGPoint]) -> CGRect? {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Line tool: after the stroke, grow the selection into nearby dark
    /// line pixels so the whole wire/rail is captured. Runs in the
    /// background; the result applies only if the selection is
    /// unchanged since the stroke ended.
    private func growLineSelectionAsync() {
        selectionToken += 1
        let token = selectionToken
        let snapshotMask = mask
        let image = working
        let protect = protectSubject ? effectiveProtectMask : nil
        let radius = brushRadius
        let w = width, h = height
        Task.detached(priority: .userInitiated) { [weak self] in
            let grown = Self.growLine(mask: snapshotMask, image: image,
                                      protect: protect, brushRadius: radius,
                                      width: w, height: h)
            await MainActor.run {
                guard let self, self.selectionToken == token else { return }
                self.mask = grown
                self.recountMask()
                self.refreshSelectionState(force: true)
                self.maybeAutoErase()
            }
        }
    }

    private nonisolated static func growLine(mask inputMask: [UInt8], image: PixelImage,
                                             protect: [UInt8]?, brushRadius: CGFloat,
                                             width: Int, height: Int) -> [UInt8] {
        var mask = inputMask
        let working = image
        guard let bbox = MaskOps.boundingBox(of: mask, width: width, height: height) else { return mask }
        let zone = MaskOps.dilated(mask, width: width, height: height, radius: max(3, Int(brushRadius)))
        let x0 = max(0, Int(bbox.minX) - Int(brushRadius) - 4)
        let x1 = min(width - 1, Int(bbox.maxX) + Int(brushRadius) + 4)
        let y0 = max(0, Int(bbox.minY) - Int(brushRadius) - 4)
        let y1 = min(height - 1, Int(bbox.maxY) + Int(brushRadius) + 4)
        // Median luminance inside the zone as the background reference.
        var samples: [Float] = []
        for y in stride(from: y0, through: y1, by: 3) {
            for x in stride(from: x0, through: x1, by: 3) where zone[y * width + x] > 0 {
                samples.append(working.luminance(x: x, y: y))
            }
        }
        guard !samples.isEmpty else { return mask }
        samples.sort()
        let median = samples[samples.count / 2]
        let threshold = median - 18
        for _ in 0..<2 {
            let grown = MaskOps.dilated(mask, width: width, height: height, radius: 2)
            for y in y0...y1 {
                for x in x0...x1 {
                    let i = y * width + x
                    guard grown[i] > 0, mask[i] == 0 else { continue }
                    if let protect, protect[i] > 0 { continue }
                    if working.luminance(x: x, y: y) < threshold {
                        mask[i] = 255
                    }
                }
            }
        }
        return mask
    }

    // MARK: - Clone stamp

    private func stampClone(at point: CGPoint) {
        guard let delta = stampDelta else { return }
        let r = max(2, Int(brushRadius))
        let cx = Int(point.x), cy = Int(point.y)
        var next = working
        for y in max(0, cy - r)...min(height - 1, cy + r) {
            for x in max(0, cx - r)...min(width - 1, cx + r) {
                let dx = x - cx, dy = y - cy
                let d2 = dx * dx + dy * dy
                guard d2 <= r * r else { continue }
                let sx = x + Int(delta.x), sy = y + Int(delta.y)
                guard sx >= 0, sx < width, sy >= 0, sy < height else { continue }
                // Feathered edge.
                let t = 1 - Float(d2) / Float(r * r)
                let a = min(1, t * 2.2)
                let sp = (sy * width + sx) * 4
                let dp = (y * width + x) * 4
                for c in 0..<3 {
                    let v = Float(working.pixels[sp + c]) * a + Float(next.pixels[dp + c]) * (1 - a)
                    next.pixels[dp + c] = UInt8(min(255, max(0, v.rounded())))
                }
            }
        }
        working = next
        // Full-frame renders at touch rate were a freeze source;
        // refresh the display at most ~10×/s during the stroke
        // (endStroke forces a final render).
        let now = Date()
        if now.timeIntervalSince(displayThrottle) >= 0.1 {
            displayThrottle = now
            displayImage = next.makeUIImage()
        }
    }

    func resetStampSource() {
        stampSource = nil
        stampSourcePoint = nil
        statusMessage = "点一下设置新的取样点"
    }

    // MARK: - Quick repair

    private func quickRepair(at point: CGPoint) {
        var m = [UInt8](repeating: 0, count: width * height)
        let r = max(3, Int(brushRadius))
        let cx = Int(point.x), cy = Int(point.y)
        for y in max(0, cy - r)...min(height - 1, cy + r) {
            for x in max(0, cx - r)...min(width - 1, cx + r) {
                let dx = x - cx, dy = y - cy
                if dx * dx + dy * dy <= r * r { m[y * width + x] = 255 }
            }
        }
        runErase(mask: m, tier: .fast)
    }

    // MARK: - Erase execution

    func eraseSelection() {
        guard hasSelection, !processing else { return }
        // Invalidate pending async selection work (shadow/region-grow)
        // so it cannot resurrect a selection after the erase.
        selectionToken += 1
        runErase(mask: mask, tier: tier, recordUndo: true)
    }

    private func runErase(mask eraseMask: [UInt8], tier: QualityTier, recordUndo: Bool = false) {
        selectionToken += 1
        processing = true
        statusMessage = "正在消除…"
        eraseToken += 1
        let token = eraseToken
        let cancellation = EraseCancellation()
        eraseCancellation = cancellation
        let image = working
        let protect = effectiveProtectMask
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = InpaintEngine.erase(image: image, mask: eraseMask,
                                             protectMask: protect, tier: tier,
                                             cancellation: cancellation)
            await MainActor.run {
                guard let self, self.eraseToken == token else { return }
                self.eraseCancellation = nil
                self.processing = false
                if cancellation.isCancelled {
                    self.statusMessage = "已取消消除"
                    return
                }
                // Never report success on a no-op erase: if the
                // painted content survived, keep the selection so
                // the user can retry instead of being told it worked.
                guard InpaintEngine.contentChanged(original: image, filled: result, mask: eraseMask) else {
                    self.statusMessage = "消除未生效，选区已保留"
                    self.refreshSelectionState(force: true)
                    return
                }
                if recordUndo { self.pushUndo() }
                self.working = result
                self.displayImage = result.makeUIImage()
                self.mask = [UInt8](repeating: 0, count: self.width * self.height)
                self.maskCount = 0
                self.selectedCandidateID = nil
                self.statusMessage = "消除完成"
                self.refreshSelectionState(force: true)
                self.saveDraft()
            }
        }
    }

    /// Cancel a running erase: the background work stops at its next
    /// checkpoint and its result is discarded either way.
    func cancelErase() {
        eraseCancellation?.cancel()
        eraseToken += 1
        eraseCancellation = nil
        processing = false
        statusMessage = "已取消消除"
    }

    func clearSelection() {
        selectionToken += 1
        mask = [UInt8](repeating: 0, count: width * height)
        maskCount = 0
        selectedCandidateID = nil
        refreshSelectionState(force: true)
    }

    /// Grow/shrink the current selection (edge tuning slider).
    func adjustSelection(by delta: Int) {
        guard delta != 0 else { return }
        selectionToken += 1
        if delta > 0 {
            mask = MaskOps.dilated(mask, width: width, height: height, radius: delta)
        } else {
            mask = MaskOps.eroded(mask, width: width, height: height, radius: -delta)
        }
        recountMask()
        refreshSelectionState(force: true)
    }

    // MARK: - Undo / redo

    private func pushUndo() {
        undoStack.append(working)
        if undoStack.count > 12 { undoStack.removeFirst() }
        redoStack.removeAll()
        canUndo = true
        canRedo = false
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(working)
        working = previous
        displayImage = previous.makeUIImage()
        canUndo = !undoStack.isEmpty
        canRedo = true
        saveDraft()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(working)
        working = next
        displayImage = next.makeUIImage()
        canUndo = true
        canRedo = !redoStack.isEmpty
        saveDraft()
    }

    // MARK: - Selection overlay

    private func refreshSelectionState(force: Bool = false) {
        let now = Date()
        if !force && now.timeIntervalSince(overlayThrottle) < 0.08 { return }
        overlayThrottle = now
        let selected = maskCount > 0
        if selected != hasSelection { hasSelection = selected }
        overlayImage = makeOverlayImage()
    }

    private func makeOverlayImage() -> UIImage? {
        let maxSide = 768
        let scale = Float(maxSide) / Float(max(width, height))
        let ow = scale < 1 ? max(1, Int(Float(width) * scale)) : width
        let oh = scale < 1 ? max(1, Int(Float(height) * scale)) : height
        let small = MaskOps.resized(mask, fromWidth: width, fromHeight: height, toWidth: ow, toHeight: oh)
        var pixels = [UInt8](repeating: 0, count: ow * oh * 4)
        for i in 0..<(ow * oh) where small[i] > 0 {
            let p = i * 4
            pixels[p] = 0
            pixels[p + 1] = 230
            pixels[p + 2] = 180
            pixels[p + 3] = 150
        }
        return PixelImage(width: ow, height: oh, pixels: pixels).makeUIImage()
    }

    /// Loupe crop around an image-space point (includes selection tint).
    private func makeLoupeImage(around point: CGPoint) -> UIImage? {
        let side: CGFloat = 180
        let rect = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        let crop = working.cropped(to: rect)
        let cropMask = MaskOps.cropped(mask, width: width, rect: rect)
        var tinted = crop
        for i in 0..<(crop.width * crop.height) where cropMask[i] > 0 {
            let p = i * 4
            tinted.pixels[p] = UInt8(Float(tinted.pixels[p]) * 0.45)
            tinted.pixels[p + 1] = UInt8(min(255, Float(tinted.pixels[p + 1]) * 0.45 + 128))
            tinted.pixels[p + 2] = UInt8(min(255, Float(tinted.pixels[p + 2]) * 0.45 + 100))
        }
        return tinted.makeUIImage()
    }

    // MARK: - Draft persistence

    func saveDraft() {
        let id = projectID
        let original = originalData
        let current = working
        let asset = assetIdentifier
        let created = projectCreatedAt
        Task.detached(priority: .utility) {
            ProjectStore.save(id: id, originalData: original, current: current,
                              assetIdentifier: asset, createdAt: created)
        }
    }
}
