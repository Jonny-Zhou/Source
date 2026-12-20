import Foundation
import CoreGraphics
import UIKit

/// RGBA pixel buffer helpers. All erase math runs on these buffers so the
/// engines stay testable and independent of UIKit rendering paths.
struct PixelImage {
    var width: Int
    var height: Int
    /// RGBA, row-major, 4 bytes per pixel.
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Un-premultiply so erase math works on straight colors.
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = buffer[i + 3]
            if a > 0 && a < 255 {
                let af = Float(a) / 255.0
                buffer[i] = UInt8(min(255, Float(buffer[i]) / af))
                buffer[i + 1] = UInt8(min(255, Float(buffer[i + 1]) / af))
                buffer[i + 2] = UInt8(min(255, Float(buffer[i + 2]) / af))
            }
        }
        self.init(width: w, height: h, pixels: buffer)
    }

    /// True when every alpha byte is 255 (fast early-exit scan).
    var isOpaque: Bool {
        pixels.withUnsafeBufferPointer { buf in
            var i = 3
            while i < buf.count {
                if buf[i] != 255 { return false }
                i += 4
            }
            return true
        }
    }

    func makeCGImage() -> CGImage? {
        var buffer = pixels
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        // Photos are fully opaque: skip the premultiply pass entirely
        // (it was a full-frame loop on every display refresh).
        if !isOpaque {
            for i in stride(from: 0, to: buffer.count, by: 4) {
                let a = buffer[i + 3]
                if a > 0 && a < 255 {
                    let af = Float(a) / 255.0
                    buffer[i] = UInt8(Float(buffer[i]) * af)
                    buffer[i + 1] = UInt8(Float(buffer[i + 1]) * af)
                    buffer[i + 2] = UInt8(Float(buffer[i + 2]) * af)
                }
            }
        }
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        return context.makeImage()
    }

    func makeUIImage() -> UIImage? {
        guard let cg = makeCGImage() else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Bilinear resize.
    func resized(toWidth newW: Int, height newH: Int) -> PixelImage {
        guard newW > 0, newH > 0 else { return self }
        if newW == width && newH == height { return self }
        var out = [UInt8](repeating: 0, count: newW * newH * 4)
        let xRatio = Float(width) / Float(newW)
        let yRatio = Float(height) / Float(newH)
        for y in 0..<newH {
            let srcY = (Float(y) + 0.5) * yRatio - 0.5
            let y0 = max(0, Int(floor(srcY)))
            let y1 = min(height - 1, y0 + 1)
            let fy = min(1, max(0, srcY - Float(y0)))
            for x in 0..<newW {
                let srcX = (Float(x) + 0.5) * xRatio - 0.5
                let x0 = max(0, Int(floor(srcX)))
                let x1 = min(width - 1, x0 + 1)
                let fx = min(1, max(0, srcX - Float(x0)))
                let dst = (y * newW + x) * 4
                for c in 0..<4 {
                    let p00 = Float(pixels[(y0 * width + x0) * 4 + c])
                    let p10 = Float(pixels[(y0 * width + x1) * 4 + c])
                    let p01 = Float(pixels[(y1 * width + x0) * 4 + c])
                    let p11 = Float(pixels[(y1 * width + x1) * 4 + c])
                    let v = p00 * (1 - fx) * (1 - fy) + p10 * fx * (1 - fy)
                        + p01 * (1 - fx) * fy + p11 * fx * fy
                    out[dst + c] = UInt8(min(255, max(0, v.rounded())))
                }
            }
        }
        return PixelImage(width: newW, height: newH, pixels: out)
    }

    /// Crop to an integer rect (clamped to bounds).
    func cropped(to rect: CGRect) -> PixelImage {
        let x0 = max(0, Int(rect.origin.x))
        let y0 = max(0, Int(rect.origin.y))
        let x1 = min(width, Int(rect.origin.x + rect.width))
        let y1 = min(height, Int(rect.origin.y + rect.height))
        guard x1 > x0, y1 > y0 else { return self }
        let w = x1 - x0
        let h = y1 - y0
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let srcRow = ((y0 + y) * width + x0) * 4
            let dstRow = y * w * 4
            out.replaceSubrange(dstRow..<(dstRow + w * 4), with: pixels[srcRow..<(srcRow + w * 4)])
        }
        return PixelImage(width: w, height: h, pixels: out)
    }

    @inline(__always)
    func luminance(x: Int, y: Int) -> Float {
        let i = (y * width + x) * 4
        return 0.299 * Float(pixels[i]) + 0.587 * Float(pixels[i + 1]) + 0.114 * Float(pixels[i + 2])
    }
}

/// Mask buffer operations (single channel, 255 = selected).
enum MaskOps {
    static func boundingBox(of mask: [UInt8], width: Int, height: Int) -> CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where mask[row + x] > 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    static func areaFraction(of mask: [UInt8]) -> Double {
        guard !mask.isEmpty else { return 0 }
        var count = 0
        for v in mask where v > 0 { count += 1 }
        return Double(count) / Double(mask.count)
    }

    /// Max-filter dilation by `radius` pixels (repeated 3x3 passes).
    /// Runs only inside the mask's bounding box (+radius margin): a
    /// full-frame pass per radius step on a 12 MP mask was billions of
    /// operations and the main freeze/heat source.
    static func dilated(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        morph(mask, width: width, height: height, radius: radius, dilate: true)
    }

    /// Min-filter erosion by `radius` pixels (bounding-box limited).
    static func eroded(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        morph(mask, width: width, height: height, radius: radius, dilate: false)
    }

