import SwiftUI
import UIKit

/// Keeps the time below the initial midpoint of a pinch at the same screen position.
struct CalendarPinchAnchor: UIViewRepresentable {
    @Binding var zoom: CGFloat
    let swipePeriod: (Int) -> Void

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        let binding = $zoom
        view.setZoom = { binding.wrappedValue = $0 }
        view.swipePeriod = swipePeriod
        view.connect()
        view.layout(for: zoom)
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.disconnect()
    }

    final class AnchorView: UIView, UIGestureRecognizerDelegate {
        private struct Pinch {
            let zoom: CGFloat
            let viewportY: CGFloat
            let contentY: CGFloat
        }

        var swipePeriod: ((Int) -> Void)?
        private var periodPan: UIPanGestureRecognizer?
        var setZoom: ((CGFloat) -> Void)?
        private weak var scrollView: UIScrollView?
        private var gesture: UIPinchGestureRecognizer?
        private var start: Pinch?
        private var target: (zoom: CGFloat, offset: CGFloat)?
        private var currentZoom: CGFloat = 1

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { disconnect() }
            else { connect() }
        }

        func connect() {
            guard window != nil, scrollView == nil else { return }
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    let recognizer = UIPinchGestureRecognizer(target: self, action: #selector(didPinch(_:)))
                    scroll.addGestureRecognizer(recognizer)
                    scrollView = scroll
                    gesture = recognizer
                    let pan = UIPanGestureRecognizer(target: self, action: #selector(didPanPeriod(_:)))
                    pan.maximumNumberOfTouches = 1
                    pan.delegate = self
                    pan.cancelsTouchesInView = false
                    scroll.addGestureRecognizer(pan)
                    periodPan = pan
                    return
                }
                ancestor = view.superview
            }
        }

        func disconnect() {
            if let gesture { scrollView?.removeGestureRecognizer(gesture) }
            gesture = nil
            if let periodPan { scrollView?.removeGestureRecognizer(periodPan) }
            periodPan = nil
            scrollView = nil
            start = nil
            target = nil
        }

        func layout(for zoom: CGFloat) {
            currentZoom = zoom
            guard let target, abs(target.zoom - zoom) < 0.001 else { return }
            // Wait for SwiftUI to update the scroll content's height for this scale.
            DispatchQueue.main.async { [weak self] in
                guard let self, let next = self.target, abs(next.zoom - zoom) < 0.001,
                      let scroll = self.scrollView else { return }
                scroll.layoutIfNeeded()
                let minY = -scroll.adjustedContentInset.top
                let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(maxY, max(minY, next.offset))),
                                        animated: false)
                self.target = nil
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer === scrollView?.panGestureRecognizer
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = periodPan, gestureRecognizer === pan else { return true }
            let velocity = pan.velocity(in: scrollView)
            return abs(velocity.x) > abs(velocity.y) * 1.25
        }

        @objc private func didPanPeriod(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .ended else { return }
            let distance = pan.translation(in: scrollView)
            guard abs(distance.x) >= 40, abs(distance.x) > abs(distance.y) * 1.25 else { return }
            swipePeriod?(distance.x < 0 ? 1 : -1)
        }

        @objc private func didPinch(_ gesture: UIPinchGestureRecognizer) {
            guard let scroll = scrollView else { return }
            switch gesture.state {
            case .began:
                let viewportY = gesture.location(in: scroll).y - scroll.bounds.minY
                start = .init(zoom: currentZoom, viewportY: viewportY, contentY: scroll.contentOffset.y + viewportY)
            case .changed, .ended:
                guard let start else { return }
                let scale = min(3, max(0.7, start.zoom * gesture.scale))
                if abs(scale - currentZoom) >= 0.001 {
                    target = (scale, start.contentY * scale / start.zoom - start.viewportY)
                    setZoom?(scale)
                }
                if gesture.state == .ended { self.start = nil }
            case .failed, .cancelled:
                start = nil
            default:
                break
            }
        }
    }
}
