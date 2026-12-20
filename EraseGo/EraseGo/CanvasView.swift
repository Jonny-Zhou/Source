import SwiftUI
import UIKit

/// Zoomable painting canvas.
/// - One-finger pan paints (brush point offset above the fingertip).
/// - Pinch zooms, two-finger pan moves.
/// - Tap serves smart-select / stamp source / quick repair.
struct CanvasView: UIViewRepresentable {
    @ObservedObject var model: EditorModel
    @Binding var showOriginal: Bool

    func makeUIView(context: Context) -> CanvasUIView {
        let view = CanvasUIView()
        view.model = model
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: CanvasUIView, context: Context) {
        view.model = model
        view.showOriginal = showOriginal
        view.refreshImages()
    }
}

final class CanvasUIView: UIView {
    weak var model: EditorModel?
    var showOriginal = false {
        didSet { refreshImages() }
    }

    private let contentView = UIView()
    private let imageView = UIImageView()
    private let overlayView = UIImageView()
    private let ringLayer = CAShapeLayer()
    private let lassoLayer = CAShapeLayer()

    private var fitScale: CGFloat = 1
    private var zoom: CGFloat = 1
    private var panOffset: CGPoint = .zero
    private var pinchStartZoom: CGFloat = 1
    private var panStartOffset: CGPoint = .zero
    private var lastDisplayImage: UIImage?
    private var lastOverlayImage: UIImage?
    private var lastShowOriginal = false
    private var lassoPoints: [CGPoint] = []

    /// Brush point sits above the fingertip so the stroke stays visible.
    private let brushOffsetPoints: CGFloat = 56

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        addSubview(contentView)
        imageView.contentMode = .scaleToFill
        overlayView.contentMode = .scaleToFill
        contentView.addSubview(imageView)
        contentView.addSubview(overlayView)

        ringLayer.strokeColor = UIColor.white.cgColor
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.lineWidth = 1.5
        contentView.layer.addSublayer(ringLayer)

        lassoLayer.strokeColor = UIColor(red: 0, green: 0.9, blue: 0.7, alpha: 1).cgColor
        lassoLayer.fillColor = UIColor(red: 0, green: 0.9, blue: 0.7, alpha: 0.18).cgColor
        lassoLayer.lineWidth = 2
        lassoLayer.lineDashPattern = [6, 4]
        contentView.layer.addSublayer(lassoLayer)

