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

    // Selection
    @Published private(set) var mask: [UInt8]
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
    @Published var loupePoint: CGPoint?
    @Published var brushRingPoint: CGPoint?

    // Smart-tap confirmation (protect subject)
    @Published var pendingSmartInstance: Int?
    @Published var showSmartConfirm = false

    // Processing
    @Published private(set) var processing = false
    @Published var statusMessage: String?

    private var overlayThrottle = Date.distantPast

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
        self.displayImage = start.makeUIImage()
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

    func runAnalysis() {
        guard analysis == nil, !analyzing else { return }
        analyzing = true
        let cg = pristine.makeCGImage()
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let cg else {
                await MainActor.run { self?.analyzing = false }
                return
            }
            let result = Segmentation.analyze(cgImage: cg)
            await MainActor.run {
                guard let self else { return }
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
        var m = candidate.mask
        if candidate.kind == .person {
            let shadow = Segmentation.shadowMask(personMask: candidate.mask, image: working)
            m = MaskOps.union(m, shadow)
        }
        if let index = candidate.instanceIndex {
            unprotectedInstances.insert(index)
        }
        if candidate.kind == .text { textUnprotected = true }
        mask = m
        selectedCandidateID = candidate.id
        refreshSelectionState()
        statusMessage = "已选中\(candidate.label)，点 AI 消除"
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
        var combined = m
        if analysis.personInstances.contains(index) {
            let shadow = Segmentation.shadowMask(personMask: m, image: working)
            combined = MaskOps.union(combined, shadow)
        }
        mask = MaskOps.union(mask, combined)
        refreshSelectionState()
        statusMessage = "已选中，点 AI 消除"
    }

    private func applyRegionGrow(at point: CGPoint) {
        let grown = Segmentation.regionGrow(image: working, seed: point)
        mask = MaskOps.union(mask, grown)
        refreshSelectionState()
        statusMessage = "已选中，点 AI 消除"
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
        strokePoints.append(point)
        switch tool {
        case .brush, .eraser, .line:
            if let last = lastStrokePoint {
                stampSegment(from: last, to: point, erase: tool == .eraser)
            }
        case .stamp:
            if stampDelta != nil { stampClone(at: point) }
        case .lasso, .smart, .quickRepair:
            break
        }
        lastStrokePoint = point
        updateLoupe(point)
    }

    func endStroke() {
        switch tool {
        case .lasso:
            if strokePoints.count >= 3 {
                fillLasso(points: strokePoints)
            }
        case .line:
            growLineSelection()
        case .stamp:
            if stampDelta != nil {
                stampDelta = nil
                saveDraft()
            }
        default:
            break
        }
        strokePoints = []
        lastStrokePoint = nil
        loupePoint = nil
        brushRingPoint = nil
        refreshSelectionState(force: true)
    }

    func cancelStroke() {
        if let snapshot = strokeMaskSnapshot {
            mask = snapshot
        }
        strokePoints = []
        loupePoint = nil
        brushRingPoint = nil
        refreshSelectionState(force: true)
    }

    private func updateLoupe(_ point: CGPoint) {
        loupePoint = point
        brushRingPoint = point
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
        var blocked = false
        for y in max(0, cy - r)...min(height - 1, cy + r) {
            for x in max(0, cx - r)...min(width - 1, cx + r) {
                let dx = x - cx, dy = y - cy
                guard dx * dx + dy * dy <= r * r else { continue }
                let i = y * width + x
                if value == 255, let protect, protect[i] > 0 {
                    blocked = true
                    continue
                }
                mask[i] = value
            }
        }
        if blocked {
            // Light haptic when the brush hits a protected subject.
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func fillLasso(points: [CGPoint]) {
        guard let bbox = pointsBBox(points) else { return }
        let protect = protectSubject ? effectiveProtectMask : nil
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
                        if let protect, protect[i] > 0 { continue }
                        mask[i] = 255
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
    /// line pixels so the whole wire/rail is captured.
    private func growLineSelection() {
        guard let bbox = MaskOps.boundingBox(of: mask, width: width, height: height) else { return }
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
        guard !samples.isEmpty else { return }
        samples.sort()
        let median = samples[samples.count / 2]
        let threshold = median - 18
        let protect = protectSubject ? effectiveProtectMask : nil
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
        displayImage = next.makeUIImage()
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
        pushUndo()
        runErase(mask: mask, tier: tier)
    }

    private func runErase(mask eraseMask: [UInt8], tier: QualityTier) {
        processing = true
        statusMessage = "正在消除…"
        let image = working
        let protect = effectiveProtectMask
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = InpaintEngine.erase(image: image, mask: eraseMask,
                                             protectMask: protect, tier: tier)
            await MainActor.run {
                guard let self else { return }
                self.working = result
                self.displayImage = result.makeUIImage()
                self.mask = [UInt8](repeating: 0, count: self.width * self.height)
                self.selectedCandidateID = nil
                self.processing = false
                self.statusMessage = "消除完成"
                self.refreshSelectionState(force: true)
                self.saveDraft()
            }
        }
    }

    func clearSelection() {
        mask = [UInt8](repeating: 0, count: width * height)
        selectedCandidateID = nil
        refreshSelectionState(force: true)
    }

    /// Grow/shrink the current selection (edge tuning slider).
    func adjustSelection(by delta: Int) {
        guard delta != 0 else { return }
        if delta > 0 {
            mask = MaskOps.dilated(mask, width: width, height: height, radius: delta)
        } else {
            mask = MaskOps.eroded(mask, width: width, height: height, radius: -delta)
        }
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
        if !force && now.timeIntervalSince(overlayThrottle) < 0.05 { return }
        overlayThrottle = now
        hasSelection = mask.contains { $0 > 0 }
        overlayImage = makeOverlayImage()
    }

    private func makeOverlayImage() -> UIImage? {
        let maxSide = 1024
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
    func loupeImage(around point: CGPoint) -> UIImage? {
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
