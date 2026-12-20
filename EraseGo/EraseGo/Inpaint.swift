import Foundation
import CoreGraphics
import CoreML

/// Local inpainting engines. Everything runs on-device:
/// - MI-GAN 512 (CoreML, MIT) is the main fill for objects/people/text.
/// - Telea fast-marching handles small/thin masks instantly.
/// The engines only ever rewrite masked pixels; compositing is feathered
/// and protected-subject pixels are pasted back verbatim.
/// Thread-safe cancellation flag for a running erase.
final class EraseCancellation {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }
}

enum InpaintEngine {

    // MARK: - Public entry

    /// Erase `mask` from `image`. `protectMask` pixels (when non-empty) are
    /// guaranteed to survive unchanged. Returns the filled image.
    static func erase(image: PixelImage, mask: [UInt8], protectMask: [UInt8],
                      tier: QualityTier,
                      cancellation: EraseCancellation? = nil) -> PixelImage {
        let w = image.width, h = image.height
        guard mask.count == w * h, MaskOps.boundingBox(of: mask, width: w, height: h) != nil else {
            return image
        }
        // Effective mask: never touch protected pixels; grow a few pixels
        // so object fringes/shadows are covered (TouchRetouch practice).
        var effective = mask
        if protectMask.count == w * h {
            effective = MaskOps.subtract(effective, protectMask)
        }
        let grow = max(2, min(6, w / 600))
        effective = MaskOps.dilated(effective, width: w, height: h, radius: grow)
        if protectMask.count == w * h {
            effective = MaskOps.subtract(effective, MaskOps.eroded(protectMask, width: w, height: h, radius: 1))
        }
        guard MaskOps.boundingBox(of: effective, width: w, height: h) != nil else { return image }

        let fraction = MaskOps.areaFraction(of: effective)
        let useTelea: Bool
        switch tier {
        case .auto: useTelea = fraction < 0.015
        case .fast: useTelea = fraction < 0.03
        case .high: useTelea = false
        }

        if cancellation?.isCancelled == true { return image }
        var result: PixelImage
        if useTelea {
            result = teleaFill(image: image, mask: effective)
        } else if let ai = MIGAN.shared.fill(image: image, mask: effective,
                                             highQuality: tier == .high,
                                             cancellation: cancellation),
                  fillLooksPlausible(original: image, filled: ai, mask: effective) {
            result = ai
        } else {
            // Model unavailable (should not happen): fall back so the
            // feature still works instead of failing closed.
            result = teleaFill(image: image, mask: effective)
        }

        // Paste protected pixels back verbatim — protection is absolute.
        if protectMask.count == w * h {
            for i in 0..<(w * h) where protectMask[i] > 0 {
                let p = i * 4
                result.pixels[p] = image.pixels[p]
                result.pixels[p + 1] = image.pixels[p + 1]
                result.pixels[p + 2] = image.pixels[p + 2]
                result.pixels[p + 3] = image.pixels[p + 3]
            }
        }
        return result
    }

