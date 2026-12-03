import SwiftUI
import UIKit
import TermRemoteGhostty

/// Renders a `libghostty-vt` frame inside a native viewport supporting both adaptive mobile reflow
/// and pinch-zoomable 2D desktop grid viewing.
struct GhosttyTerminalCanvasView: UIViewRepresentable {
    let frame: GhosttyTerminalFrame?
    let revision: Int
    let fallbackBackground: GhosttyRGB
    let isDark: Bool
    let fontSize: CGFloat
    let reflowMode: Bool
    var composingText: String = ""
    var predictedText: String = ""
    var pendingBackspaces: Int = 0
    var scrollToBottomTrigger: Int = 0
    @Binding var fitToWidth: Bool
    var onViewportColumnsChanged: ((Int) -> Void)?
    var onTap: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> GhosttyTerminalScrollContainer {
        let container = GhosttyTerminalScrollContainer()
        container.scrollView.delegate = context.coordinator
        context.coordinator.activeContainer = container
        container.onDoubleTap = { [weak coordinator = context.coordinator] point in
            coordinator?.handleDoubleTap(at: point)
        }
        container.onSingleTap = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onTap?()
        }
        container.onViewportColumnsChanged = { [weak coordinator = context.coordinator] cols in
            coordinator?.parent.onViewportColumnsChanged?(cols)
        }
        return container
    }

    func updateUIView(_ uiView: GhosttyTerminalScrollContainer, context: Context) {
        context.coordinator.parent = self
        context.coordinator.activeContainer = uiView
        let bgRGB = frame?.defaultBackground ?? fallbackBackground
        let bg = UIColor(
            red: CGFloat(bgRGB.r) / 255.0,
            green: CGFloat(bgRGB.g) / 255.0,
            blue: CGFloat(bgRGB.b) / 255.0,
            alpha: 1.0
        )
        uiView.backgroundColor = bg
        uiView.scrollView.backgroundColor = bg
        uiView.scrollView.indicatorStyle = isDark ? .white : .black
        uiView.gridView.update(
            frame: frame,
            revision: revision,
            fallbackBackground: fallbackBackground,
            fontSize: fontSize,
            composingText: composingText,
            predictedText: predictedText,
            pendingBackspaces: pendingBackspaces
        )
        uiView.syncZoom(fitToWidth: fitToWidth, reflowMode: reflowMode, fontSize: fontSize, animated: false)
        if context.coordinator.lastScrollTrigger != scrollToBottomTrigger {
            context.coordinator.lastScrollTrigger = scrollToBottomTrigger
            uiView.revealBottom(animated: true)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: GhosttyTerminalCanvasView
        weak var activeContainer: GhosttyTerminalScrollContainer?
        var lastScrollTrigger = 0

        init(parent: GhosttyTerminalCanvasView) {
            self.parent = parent
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            guard !parent.reflowMode else { return nil }
            return (scrollView.superview as? GhosttyTerminalScrollContainer)?.gridView
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView.superview as? GhosttyTerminalScrollContainer)?.handleScrollPositionChanged()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                (scrollView.superview as? GhosttyTerminalScrollContainer)?.handleScrollPositionChanged()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            (scrollView.superview as? GhosttyTerminalScrollContainer)?.handleScrollPositionChanged()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView.superview as? GhosttyTerminalScrollContainer)?.centerGridIfNeeded()
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard !parent.reflowMode,
                  let container = scrollView.superview as? GhosttyTerminalScrollContainer else { return }
            let nearFit = abs(scale - container.computedFitScale) < 0.04
            if parent.fitToWidth != nearFit {
                parent.fitToWidth = nearFit
            }
        }

        func handleDoubleTap(at point: CGPoint) {
            guard !parent.reflowMode else { return }
            let nextFit = !parent.fitToWidth
            parent.fitToWidth = nextFit
            activeContainer?.toggleZoom(fitToWidth: nextFit, around: point)
        }
    }
}
