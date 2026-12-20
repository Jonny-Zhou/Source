import Foundation
import CoreGraphics
import Vision
import UIKit

/// On-device scene understanding for EraseGo:
/// - Vision foreground instance segmentation → smart tap + candidates +
///   subject protection.
/// - Vision person segmentation → label people, drive shadow handling.
/// - Vision text recognition → text candidates.
/// All system frameworks, zero model weight, nothing leaves the device.
enum Segmentation {

    struct Analysis {
        /// Union of all foreground instances (the protectable subjects).
        var subjectMask: [UInt8] = []
        /// Per-instance masks keyed by Vision instance index.
        var instanceMasks: [Int: [UInt8]] = [:]
        /// Instance indices classified as people.
        var personInstances: Set<Int> = []
        /// Tappable erase candidates.
        var candidates: [EraseCandidate] = []
        /// True when any foreground subject was found.
        var hasSubject: Bool = false
    }

    /// Run the full analysis on a CGImage (possibly downscaled for
    /// speed). Returns masks scaled to `targetWidth`×`targetHeight`.
    static func analyze(cgImage: CGImage, targetWidth: Int, targetHeight: Int) -> Analysis {
        let w = cgImage.width, h = cgImage.height
        var analysis = Analysis()
        analysis.subjectMask = [UInt8](repeating: 0, count: w * h)

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        // Person mask first (labels instances + shadow logic).
        var personMask: [UInt8]?
        let personRequest = VNGeneratePersonSegmentationRequest()
        personRequest.qualityLevel = .balanced
        personRequest.outputPixelFormat = kCVPixelFormatType_OneComponent8
        if (try? handler.perform([personRequest])) != nil,
           let obs = personRequest.results?.first as? VNPixelBufferObservation {
            personMask = maskFromPixelBuffer(obs.pixelBuffer, width: w, height: h, threshold: 127)
        }

        // Foreground instances. Score every instance at buffer
        // resolution first, keep only the 12 largest, then scale up —
        // full-size work per instance was a major heat source.
        var scored: [(index: Int, small: [UInt8], bw: Int, bh: Int, area: Double)] = []
        if #available(iOS 17, *) {
            let fgRequest = VNGenerateForegroundInstanceMaskRequest()
            if (try? handler.perform([fgRequest])) != nil,
               let obs = fgRequest.results?.first as? VNInstanceMaskObservation {
            for index in obs.allInstances {
                guard let buffer = try? obs.generateMaskedImage(
                    ofInstances: IndexSet(integer: index), from: handler,
                    croppedToInstancesExtent: false) else { continue }
                let (small, bw, bh) = smallMaskFromMaskedImage(buffer)
                let area = MaskOps.areaFraction(of: small)
                guard area > 0.0005 else { continue }
                scored.append((index, small, bw, bh, area))
            }
            }
        } else {
            scored = saliencyScored(handler: handler)
        }
        if !scored.isEmpty {
            scored.sort { $0.area > $1.area }
            var personCount = 0
            var objectCount = 0
            for entry in scored.prefix(12) {
                let mask = MaskOps.resized(entry.small, fromWidth: entry.bw, fromHeight: entry.bh,
                                           toWidth: w, toHeight: h)
                analysis.instanceMasks[entry.index] = mask
                analysis.subjectMask = MaskOps.union(analysis.subjectMask, mask)
                let isPerson = personMask.map { overlapFraction(mask, $0) > 0.35 } ?? false
                if isPerson {
                    analysis.personInstances.insert(entry.index)
                    personCount += 1
                    analysis.candidates.append(EraseCandidate(
                        kind: .person, instanceIndex: entry.index, mask: mask,
                        label: "人物 \(personCount)"))
                } else {
                    objectCount += 1
                    analysis.candidates.append(EraseCandidate(
                        kind: .object, instanceIndex: entry.index, mask: mask,
                        label: "物体 \(objectCount)"))
                }
            }
            analysis.hasSubject = !analysis.instanceMasks.isEmpty
        }

        // Fallback: person mask alone still gives protection + a candidate.
        if analysis.instanceMasks.isEmpty, let personMask,
           MaskOps.areaFraction(of: personMask) > 0.0005 {
            analysis.subjectMask = personMask
            analysis.hasSubject = true
            analysis.candidates.append(EraseCandidate(
                kind: .person, instanceIndex: nil, mask: personMask, label: "人物"))
        }