    /// Sanity gate for AI fills: a healthy fill continues the
    /// surrounding colours, so mean channel spread (max-min) inside
    /// the hole stays in line with the border ring. Saturated
    /// garbage (the 1.0.3 green-blotch failure) has hole spread
    /// far above the border's. Implausible fills fall back to Telea.
    static func fillLooksPlausible(original: PixelImage, filled: PixelImage,
                                   mask: [UInt8]) -> Bool {
        let w = original.width, h = original.height
        guard filled.width == w, filled.height == h, mask.count == w * h,
              let bbox = MaskOps.boundingBox(of: mask, width: w, height: h) else {
            return false
        }
        let ring = MaskOps.dilated(mask, width: w, height: h, radius: max(4, w / 300))
        var holeSum = 0.0, holeCount = 0
        var ringSum = 0.0, ringCount = 0
        let x0 = max(0, Int(bbox.minX) - w / 150 - 4), x1 = min(w - 1, Int(bbox.maxX) + w / 150 + 4)
        let y0 = max(0, Int(bbox.minY) - h / 150 - 4), y1 = min(h - 1, Int(bbox.maxY) + h / 150 + 4)
        let step = max(1, (x1 - x0) / 200)
        for y in stride(from: y0, through: y1, by: step) {
            for x in stride(from: x0, through: x1, by: step) {
                let i = y * w + x
                let p = i * 4
                if mask[i] > 0 {
                    let r = Int(filled.pixels[p]), g = Int(filled.pixels[p + 1]), b = Int(filled.pixels[p + 2])
                    holeSum += Double(max(r, g, b) - min(r, g, b))
                    holeCount += 1
                } else if ring[i] > 0 {
                    let r = Int(original.pixels[p]), g = Int(original.pixels[p + 1]), b = Int(original.pixels[p + 2])
                    ringSum += Double(max(r, g, b) - min(r, g, b))
                    ringCount += 1
                }
            }
        }
        guard holeCount > 0, ringCount > 0 else { return true }
        let holeSpread = holeSum / Double(holeCount)
        let ringSpread = ringSum / Double(ringCount)
        return holeSpread <= max(48, ringSpread * 3 + 24)
    }

    // MARK: - Telea fast-marching inpainting

    /// Telea (2004) inpainting on the mask's crop region. The region is
    /// capped for speed; thin/small masks (its use case) stay full-res.
    static func teleaFill(image: PixelImage, mask: [UInt8]) -> PixelImage {
        let w = image.width, h = image.height
        guard let bbox = MaskOps.boundingBox(of: mask, width: w, height: h) else { return image }
        let margin: CGFloat = 24
        var rect = bbox.insetBy(dx: -margin, dy: -margin)
        rect.origin.x = max(0, rect.origin.x)
        rect.origin.y = max(0, rect.origin.y)
        rect.size.width = min(CGFloat(w) - rect.origin.x, rect.width)
        rect.size.height = min(CGFloat(h) - rect.origin.y, rect.height)

        var crop = image.cropped(to: rect)
        var cropMask = MaskOps.cropped(mask, width: w, rect: rect)
        let maxSide = 900
        var scaleBack = false
        if crop.width > maxSide || crop.height > maxSide {
            let s = Float(maxSide) / Float(max(crop.width, crop.height))
            let nw = max(1, Int(Float(crop.width) * s))
            let nh = max(1, Int(Float(crop.height) * s))
            cropMask = MaskOps.resized(cropMask, fromWidth: crop.width, fromHeight: crop.height,
                                       toWidth: nw, toHeight: nh)
            crop = crop.resized(toWidth: nw, height: nh)
            scaleBack = true
        }

        let filled = teleaCore(image: crop, mask: cropMask)

        var result = image
        if scaleBack {
            let targetW = Int(rect.width), targetH = Int(rect.height)
            let up = filled.resized(toWidth: targetW, height: targetH)
            let regionMask = MaskOps.cropped(mask, width: w, rect: rect)
            let alpha = MaskOps.featheredAlpha(regionMask, width: targetW, height: targetH, radius: 2)
            blend(into: &result, patch: up, atX: Int(rect.origin.x), atY: Int(rect.origin.y), alpha: alpha)
        } else {
            let alpha = MaskOps.featheredAlpha(cropMask, width: crop.width, height: crop.height, radius: 2)
            blend(into: &result, patch: filled, atX: Int(rect.origin.x), atY: Int(rect.origin.y), alpha: alpha)
        }
        return result
    }

    private static func blend(into image: inout PixelImage, patch: PixelImage,
                              atX ox: Int, atY oy: Int, alpha: [UInt8]) {
        for y in 0..<patch.height {
            let dy = oy + y
            guard dy >= 0, dy < image.height else { continue }
            for x in 0..<patch.width {
                let dx = ox + x
                guard dx >= 0, dx < image.width else { continue }
                let a = Float(alpha[y * patch.width + x]) / 255.0
                if a <= 0 { continue }
                let sp = (y * patch.width + x) * 4
                let dp = (dy * image.width + dx) * 4
                for c in 0..<3 {
                    let v = Float(patch.pixels[sp + c]) * a + Float(image.pixels[dp + c]) * (1 - a)
                    image.pixels[dp + c] = UInt8(min(255, max(0, v.rounded())))
                }
            }
        }
    }

