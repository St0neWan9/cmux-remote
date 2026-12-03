import UIKit

/// Hosts the `UIScrollView` and `GhosttyGridDrawView` with pinch-to-zoom and double-tap zoom toggle.
final class GhosttyTerminalScrollContainer: UIView {
    let scrollView = UIScrollView()
    let gridView = GhosttyGridDrawView()
    var onDoubleTap: ((CGPoint) -> Void)?
    var onSingleTap: (() -> Void)?
    private var lastBoundsSize: CGSize = .zero
    private var lastGridSize: CGSize = .zero
    private var pendingFit = true

    var computedFitScale: CGFloat {
        let gridWidth = max(1, gridView.intrinsicGridSize.width)
        let availWidth = max(1, scrollView.bounds.width - 12)
        return min(1.0, max(0.25, availWidth / gridWidth))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1B / 255.0, alpha: 1.0)
        scrollView.backgroundColor = backgroundColor
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceVertical = true
        scrollView.alwaysBounceHorizontal = false
        scrollView.indicatorStyle = .white
        scrollView.maximumZoomScale = 2.5
        scrollView.minimumZoomScale = 0.25
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        scrollView.addSubview(gridView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(didDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(didSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            syncZoom(fitToWidth: pendingFit, animated: false, forceRecalculate: true)
        }
    }

    func syncZoom(fitToWidth: Bool, animated: Bool, forceRecalculate: Bool = false) {
        let size = gridView.intrinsicGridSize
        let sizeChanged = size != lastGridSize
        let fitChanged = fitToWidth != pendingFit
        pendingFit = fitToWidth

        if sizeChanged {
            lastGridSize = size
            let currentScale = scrollView.zoomScale
            gridView.transform = .identity
            gridView.frame = CGRect(origin: .zero, size: size)
            scrollView.contentSize = size
            scrollView.zoomScale = currentScale
        }

        let fitScale = computedFitScale
        scrollView.minimumZoomScale = min(fitScale, 0.5)

        if sizeChanged || fitChanged || forceRecalculate {
            let target = fitToWidth ? fitScale : max(1.0, fitScale)
            if abs(scrollView.zoomScale - target) > 0.01 {
                scrollView.setZoomScale(target, animated: animated)
            }
            centerGridIfNeeded()
        }
    }

    func toggleZoom(fitToWidth: Bool, around pointInGrid: CGPoint) {
        pendingFit = fitToWidth
        let fitScale = computedFitScale
        if fitToWidth {
            scrollView.setZoomScale(fitScale, animated: true)
        } else {
            let targetScale = max(1.0, fitScale * 1.6)
            let w = scrollView.bounds.width / targetScale
            let h = scrollView.bounds.height / targetScale
            let rect = CGRect(x: pointInGrid.x - w / 2, y: pointInGrid.y - h / 2, width: w, height: h)
            scrollView.zoom(to: rect, animated: true)
        }
    }

    func centerGridIfNeeded() {
        let boundsSize = scrollView.bounds.size
        let contentSize = scrollView.contentSize
        let horizontalInset = max(6, (boundsSize.width - contentSize.width) / 2)
        scrollView.contentInset = UIEdgeInsets(top: 6, left: horizontalInset, bottom: 10, right: horizontalInset)
    }

    @objc private func didDoubleTap(_ recognizer: UITapGestureRecognizer) {
        onDoubleTap?(recognizer.location(in: gridView))
    }

    @objc private func didSingleTap() {
        onSingleTap?()
    }
}