        // Text candidates.
        if let textMask = detectTextMask(cgImage: cgImage, width: w, height: h) {
            analysis.candidates.append(EraseCandidate(
                kind: .text, instanceIndex: nil, mask: textMask, label: "文字"))
        }

        // People first in the chip row (most common erase target).
        analysis.candidates.sort { a, b in
            rank(a.kind) < rank(b.kind)
        }

        // Scale every mask to the working image size.
        if targetWidth != w || targetHeight != h {
            analysis.subjectMask = MaskOps.resized(analysis.subjectMask, fromWidth: w, fromHeight: h,
                                                   toWidth: targetWidth, toHeight: targetHeight)
            for (index, mask) in analysis.instanceMasks {
                analysis.instanceMasks[index] = MaskOps.resized(mask, fromWidth: w, fromHeight: h,
                                                                toWidth: targetWidth, toHeight: targetHeight)
            }
            for i in analysis.candidates.indices {
                analysis.candidates[i].mask = MaskOps.resized(analysis.candidates[i].mask,
                                                              fromWidth: w, fromHeight: h,
                                                              toWidth: targetWidth, toHeight: targetHeight)
            }
        }
        return analysis
    }

    private static func rank(_ kind: CandidateKind) -> Int {
        switch kind {
        case .person: return 0
        case .object: return 1
        case .text: return 2
        }
    }

    /// Instance index containing an image-space point, if any.
    static func instanceAt(point: CGPoint, analysis: Analysis, width: Int, height: Int) -> Int? {
        let x = Int(point.x), y = Int(point.y)
        guard x >= 0, x < width, y >= 0, y < height else { return nil }
        // Smallest containing instance wins (nested objects).
        var best: (index: Int, area: Double)?
        for (index, mask) in analysis.instanceMasks {
            guard mask[y * width + x] > 0 else { continue }
            let area = MaskOps.areaFraction(of: mask)
            if best == nil || area < best!.area {
                best = (index, area)
            }
        }
        return best?.index
    }

    /// Shadow mask for a person instance: the person's dilated footprint
    /// plus dark pixels in the band below/around them. Removing the person
    /// without the shadow leaves a tell-tale ghost (TouchRetouch removes
    /// both), so person candidates erase person + shadow together.
    static func shadowMask(personMask: [UInt8], image: PixelImage) -> [UInt8] {
        let w = image.width, h = image.height
        guard let bbox = MaskOps.boundingBox(of: personMask, width: w, height: h) else {
            return [UInt8](repeating: 0, count: w * h)
        }
        let dilateR = max(4, w / 120)
        let dilated = MaskOps.dilated(personMask, width: w, height: h, radius: dilateR)
        // Search band: dilated footprint extended downward by 35% of the
        // person's height (shadows fall down/sideways from the feet).
        let extend = Int(bbox.height * 0.35)
        let bandTop = Int(bbox.origin.y)
        let bandBottom = min(h - 1, Int(bbox.origin.y + bbox.height) + extend)
        let bandLeft = max(0, Int(bbox.origin.x) - dilateR * 2)
        let bandRight = min(w - 1, Int(bbox.origin.x + bbox.width) + dilateR * 2)

        // Reference brightness: median luminance of the ring just outside
        // the dilated footprint inside the band.
        var ringSamples: [Float] = []
        for y in bandTop...bandBottom {
            for x in bandLeft...bandRight {
                let i = y * w + x
                if dilated[i] == 0 && (x % 4 == 0) && (y % 4 == 0) {
                    ringSamples.append(image.luminance(x: x, y: y))
                }
            }
        }
        guard !ringSamples.isEmpty else { return [UInt8](repeating: 0, count: w * h) }
        ringSamples.sort()
        let reference = ringSamples[ringSamples.count / 2]
        let threshold = reference - 28

        var shadow = [UInt8](repeating: 0, count: w * h)
        for y in bandTop...bandBottom {
            for x in bandLeft...bandRight {
                let i = y * w + x
                if personMask[i] > 0 { continue }
                let inFootprint = dilated[i] > 0
                let belowFeet = y >= Int(bbox.origin.y + bbox.height * 0.55)
                guard inFootprint || belowFeet else { continue }
                if image.luminance(x: x, y: y) < threshold {
                    shadow[i] = 255
                }
            }
        }
        // Clean specks: erode then dilate.
        shadow = MaskOps.dilated(MaskOps.eroded(shadow, width: w, height: h, radius: 2),
                                 width: w, height: h, radius: 3)
        return shadow
    }

    /// Colour-similarity region grow from a tap point (smart-tap fallback
    /// when Vision has no instance there, e.g. signs and bins).
    static func regionGrow(image: PixelImage, seed: CGPoint) -> [UInt8] {
        let w = image.width, h = image.height
        let maxSide = 512
        let scale = Float(maxSide) / Float(max(w, h))
        let small = scale < 1
            ? image.resized(toWidth: max(1, Int(Float(w) * scale)), height: max(1, Int(Float(h) * scale)))
            : image
        let sw = small.width, sh = small.height
        let seedScaleX: CGFloat = CGFloat(sw) / CGFloat(w)
        let seedScaleY: CGFloat = CGFloat(sh) / CGFloat(h)
        let rawX: Int = Int(seed.x * seedScaleX)
        let rawY: Int = Int(seed.y * seedScaleY)
        let sx: Int = min(sw - 1, max(0, rawX))
        let sy: Int = min(sh - 1, max(0, rawY))
        let seedIdx = (sy * sw + sx) * 4
        let sr = Float(small.pixels[seedIdx]), sg = Float(small.pixels[seedIdx + 1]), sb = Float(small.pixels[seedIdx + 2])

        var mask = [UInt8](repeating: 0, count: sw * sh)
        var visited = [Bool](repeating: false, count: sw * sh)
        var stack: [Int] = [sy * sw + sx]
        visited[sy * sw + sx] = true
        let threshold: Float = 42
        let maxArea = sw * sh * 2 / 5
        var count = 0
        while let idx = stack.popLast() {
            let p = idx * 4
            let dr = Float(small.pixels[p]) - sr
            let dg = Float(small.pixels[p + 1]) - sg
            let db = Float(small.pixels[p + 2]) - sb
            let dist = (dr * dr + dg * dg + db * db).squareRoot()
            guard dist <= threshold else { continue }
            mask[idx] = 255
            count += 1
            if count > maxArea { break }
            let x = idx % sw, y = idx / sw
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                guard nx >= 0, nx < sw, ny >= 0, ny < sh else { continue }
                let j = ny * sw + nx
                if !visited[j] {
                    visited[j] = true
                    stack.append(j)
                }
            }
        }
        var full = MaskOps.resized(mask, fromWidth: sw, fromHeight: sh, toWidth: w, toHeight: h)
        full = MaskOps.dilated(full, width: w, height: h, radius: 2)
        return full
    }


    /// iOS 16 fallback for foreground instances: objectness saliency
    /// (available since iOS 13) thresholded and split into connected
    /// components. Coarser than the iOS 17 instance mask, but keeps
    /// smart tap, candidates and subject protection working.
    private static func saliencyScored(handler: VNImageRequestHandler)
        -> [(index: Int, small: [UInt8], bw: Int, bh: Int, area: Double)] {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        guard (try? handler.perform([request])) != nil,
              let obs = request.results?.first as? VNSaliencyImageObservation else { return [] }
        let buffer = obs.pixelBuffer
        let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
        guard bw > 0, bh > 0 else { return [] }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var heat = [Float](repeating: 0, count: bw * bh)
        var peak: Float = 0
        for y in 0..<bh {
            let row = base.advanced(by: y * rowBytes)
            for x in 0..<bw {
                let v: Float
                if format == kCVPixelFormatType_OneComponent32Float {
                    v = row.advanced(by: x * 4).load(as: Float.self)
                } else {
                    v = Float(row.advanced(by: x).load(as: UInt8.self)) / 255
                }
                heat[y * bw + x] = v
                if v > peak { peak = v }
            }
        }
        guard peak > 0.05 else { return [] }
        let cut = peak * 0.45
        var mask = [UInt8](repeating: 0, count: bw * bh)
        for i in heat.indices where heat[i] >= cut { mask[i] = 255 }
        // Connected components (4-neighbour) at buffer resolution.
        var labels = [Int](repeating: -1, count: bw * bh)
        var components: [[Int]] = []
        for start in mask.indices where mask[start] > 0 && labels[start] < 0 {
            var stack = [start]
            labels[start] = components.count
            var pixels: [Int] = []
            while let idx = stack.popLast() {
                pixels.append(idx)
                let x = idx % bw, y = idx / bw
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                    guard nx >= 0, nx < bw, ny >= 0, ny < bh else { continue }
                    let j = ny * bw + nx
                    if mask[j] > 0 && labels[j] < 0 {
                        labels[j] = components.count
                        stack.append(j)
                    }
                }
            }
            components.append(pixels)
        }
        var out: [(index: Int, small: [UInt8], bw: Int, bh: Int, area: Double)] = []
        for (i, pixels) in components.enumerated() {
            let area = Double(pixels.count) / Double(bw * bh)
            guard area > 0.0005 else { continue }
            var small = [UInt8](repeating: 0, count: bw * bh)
            for px in pixels { small[px] = 255 }
            out.append((i, small, bw, bh, area))
        }
        return out
    }

    // MARK: - Private helpers

    private static func detectTextMask(cgImage: CGImage, width w: Int, height h: Int) -> [UInt8]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observations = request.results as? [VNRecognizedTextObservation],
              !observations.isEmpty else { return nil }
        var mask = [UInt8](repeating: 0, count: w * h)
        var found = false
        for obs in observations {
            // Vision boxes are normalised with a bottom-left origin.
            let box = obs.boundingBox
            let x0 = max(0, Int(box.origin.x * CGFloat(w)) - 4)
            let x1 = min(w - 1, Int((box.origin.x + box.width) * CGFloat(w)) + 4)
            let yTop = max(0, Int((1 - box.origin.y - box.height) * CGFloat(h)) - 4)
            let yBottom = min(h - 1, Int((1 - box.origin.y) * CGFloat(h)) + 4)
            guard x1 > x0, yBottom > yTop else { continue }
            found = true
            for y in yTop...yBottom {
                for x in x0...x1 {
                    mask[y * w + x] = 255
                }
            }
        }
        guard found else { return nil }
        return MaskOps.dilated(mask, width: w, height: h, radius: 2)
    }

    private static func overlapFraction(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let n = min(a.count, b.count)
        var aCount = 0, both = 0
        for i in 0..<n where a[i] > 0 {
            aCount += 1
            if b[i] > 0 { both += 1 }
        }
        guard aCount > 0 else { return 0 }
        return Double(both) / Double(aCount)
    }

    /// Mask from a `generateMaskedImage` buffer at buffer resolution:
    /// instance pixels are opaque, everything else transparent — the
    /// alpha channel is the mask.
    static func smallMaskFromMaskedImage(_ buffer: CVPixelBuffer) -> (mask: [UInt8], width: Int, height: Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bw = CVPixelBufferGetWidth(buffer)
        let bh = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return ([UInt8](repeating: 0, count: bw * bh), bw, bh)
        }
        var small = [UInt8](repeating: 0, count: bw * bh)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<bh {
            let row = ptr + y * bytesPerRow
            for x in 0..<bw {
                let alpha: UInt8
                switch format {
                case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA:
                    alpha = row[x * 4 + 3]
                case kCVPixelFormatType_32ARGB:
                    alpha = row[x * 4]
                default:
                    alpha = row[x]
                }
                small[y * bw + x] = alpha > 127 ? 255 : 0
            }
        }
        return (small, bw, bh)
    }

    static func maskFromMaskedImage(_ buffer: CVPixelBuffer, width w: Int, height h: Int) -> [UInt8] {
        let (small, bw, bh) = smallMaskFromMaskedImage(buffer)
        return MaskOps.resized(small, fromWidth: bw, fromHeight: bh, toWidth: w, toHeight: h)
    }

    /// Convert a Vision mask pixel buffer (any common format) to a
    /// full-size 0/255 mask.
    static func maskFromPixelBuffer(_ buffer: CVPixelBuffer, width w: Int, height h: Int,
                                    threshold: UInt8) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bw = CVPixelBufferGetWidth(buffer)
        let bh = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return [UInt8](repeating: 0, count: w * h)
        }
        var small = [UInt8](repeating: 0, count: bw * bh)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<bh {
            let row = ptr + y * bytesPerRow
            for x in 0..<bw {
                let v: UInt8
                switch format {
                case kCVPixelFormatType_OneComponent8:
                    v = row[x]
                case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA, kCVPixelFormatType_32ARGB:
                    v = row[x * 4 + 3] > 0 ? row[x * 4 + 3] : row[x * 4]
                default:
                    v = row[x]
                }
                small[y * bw + x] = v > threshold ? 255 : 0
            }
        }
        return MaskOps.resized(small, fromWidth: bw, fromHeight: bh, toWidth: w, toHeight: h)
    }
}