    private static func morph(_ mask: [UInt8], width: Int, height: Int,
                              radius: Int, dilate: Bool) -> [UInt8] {
        guard radius > 0, mask.count == width * height else { return mask }
        guard let bbox = boundingBox(of: mask, width: width, height: height) else { return mask }
        // Work rect: bbox grown by radius (dilation reach / erosion
        // needs the zero margin so border pixels erode correctly).
        let x0 = max(0, Int(bbox.origin.x) - radius)
        let y0 = max(0, Int(bbox.origin.y) - radius)
        let x1 = min(width - 1, Int(bbox.origin.x + bbox.width) - 1 + radius)
        let y1 = min(height - 1, Int(bbox.origin.y + bbox.height) - 1 + radius)
        let rw = x1 - x0 + 1, rh = y1 - y0 + 1
        var current = [UInt8](repeating: 0, count: rw * rh)
        for y in 0..<rh {
            let src = (y0 + y) * width + x0
            current.replaceSubrange((y * rw)..<(y * rw + rw), with: mask[src..<(src + rw)])
        }
        for _ in 0..<radius {
            var next = current
            for y in 0..<rh {
                let yy0 = max(0, y - 1), yy1 = min(rh - 1, y + 1)
                for x in 0..<rw {
                    let i = y * rw + x
                    if dilate {
                        if current[i] > 0 { continue }
                    } else {
                        if current[i] == 0 { continue }
                    }
                    let xx0 = max(0, x - 1), xx1 = min(rw - 1, x + 1)
                    var hit = false
                    outer: for yy in yy0...yy1 {
                        for xx in xx0...xx1 {
                            let v = current[yy * rw + xx]
                            if dilate ? (v > 0) : (v == 0) {
                                hit = true
                                break outer
                            }
                        }
                    }
                    if dilate {
                        if hit { next[i] = 255 }
                    } else {
                        if hit { next[i] = 0 }
                    }
                }
            }
            current = next
        }
        var out = mask
        for y in 0..<rh {
            let dst = (y0 + y) * width + x0
            out.replaceSubrange(dst..<(dst + rw), with: current[(y * rw)..<(y * rw + rw)])
        }
        return out
    }

    /// Number of set pixels (single pass; for one-off recounts only).
    static func countSet(_ mask: [UInt8]) -> Int {
        var count = 0
        for v in mask where v > 0 { count += 1 }
        return count
    }

    /// Box-blurred alpha version of the mask for feathered compositing.
    static func featheredAlpha(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0 else { return mask }
        let size = radius * 2 + 1
        // Horizontal pass.
        var tmp = [UInt8](repeating: 0, count: mask.count)
        for y in 0..<height {
            let row = y * width
            var sum = 0
            for x in 0..<width {
                let addX = min(width - 1, x + radius)
                let subX = x - radius - 1
                if x == 0 {
                    sum = 0
                    for xx in 0...addX { sum += Int(mask[row + xx]) }
                    // Left edge counts replicate the first pixel.
                    sum += Int(mask[row]) * radius
                } else {
                    sum += Int(mask[row + addX])
                    sum -= Int(mask[row + max(0, subX)])
                }
                tmp[row + x] = UInt8(min(255, sum / size))
            }
        }
        // Vertical pass.
        var out = [UInt8](repeating: 0, count: mask.count)
        for x in 0..<width {
            var sum = 0
            for y in 0..<height {
                let addY = min(height - 1, y + radius)
                let subY = y - radius - 1
                if y == 0 {
                    sum = 0
                    for yy in 0...addY { sum += Int(tmp[yy * width + x]) }
                    sum += Int(tmp[x]) * radius
                } else {
                    sum += Int(tmp[addY * width + x])
                    sum -= Int(tmp[max(0, subY) * width + x])
                }
                out[y * width + x] = UInt8(min(255, sum / size))
            }
        }
        return out
    }

    /// a − b (pixels set in a but not in b).
    static func subtract(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var out = a
        let n = min(a.count, b.count)
        for i in 0..<n where b[i] > 0 { out[i] = 0 }
        return out
    }

    /// a ∪ b.
    static func union(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var out = a
        let n = min(a.count, b.count)
        for i in 0..<n where b[i] > 0 { out[i] = 255 }
        return out
    }

    /// Nearest-neighbour resize of a mask buffer.
    static func resized(_ mask: [UInt8], fromWidth fw: Int, fromHeight fh: Int,
                        toWidth tw: Int, toHeight th: Int) -> [UInt8] {
        guard fw > 0, fh > 0, tw > 0, th > 0 else { return [UInt8](repeating: 0, count: max(0, tw * th)) }
        if fw == tw && fh == th { return mask }
        var out = [UInt8](repeating: 0, count: tw * th)
        for y in 0..<th {
            let sy = min(fh - 1, Int(Float(y) * Float(fh) / Float(th)))
            for x in 0..<tw {
                let sx = min(fw - 1, Int(Float(x) * Float(fw) / Float(tw)))
                out[y * tw + x] = mask[sy * fw + sx]
            }
        }
        return out
    }

    /// Extract the mask region for a crop rect.
    static func cropped(_ mask: [UInt8], width: Int, rect: CGRect) -> [UInt8] {
        let x0 = max(0, Int(rect.origin.x))
        let y0 = max(0, Int(rect.origin.y))
        let w = Int(rect.width), h = Int(rect.height)
        var out = [UInt8](repeating: 0, count: max(0, w * h))
        guard w > 0, h > 0 else { return out }
        for y in 0..<h {
            let sy = y0 + y
            guard sy < mask.count / max(1, width) else { break }
            let src = sy * width + x0
            let dst = y * w
            let copyW = min(w, width - x0)
            if copyW > 0 {
                out.replaceSubrange(dst..<(dst + copyW), with: mask[src..<(src + copyW)])
            }
        }
        return out
    }
}
