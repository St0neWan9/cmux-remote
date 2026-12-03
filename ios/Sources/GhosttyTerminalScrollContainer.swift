import UIKit

/// Hosts the `UIScrollView` and `GhosttyGridDrawView`, supporting both adaptive mobile reflow
/// (1:1 crisp font with vertical auto-follow scrolling) and raw desktop grid (2D pinch-to-zoom).
final class GhosttyTerminalScrollContainer: UIView {
    let scrollView = UIScrollView()
    let gridView = GhosttyGridDrawView()
    var onDoubleTap: ((CGPoint) -> Void)?
    var onSingleTap: (() -> Void)?
    var onViewportColumnsChanged: ((Int) -> Void)?

    private var lastBoundsSize: CGSize = .zero
    private var lastGridSize: CGSize = .zero
    private var pendingFit = true
    private var reflowMode = true
    private var currentFontSize: CGFloat = 14.0
    private var lastReportedColumns = 0
    private var hasAutoScrolledInitial = false

    var computedFitScale: CGFloat {
        let gridWidth = max(1, gridView.intrinsicGridSize.width)
        let availWidth = max(1, scrollView.bounds.width - 8)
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
            let wasNearBottom = isNearBottom()
            lastBoundsSize = bounds.size
            reportViewportColumnsIfNeeded()
            syncZoom(fitToWidth: pendingFit, reflowMode: reflowMode, fontSize: currentFontSize, animated: false, forceRecalculate: true)
            if reflowMode && (wasNearBottom || !hasAutoScrolledInitial) {
                scrollToBottom(animated: false)
            }
        }
    }

    func syncZoom(fitToWidth: Bool, reflowMode: Bool, fontSize: CGFloat, animated: Bool, forceRecalculate: Bool = false) {
        let wasNearBottom = isNearBottom()
        let size = gridView.intrinsicGridSize
        let sizeChanged = size != lastGridSize
        let fitChanged = fitToWidth != pendingFit
        let modeChanged = reflowMode != self.reflowMode
        let fontChanged = abs(fontSize - currentFontSize) > 0.1

        pendingFit = fitToWidth
        self.reflowMode = reflowMode
        currentFontSize = fontSize

        if fontChanged || modeChanged {
            reportViewportColumnsIfNeeded()
        }

        if sizeChanged || modeChanged || fontChanged {
            lastGridSize = size
            let currentScale = scrollView.zoomScale
            gridView.transform = .identity
            gridView.frame = CGRect(origin: .zero, size: size)
            scrollView.contentSize = size
            if !reflowMode {
                scrollView.zoomScale = currentScale
            }
        }

        if reflowMode {
            scrollView.minimumZoomScale = 1.0
            scrollView.maximumZoomScale = 1.0
            if abs(scrollView.zoomScale - 1.0) > 0.01 {
                scrollView.setZoomScale(1.0, animated: false)
            }
            scrollView.contentSize = size
            scrollView.contentInset = UIEdgeInsets(top: 26, left: 0, bottom: 12, right: 0)
            if sizeChanged || modeChanged || forceRecalculate {
                if !hasAutoScrolledInitial || wasNearBottom || modeChanged {
                    hasAutoScrolledInitial = true
                    scrollToBottom(animated: false)
                }
            }
            return
        }

        let fitScale = computedFitScale
        scrollView.minimumZoomScale = min(fitScale, 0.5)
        scrollView.maximumZoomScale = 2.5

        if sizeChanged || fitChanged || modeChanged || forceRecalculate {
            let target = fitToWidth ? fitScale : max(1.0, fitScale)
            if abs(scrollView.zoomScale - target) > 0.01 {
                scrollView.setZoomScale(target, animated: animated)
            }
            centerGridIfNeeded()
            if !fitToWidth && fitChanged {
                // Anchor 1:1 desktop zoom to the leading edge so the prompt stays in view.
                let minX = -scrollView.contentInset.left
                scrollView.setContentOffset(CGPoint(x: minX, y: scrollView.contentOffset.y), animated: animated)
            }
        }
    }

    func toggleZoom(fitToWidth: Bool, around pointInGrid: CGPoint) {
        guard !reflowMode else { return }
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
        guard !reflowMode else {
            scrollView.contentInset = UIEdgeInsets(top: 26, left: 0, bottom: 12, right: 0)
            return
        }
        let boundsSize = scrollView.bounds.size
        let contentSize = scrollView.contentSize
        let horizontalInset = max(4, (boundsSize.width - contentSize.width) / 2)
        scrollView.contentInset = UIEdgeInsets(top: 26, left: horizontalInset, bottom: 12, right: horizontalInset)
    }

    private func isNearBottom() -> Bool {
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
        let contentBottom = scrollView.contentSize.height
        return contentBottom <= scrollView.bounds.height || (contentBottom - visibleBottom) <= 48
    }

    private func scrollToBottom(animated: Bool) {
        let maxOffsetY = max(
            -scrollView.contentInset.top,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom
        )
        scrollView.setContentOffset(CGPoint(x: -scrollView.contentInset.left, y: maxOffsetY), animated: animated)
    }

    private func reportViewportColumnsIfNeeded() {
        guard bounds.width > 0 else { return }
        let cols = GhosttyGridDrawView.columnsFitting(viewportWidth: bounds.width, fontSize: currentFontSize)
        if cols != lastReportedColumns {
            lastReportedColumns = cols
            onViewportColumnsChanged?(cols)
        }
    }

    @objc private func didDoubleTap(_ recognizer: UITapGestureRecognizer) {
        onDoubleTap?(recognizer.location(in: gridView))
    }

    @objc private func didSingleTap() {
        onSingleTap?()
    }
}
