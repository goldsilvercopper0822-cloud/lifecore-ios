import SwiftUI
import UIKit

enum CalendarDragEdge {
    private static let margin: CGFloat = 48
    private static let maxSpeed: CGFloat = 640

    static func scrollSpeed(at point: CGPoint, in viewport: CGRect) -> CGFloat {
        guard containsHorizontally(point, in: viewport) else { return 0 }
        let band = min(margin, viewport.height / 2)
        if point.y < viewport.minY + band {
            return -maxSpeed * min(1, (viewport.minY + band - point.y) / band)
        }
        if point.y > viewport.maxY - band {
            return maxSpeed * min(1, (point.y - viewport.maxY + band) / band)
        }
        return 0
    }

    static func dropPoint(at point: CGPoint, in viewport: CGRect) -> CGPoint? {
        guard containsHorizontally(point, in: viewport),
              point.y >= viewport.minY - margin, point.y <= viewport.maxY + margin else { return nil }
        return CGPoint(x: point.x, y: min(max(point.y, viewport.minY), viewport.maxY.nextDown))
    }

    private static func containsHorizontally(_ point: CGPoint, in viewport: CGRect) -> Bool {
        viewport.width > 0 && viewport.height > 0 && point.x >= viewport.minX && point.x < viewport.maxX
    }
}

/// Keeps the pinch anchored and scrolls the timeline when an active drag reaches its edges.
struct CalendarPinchAnchor: UIViewRepresentable {
    @Binding var zoom: CGFloat
    let swipePeriod: (Int) -> Void
    let dragPoint: CGPoint?
    let dragViewport: CGRect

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
        view.updateDragPoint(dragPoint, in: dragViewport)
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
        private var periodSwipes: [UISwipeGestureRecognizer] = []
        var setZoom: ((CGFloat) -> Void)?
        private weak var scrollView: UIScrollView?
        private var gesture: UIPinchGestureRecognizer?
        private var start: Pinch?
        private var target: (zoom: CGFloat, offset: CGFloat)?
        private var currentZoom: CGFloat = 1
        private var dragPoint: CGPoint?
        private var dragViewport = CGRect.null
        private var dragDisplayLink: CADisplayLink?
        private var previousPanEnabled: Bool?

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
                    recognizer.delegate = self
                    scroll.addGestureRecognizer(recognizer)
                    scrollView = scroll
                    gesture = recognizer
                    for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
                        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(didSwipe(_:)))
                        swipe.direction = direction
                        swipe.delegate = self
                        swipe.cancelsTouchesInView = false
                        scroll.addGestureRecognizer(swipe)
                        periodSwipes.append(swipe)
                    }
                    updateDragPoint(dragPoint, in: dragViewport)
                    return
                }
                ancestor = view.superview
            }
        }

        func disconnect() {
            endDragScroll()
            if let gesture { scrollView?.removeGestureRecognizer(gesture) }
            gesture = nil
            for swipe in periodSwipes { scrollView?.removeGestureRecognizer(swipe) }
            periodSwipes.removeAll()
            scrollView = nil
            start = nil
            target = nil
        }

        func updateDragPoint(_ point: CGPoint?, in viewport: CGRect) {
            dragPoint = point
            dragViewport = viewport
            guard point != nil, let scroll = scrollView else {
                endDragScroll()
                return
            }
            guard dragDisplayLink == nil else { return }
            start = nil
            target = nil
            previousPanEnabled = scroll.panGestureRecognizer.isEnabled
            scroll.panGestureRecognizer.isEnabled = false
            let link = CADisplayLink(target: self, selector: #selector(scrollAtDragEdge(_:)))
            dragDisplayLink = link
            link.add(to: .main, forMode: .common)
        }

        private func endDragScroll() {
            dragDisplayLink?.invalidate()
            dragDisplayLink = nil
            if let previousPanEnabled { scrollView?.panGestureRecognizer.isEnabled = previousPanEnabled }
            previousPanEnabled = nil
        }

        @objc private func scrollAtDragEdge(_ link: CADisplayLink) {
            guard let scroll = scrollView, let dragPoint else { return }
            let speed = CalendarDragEdge.scrollSpeed(at: dragPoint, in: dragViewport)
            guard speed != 0 else { return }
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let elapsed = CGFloat(link.targetTimestamp - link.timestamp)
            let y = min(maxY, max(minY, scroll.contentOffset.y + speed * elapsed))
            guard y != scroll.contentOffset.y else { return }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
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
            guard dragPoint == nil else { return false }
            if gestureRecognizer is UISwipeGestureRecognizer, let gesture {
                return gesture.state != .began && gesture.state != .changed
            }
            return true
        }

        @objc private func didSwipe(_ swipe: UISwipeGestureRecognizer) {
            guard dragPoint == nil else { return }
            swipePeriod?(swipe.direction == .left ? 1 : -1)
        }

        @objc private func didPinch(_ gesture: UIPinchGestureRecognizer) {
            guard dragPoint == nil, let scroll = scrollView else { return }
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