    /// Core Telea pass. state: 0 = to fill, 1 = in band, 2 = known/done.
    private static func teleaCore(image: PixelImage, mask: [UInt8]) -> PixelImage {
        let w = image.width, h = image.height
        let n = w * h
        var out = image
        var state = [UInt8](repeating: 2, count: n)
        // Known pixels sit at T = 0 (mask boundary); mask pixels start far.
        var dist = [Float](repeating: 0, count: n)
        for i in 0..<n where mask[i] > 0 {
            state[i] = 0
            dist[i] = Float.greatestFiniteMagnitude
        }

        // Binary heap of (dist, index).
        var heapD: [Float] = []
        var heapI: [Int] = []
        func heapPush(_ d: Float, _ i: Int) {
            heapD.append(d); heapI.append(i)
            var c = heapD.count - 1
            while c > 0 {
                let p = (c - 1) / 2
                if heapD[p] <= heapD[c] { break }
                heapD.swapAt(p, c); heapI.swapAt(p, c)
                c = p
            }
        }
        func heapPop() -> (Float, Int)? {
            guard !heapD.isEmpty else { return nil }
            let topD = heapD[0], topI = heapI[0]
            let lastD = heapD.removeLast(), lastI = heapI.removeLast()
            if !heapD.isEmpty {
                heapD[0] = lastD; heapI[0] = lastI
                var c = 0
                while true {
                    let l = c * 2 + 1, r = l + 1
                    var smallest = c
                    if l < heapD.count && heapD[l] < heapD[smallest] { smallest = l }
                    if r < heapD.count && heapD[r] < heapD[smallest] { smallest = r }
                    if smallest == c { break }
                    heapD.swapAt(c, smallest); heapI.swapAt(c, smallest)
                    c = smallest
                }
            }
            return (topD, topI)
        }

        func solveEikonal(x: Int, y: Int) -> Float {
            // |grad T| = 1 from known neighbours.
            var tx = Float.greatestFiniteMagnitude
            var ty = Float.greatestFiniteMagnitude
            if x > 0 && state[y * w + x - 1] == 2 { tx = min(tx, dist[y * w + x - 1]) }
            if x < w - 1 && state[y * w + x + 1] == 2 { tx = min(tx, dist[y * w + x + 1]) }
            if y > 0 && state[(y - 1) * w + x] == 2 { ty = min(ty, dist[(y - 1) * w + x]) }
            if y < h - 1 && state[(y + 1) * w + x] == 2 { ty = min(ty, dist[(y + 1) * w + x]) }
            if tx == .greatestFiniteMagnitude && ty == .greatestFiniteMagnitude {
                return .greatestFiniteMagnitude
            }
            if tx == .greatestFiniteMagnitude { return ty + 1 }
            if ty == .greatestFiniteMagnitude { return tx + 1 }
            let d = abs(tx - ty)
            if d >= 1 { return min(tx, ty) + 1 }
            return (tx + ty + (2 - d * d).squareRoot()) / 2
        }

        // Seed the band: mask pixels touching known pixels.
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                guard state[i] == 0 else { continue }
                let touchesKnown = (x > 0 && state[i - 1] == 2) || (x < w - 1 && state[i + 1] == 2)
                    || (y > 0 && state[i - w] == 2) || (y < h - 1 && state[i + w] == 2)
                if touchesKnown {
                    state[i] = 1
                    dist[i] = solveEikonal(x: x, y: y)
                    heapPush(dist[i], i)
                }
            }
        }

        let radius = 3
        while let (_, idx) = heapPop() {
            if state[idx] == 2 { continue }
            state[idx] = 2
            let x = idx % w, y = idx / w

            // Inpaint this pixel from known neighbours (Telea weights).
            // Gradient of T at the pixel (isophote direction).
            var gx: Float = 0, gy: Float = 0
            if x > 0 && x < w - 1 { gx = dist[idx + 1] - dist[idx - 1] }
            if y > 0 && y < h - 1 { gy = dist[idx + w] - dist[idx - w] }
            let glen = (gx * gx + gy * gy).squareRoot()
            var sumW: Float = 0
            var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0
            let x0 = max(0, x - radius), x1 = min(w - 1, x + radius)
            let y0 = max(0, y - radius), y1 = min(h - 1, y + radius)
            for yy in y0...y1 {
                for xx in x0...x1 {
                    let j = yy * w + xx
                    guard state[j] == 2, j != idx else { continue }
                    let dx = Float(x - xx), dy = Float(y - yy)
                    let d2 = dx * dx + dy * dy
                    if d2 == 0 { continue }
                    let dst = 1.0 / d2
                    var dir: Float = 1
                    if glen > 0.0001 {
                        dir = abs((dx * gx + dy * gy) / (d2.squareRoot() * glen))
                        if dir < 0.0001 { dir = 0.0001 }
                    }
                    let lev = 1.0 / (1.0 + abs(dist[idx] - dist[j]))
                    let weight = dir * dst * lev
                    sumW += weight
                    sumR += weight * Float(out.pixels[j * 4])
                    sumG += weight * Float(out.pixels[j * 4 + 1])
                    sumB += weight * Float(out.pixels[j * 4 + 2])
                }
            }
            if sumW > 0 {
                out.pixels[idx * 4] = UInt8(min(255, max(0, (sumR / sumW).rounded())))
                out.pixels[idx * 4 + 1] = UInt8(min(255, max(0, (sumG / sumW).rounded())))
                out.pixels[idx * 4 + 2] = UInt8(min(255, max(0, (sumB / sumW).rounded())))
            }

            // Grow the band.
            let neighbours = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
            for (nx, ny) in neighbours where nx >= 0 && nx < w && ny >= 0 && ny < h {
                let j = ny * w + nx
                if state[j] == 0 {
                    state[j] = 1
                    dist[j] = solveEikonal(x: nx, y: ny)
                    heapPush(dist[j], j)
                } else if state[j] == 1 {
                    let nd = solveEikonal(x: nx, y: ny)
                    if nd < dist[j] {
                        dist[j] = nd
                        heapPush(nd, j)
                    }
                }
            }
        }
        return out
    }
}