        let paintPan = UIPanGestureRecognizer(target: self, action: #selector(handlePaintPan(_:)))
        paintPan.minimumNumberOfTouches = 1
        paintPan.maximumNumberOfTouches = 1
        addGestureRecognizer(paintPan)

        let movePan = UIPanGestureRecognizer(target: self, action: #selector(handleMovePan(_:)))
        movePan.minimumNumberOfTouches = 2
        movePan.maximumNumberOfTouches = 2
        addGestureRecognizer(movePan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutContent()
    }

    private func layoutContent() {
        guard let model, bounds.width > 0, bounds.height > 0 else { return }
        let iw = CGFloat(model.width), ih = CGFloat(model.height)
        fitScale = min(bounds.width / iw, bounds.height / ih)
        let w = iw * fitScale, h = ih * fitScale
        contentView.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        contentView.center = CGPoint(x: bounds.midX + panOffset.x, y: bounds.midY + panOffset.y)
        contentView.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        imageView.frame = contentView.bounds
        overlayView.frame = contentView.bounds
        updateRing()
    }

    private var lastModelSize: CGSize = .zero

    func refreshImages() {
        guard let model else { return }
        let target = showOriginal ? model.pristineImage : model.displayImage
        if target !== lastDisplayImage || showOriginal != lastShowOriginal {
            imageView.image = target
            lastDisplayImage = target
            lastShowOriginal = showOriginal
        }
        overlayView.isHidden = showOriginal
        if model.overlayImage !== lastOverlayImage {
            overlayView.image = model.overlayImage
            lastOverlayImage = model.overlayImage
        }
        updateRing()
        // Layout only when the image geometry actually changed —
        // setNeedsLayout on every SwiftUI update kept the layout
        // engine (and CPU) busy for the whole stroke.
        let size = CGSize(width: model.width, height: model.height)
        if size != lastModelSize {
            lastModelSize = size
            setNeedsLayout()
        }
    }

    private func updateRing() {
        guard let model, let point = model.brushRingPoint, !showOriginal else {
            ringLayer.path = nil
            return
        }
        let center = CGPoint(x: point.x * fitScale, y: point.y * fitScale)
        let r = model.brushRadius * fitScale
        ringLayer.path = UIBezierPath(arcCenter: center, radius: r, startAngle: 0,
                                      endAngle: .pi * 2, clockwise: true).cgPath
    }

    /// Convert a touch location (in this view) to image-space, applying
    /// the brush offset for painting tools.
    private func imagePoint(from location: CGPoint, applyOffset: Bool) -> CGPoint {
        let inContent = contentView.convert(location, from: self)
        var point = CGPoint(x: inContent.x / fitScale, y: inContent.y / fitScale)
        if applyOffset {
            point.y -= brushOffsetPoints / (fitScale * zoom)
        }
        guard let model else { return point }
        point.x = min(max(0, point.x), CGFloat(model.width - 1))
        point.y = min(max(0, point.y), CGFloat(model.height - 1))
        return point
    }

    private var paintsWithOffset: Bool {
        guard let model else { return false }
        switch model.tool {
        case .brush, .eraser, .line, .stamp: return true
        case .smart, .lasso, .quickRepair: return false
        }
    }

    @objc private func handlePaintPan(_ gesture: UIPanGestureRecognizer) {
        guard let model, !showOriginal else { return }
        let location = gesture.location(in: self)
        let point = imagePoint(from: location, applyOffset: paintsWithOffset)
        switch gesture.state {
        case .began:
            if model.tool == .lasso { lassoPoints = [point] }
            model.beginStroke(at: point)
        case .changed:
            if model.tool == .lasso {
                if let last = lassoPoints.last,
                   hypot(point.x - last.x, point.y - last.y) < 3 {
                    // Decimated: path rebuild stays cheap.
                } else {
                    lassoPoints.append(point)
                    updateLassoPath()
                }
            }
            model.continueStroke(at: point)
        case .ended:
            model.endStroke()
            lassoPoints = []
            lassoLayer.path = nil
        case .cancelled, .failed:
            model.cancelStroke()
            lassoPoints = []
            lassoLayer.path = nil
        default:
            break
        }
        updateRing()
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let model, !showOriginal else { return }
        let point = imagePoint(from: gesture.location(in: self), applyOffset: false)
        switch model.tool {
        case .smart, .quickRepair, .stamp:
            model.beginStroke(at: point)
            model.endStroke()
        case .brush, .eraser, .line:
            model.beginStroke(at: imagePoint(from: gesture.location(in: self), applyOffset: true))
            model.endStroke()
        case .lasso:
            break
        }
        updateRing()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        zoom = zoom > 1.05 ? 1 : 2.5
        if zoom == 1 { panOffset = .zero }
        UIView.animate(withDuration: 0.25) { self.layoutContent() }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartZoom = zoom
        case .changed:
            zoom = min(8, max(1, pinchStartZoom * gesture.scale))
            layoutContent()
        case .ended, .cancelled:
            if zoom <= 1.01 { zoom = 1; panOffset = .zero; layoutContent() }
        default:
            break
        }
    }

    @objc private func handleMovePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            panStartOffset = panOffset
        case .changed:
            let t = gesture.translation(in: self)
            panOffset = CGPoint(x: panStartOffset.x + t.x, y: panStartOffset.y + t.y)
            layoutContent()
        default:
            break
        }
    }

    private func updateLassoPath() {
        guard lassoPoints.count > 1 else { return }
        let path = UIBezierPath()
        let first = lassoPoints[0]
        path.move(to: CGPoint(x: first.x * fitScale, y: first.y * fitScale))
        for p in lassoPoints.dropFirst() {
            path.addLine(to: CGPoint(x: p.x * fitScale, y: p.y * fitScale))
        }
        path.close()
        lassoLayer.path = path.cgPath
    }
}
