import SwiftUI
import UIKit
import TermRemoteGhostty

/// Renders a `libghostty-vt` frame inside a pinch-zoomable, 2D-scrollable native viewport.
struct GhosttyTerminalCanvasView: UIViewRepresentable {
    let frame: GhosttyTerminalFrame?
    let revision: Int
    @Binding var fitToWidth: Bool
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
        return container
    }

    func updateUIView(_ uiView: GhosttyTerminalScrollContainer, context: Context) {
        context.coordinator.parent = self
        context.coordinator.activeContainer = uiView
        if let frame {
            let bg = UIColor(
                red: CGFloat(frame.defaultBackground.r) / 255.0,
                green: CGFloat(frame.defaultBackground.g) / 255.0,
                blue: CGFloat(frame.defaultBackground.b) / 255.0,
                alpha: 1.0
            )
            uiView.backgroundColor = bg
            uiView.scrollView.backgroundColor = bg
            uiView.gridView.update(frame: frame, revision: revision)
        }
        uiView.syncZoom(fitToWidth: fitToWidth, animated: false)
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: GhosttyTerminalCanvasView
        weak var activeContainer: GhosttyTerminalScrollContainer?

        init(parent: GhosttyTerminalCanvasView) {
            self.parent = parent
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView.superview as? GhosttyTerminalScrollContainer)?.gridView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView.superview as? GhosttyTerminalScrollContainer)?.centerGridIfNeeded()
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard let container = scrollView.superview as? GhosttyTerminalScrollContainer else { return }
            let nearFit = abs(scale - container.computedFitScale) < 0.04
            if parent.fitToWidth != nearFit {
                parent.fitToWidth = nearFit
            }
        }

        func handleDoubleTap(at point: CGPoint) {
            let nextFit = !parent.fitToWidth
            parent.fitToWidth = nextFit
            activeContainer?.toggleZoom(fitToWidth: nextFit, around: point)
        }
    }
}