// MARK: - MI-GAN CoreML runner

/// MI-GAN 512 Places2 (Picsart AI Research, MIT). Inputs: `image`
/// 1×3×512×512 in 0…255, `mask` 1×1×512×512 (255 = keep); output
/// `result` 1×3×512×512 in 0…255. The .mlpackage ships in the bundle
/// and is compiled once on first use.
final class MIGAN {
    static let shared = MIGAN()
    private var model: MLModel?
    private var loadAttempted = false
    private let lock = NSLock()

    var isAvailable: Bool {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return model != nil
    }

    /// Compile/load the model on a background queue (idempotent).
    /// Called when the editor opens so first-use compile never
    /// stalls an interaction.
    func preloadAsync() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.loadIfNeeded()
            self.lock.unlock()
        }
    }

    private func loadIfNeeded() {
        guard !loadAttempted else { return }
        loadAttempted = true
        let config = MLModelConfiguration()
        // CPU+GPU only: the previous .all (ANE) path produced
        // saturated garbage fills on device while the same graph
        // verified correct numerically off-device. The model is
        // also rebuilt fp32 (see MIGAN512.mlpackage provenance).
        config.computeUnits = .cpuAndGPU
        if let url = Bundle.main.url(forResource: "MIGAN512", withExtension: "mlmodelc") {
            model = try? MLModel(contentsOf: url, configuration: config)
            if model != nil { return }
        }
        guard let packageURL = Bundle.main.url(forResource: "MIGAN512", withExtension: "mlpackage") else {
            return
        }
        // Compile once and cache the compiled model in Application Support.
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let cacheDir = support?.appendingPathComponent("EraseGo/Models", isDirectory: true)
        if let cacheDir {
            try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            // v2: model rebuilt fp32 in 1.0.4 — never reuse a
            // compiled cache from the previous model file.
            let cached = cacheDir.appendingPathComponent("MIGAN512-v2.mlmodelc")
            if fm.fileExists(atPath: cached.path) {
                model = try? MLModel(contentsOf: cached, configuration: config)
                if model != nil { return }
            }
            if let compiled = try? MLModel.compileModel(at: packageURL) {
                try? fm.removeItem(at: cached)
                if (try? fm.copyItem(at: compiled, to: cached)) != nil {
                    model = try? MLModel(contentsOf: cached, configuration: config)
                    if model != nil { return }
                }
                model = try? MLModel(contentsOf: compiled, configuration: config)
                return
            }
        }
        if let compiled = try? MLModel.compileModel(at: packageURL) {
            model = try? MLModel(contentsOf: compiled, configuration: config)
        }
    }

    /// Fill the mask with MI-GAN. Crops a square context around the mask,
    /// runs the 512 model, and feather-composites at full resolution.
    func fill(image: PixelImage, mask: [UInt8], highQuality: Bool,
              cancellation: EraseCancellation? = nil) -> PixelImage? {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        guard let model else { return nil }
        if cancellation?.isCancelled == true { return nil }
        let w = image.width, h = image.height
        guard let bbox = MaskOps.boundingBox(of: mask, width: w, height: h) else { return image }

        var current = image
        var currentMask = mask
        let passes = highQuality ? 2 : 1
        for pass in 0..<passes {
            if cancellation?.isCancelled == true { return pass == 0 ? nil : current }
            guard let passBBox = MaskOps.boundingBox(of: currentMask, width: w, height: h) else { break }
            // Square crop with context around the hole.
            let contextFactor: CGFloat = highQuality ? 1.0 : 0.75
            let side = max(passBBox.width, passBBox.height) * (1 + contextFactor)
            let cx = passBBox.midX, cy = passBBox.midY
            var rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
            rect.origin.x = min(max(0, rect.origin.x), max(0, CGFloat(w) - rect.width))
            rect.origin.y = min(max(0, rect.origin.y), max(0, CGFloat(h) - rect.height))
            rect.size.width = min(rect.width, CGFloat(w))
            rect.size.height = min(rect.height, CGFloat(h))
            rect.origin.x = max(0, min(rect.origin.x, CGFloat(w) - rect.width))
            rect.origin.y = max(0, min(rect.origin.y, CGFloat(h) - rect.height))
            // Integer rect: PixelImage.cropped and MaskOps.cropped
            // must agree on size, or the mask shears against the
            // image (fractional origins could differ by a pixel).
            rect = CGRect(x: rect.origin.x.rounded(.down),
                          y: rect.origin.y.rounded(.down),
                          width: rect.width.rounded(),
                          height: rect.height.rounded())
            rect.size.width = min(rect.width, CGFloat(w) - rect.origin.x)
            rect.size.height = min(rect.height, CGFloat(h) - rect.origin.y)

            let crop = current.cropped(to: rect)
            let cropMask = MaskOps.cropped(currentMask, width: w, rect: rect)
            guard let filled512 = predict(model: model, image: crop, mask: cropMask) else {
                return pass == 0 ? nil : current
            }
            let filled = filled512.resized(toWidth: crop.width, height: crop.height)
            let feather = max(2, crop.width / 256)
            let alpha = MaskOps.featheredAlpha(cropMask, width: crop.width, height: crop.height, radius: feather)
            var next = current
            InpaintEngine.blendPublic(into: &next, patch: filled,
                                      atX: Int(rect.origin.x), atY: Int(rect.origin.y), alpha: alpha)
            current = next
            if pass == 0 && passes > 1 {
                // Second pass cleans the seam band around the first fill.
                let dilated = MaskOps.dilated(mask, width: w, height: h, radius: max(3, w / 400))
                let eroded = MaskOps.eroded(mask, width: w, height: h, radius: max(2, w / 600))
                var band = dilated
                for i in 0..<band.count where eroded[i] > 0 { band[i] = 0 }
                currentMask = band
            }
        }
        _ = bbox
        return current
    }

    private func predict(model: MLModel, image: PixelImage, mask: [UInt8]) -> PixelImage? {
        let size = 512
        let resized = image.resized(toWidth: size, height: size)
        let resizedMask = MaskOps.resized(mask, fromWidth: image.width, fromHeight: image.height,
                                          toWidth: size, toHeight: size)
        guard let imageArray = makeArray(shape: [1, 3, size, size], model: model, feature: "image"),
              let maskArray = makeArray(shape: [1, 1, size, size], model: model, feature: "mask") else {
            return nil
        }
        // image: CHW, 0…255. mask: 255 = keep, 0 = hole.
        // Direct data-pointer writes: the NSNumber subscript path
        // allocated ~1M NSNumbers per prediction.
        fillCHW(imageArray, pixels: resized.pixels, size: size)
        fillMask(maskArray, mask: resizedMask, size: size)
        let provider = try? MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(multiArray: imageArray),
            "mask": MLFeatureValue(multiArray: maskArray),
        ])
        guard let provider, let output = try? model.prediction(from: provider),
              let result = output.featureValue(for: "result")?.multiArrayValue else {
            return nil
        }
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        readCHW(result, into: &pixels, size: size)
        return PixelImage(width: size, height: size, pixels: pixels)
    }

    private func makeArray(shape: [Int], model: MLModel, feature: String) -> MLMultiArray? {
        let dataType = model.modelDescription.inputDescriptionsByName[feature]?.multiArrayConstraint?.dataType ?? .float32
        return try? MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: dataType)
    }

    /// Stride-aware element offset for a 4-D NCHW index.
    private func offset(_ array: MLMultiArray, c: Int, y: Int, x: Int) -> Int {
        let s = array.strides
        return c * s[1].intValue + y * s[2].intValue + x * s[3].intValue
    }

    private func fillCHW(_ array: MLMultiArray, pixels: [UInt8], size: Int) {
        let plane = size * size
        switch array.dataType {
        case .float32:
            let ptr = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
            for i in 0..<plane {
                let p = i * 4
                ptr[offset(array, c: 0, y: i / size, x: i % size)] = Float(pixels[p])
                ptr[offset(array, c: 1, y: i / size, x: i % size)] = Float(pixels[p + 1])
                ptr[offset(array, c: 2, y: i / size, x: i % size)] = Float(pixels[p + 2])
            }
        case .float16:
            let ptr = array.dataPointer.bindMemory(to: UInt16.self, capacity: array.count)
            for i in 0..<plane {
                let p = i * 4
                ptr[offset(array, c: 0, y: i / size, x: i % size)] = Float16(Float(pixels[p])).bitPattern
                ptr[offset(array, c: 1, y: i / size, x: i % size)] = Float16(Float(pixels[p + 1])).bitPattern
                ptr[offset(array, c: 2, y: i / size, x: i % size)] = Float16(Float(pixels[p + 2])).bitPattern
            }
        case .int32:
            let ptr = array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)
            for i in 0..<plane {
                let p = i * 4
                ptr[offset(array, c: 0, y: i / size, x: i % size)] = Int32(pixels[p])
                ptr[offset(array, c: 1, y: i / size, x: i % size)] = Int32(pixels[p + 1])
                ptr[offset(array, c: 2, y: i / size, x: i % size)] = Int32(pixels[p + 2])
            }
        default:
            for i in 0..<plane {
                let p = i * 4
                let y = i / size, x = i % size
                array[[NSNumber(value: 0), NSNumber(value: 0), NSNumber(value: y), NSNumber(value: x)]] = NSNumber(value: Float(pixels[p]))
                array[[NSNumber(value: 0), NSNumber(value: 1), NSNumber(value: y), NSNumber(value: x)]] = NSNumber(value: Float(pixels[p + 1]))
                array[[NSNumber(value: 0), NSNumber(value: 2), NSNumber(value: y), NSNumber(value: x)]] = NSNumber(value: Float(pixels[p + 2]))
            }
        }
    }

    private func fillMask(_ array: MLMultiArray, mask: [UInt8], size: Int) {
        let plane = size * size
        switch array.dataType {
        case .float32:
            let ptr = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
            for i in 0..<plane {
                ptr[offset(array, c: 0, y: i / size, x: i % size)] = mask[i] > 0 ? 0 : 255
            }
        case .float16:
            let ptr = array.dataPointer.bindMemory(to: UInt16.self, capacity: array.count)
            for i in 0..<plane {
                ptr[offset(array, c: 0, y: i / size, x: i % size)] = Float16(mask[i] > 0 ? Float(0) : Float(255)).bitPattern
            }
        case .int32:
            let ptr = array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)
            for i in 0..<plane {
                ptr[offset(array, c: 0, y: i / size, x: i % size)] = mask[i] > 0 ? 0 : 255
            }
        default:
            for i in 0..<plane {
                array[[NSNumber(value: 0), NSNumber(value: 0), NSNumber(value: i / size), NSNumber(value: i % size)]] = NSNumber(value: mask[i] > 0 ? Float(0) : Float(255))
            }
        }
    }

    private func readCHW(_ array: MLMultiArray, into pixels: inout [UInt8], size: Int) {
        let plane = size * size
        switch array.dataType {
        case .float32:
            let ptr = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
            for i in 0..<plane {
                let p = i * 4, y = i / size, x = i % size
                pixels[p] = clampByte(ptr[offset(array, c: 0, y: y, x: x)])
                pixels[p + 1] = clampByte(ptr[offset(array, c: 1, y: y, x: x)])
                pixels[p + 2] = clampByte(ptr[offset(array, c: 2, y: y, x: x)])
            }
        case .float16:
            let ptr = array.dataPointer.bindMemory(to: UInt16.self, capacity: array.count)
            for i in 0..<plane {
                let p = i * 4, y = i / size, x = i % size
                pixels[p] = clampByte(Float(Float16(bitPattern: ptr[offset(array, c: 0, y: y, x: x)])))
                pixels[p + 1] = clampByte(Float(Float16(bitPattern: ptr[offset(array, c: 1, y: y, x: x)])))
                pixels[p + 2] = clampByte(Float(Float16(bitPattern: ptr[offset(array, c: 2, y: y, x: x)])))
            }
        case .int32:
            let ptr = array.dataPointer.bindMemory(to: Int32.self, capacity: array.count)
            for i in 0..<plane {
                let p = i * 4, y = i / size, x = i % size
                pixels[p] = clampByte(Float(ptr[offset(array, c: 0, y: y, x: x)]))
                pixels[p + 1] = clampByte(Float(ptr[offset(array, c: 1, y: y, x: x)]))
                pixels[p + 2] = clampByte(Float(ptr[offset(array, c: 2, y: y, x: x)]))
            }
        default:
            for i in 0..<plane {
                let p = i * 4, y = i / size, x = i % size
                pixels[p] = clampByte(array[[NSNumber(value: 0), NSNumber(value: 0), NSNumber(value: y), NSNumber(value: x)]].floatValue)
                pixels[p + 1] = clampByte(array[[NSNumber(value: 0), NSNumber(value: 1), NSNumber(value: y), NSNumber(value: x)]].floatValue)
                pixels[p + 2] = clampByte(array[[NSNumber(value: 0), NSNumber(value: 2), NSNumber(value: y), NSNumber(value: x)]].floatValue)
            }
        }
    }

    private func clampByte(_ v: Float) -> UInt8 {
        UInt8(min(255, max(0, v.rounded())))
    }
}

extension InpaintEngine {
    /// Shared blend used by the MI-GAN compositor.
    static func blendPublic(into image: inout PixelImage, patch: PixelImage,
                            atX ox: Int, atY oy: Int, alpha: [UInt8]) {
        blend(into: &image, patch: patch, atX: ox, atY: oy, alpha: alpha)
    }
}
